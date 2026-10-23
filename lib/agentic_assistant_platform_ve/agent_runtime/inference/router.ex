defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Router do
  @moduledoc "Shared, fenced provider dispatch admission; no network work occurs in its transactions."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Lease, Limits, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Dispatch,
    Pricing,
    ProfileProof,
    ProofRuns,
    ProviderConnection,
    Settlement
  }

  alias Dispatch.Permit

  @eligible ~w(quota unavailable timeout)

  def prepare(%Lease{} = lease, %{input_tokens: input, max_tokens: output} = request)
      when is_integer(input) and input >= 0 and is_integer(output) and output > 0 do
    Admission.with_lease(lease, fn run, now ->
      Settlement.reap!(now)
      root = Admission.get_locked!(lease.scope, run.root_id)
      invocation = Map.get(request, :invocation_id, Ecto.UUID.generate())
      unless match?({:ok, _}, Ecto.UUID.cast(invocation)), do: Repo.rollback(:invalid_invocation)

      prior =
        Repo.all(
          from(d in Dispatch,
            where: d.invocation_id == ^invocation,
            order_by: [asc: d.attempt]
          ),
          log: false
        )

      unless Enum.all?(prior, &(&1.run_id == run.id and &1.root_id == root.id)),
        do: Repo.rollback(:scope_unavailable)

      if Enum.any?(prior, &(&1.status == "prepared")), do: Repo.rollback(:invocation_owned)
      sent = Enum.reject(prior, &is_nil(&1.attempt))
      if length(sent) >= 2, do: Repo.rollback(:retry_exhausted)

      if length(prior) >= Limits.calls(root.profile) * 2,
        do: Repo.rollback(:preparation_exhausted)

      last = List.last(sent)
      provider = choose!(root, last)
      connection = connection!(lease.scope, provider, run, now)
      selection = connection.selections[run.profile]
      ceiling = if run.profile == "admin", do: 64_000, else: 16_000

      unless input <= ceiling and input + output <= selection["context_window"],
        do: Repo.rollback(:context_limit)

      quote = quote!(provider, selection["model"], input, output)
      if provider == "openrouter", do: Allowances.enabled!(lease.scope)
      lane = if root.purpose == "memory", do: "storefront", else: root.profile

      account =
        :crypto.hash(
          :sha256,
          :erlang.term_to_binary(
            {provider, connection.subject_digest || "unverified_api_account"}
          )
        )

      slots!(account, lane, root.purpose == "memory", now)

      prepared =
        Repo.aggregate(
          from(d in Dispatch, where: d.root_id == ^root.id and d.status == "prepared"),
          :count,
          log: false
        )

      if root.provider_calls + prepared >= Limits.calls(root.profile),
        do: Repo.rollback(:root_budget_exhausted)

      token = Ecto.UUID.generate()

      dispatch =
        Repo.insert!(
          %Dispatch{
            id: Ecto.UUID.generate(),
            run_id: run.id,
            root_id: root.id,
            invocation_id: invocation,
            fence: run.fence,
            permit_digest: hash(token),
            provider: provider,
            connection_id: connection.id,
            auth_version: connection.auth_version,
            selection_digest: ProfileProof.digest(selection),
            account_digest: account,
            model: selection["model"],
            reasoning: selection["reasoning"],
            lane: lane,
            background: root.purpose == "memory",
            permit_until: run.lease_until
          },
          log: false
        )

      if quote, do: Allowances.reserve!(run, dispatch, connection, quote, now)

      if provider == "openrouter" and root.selected_provider != provider,
        do: Admission.update!(root, %{selected_provider: provider})

      credentials = Jason.decode!(connection.encrypted_credentials)

      auth =
        if connection.auth_mode == "oauth",
          do: {:oauth, credentials["access_token"]},
          else: {:api_key, credentials["api_key"]}

      %Permit{
        id: dispatch.id,
        token: token,
        invocation_id: invocation,
        provider: provider_atom(provider),
        model: dispatch.model,
        reasoning: dispatch.reasoning,
        auth: auth,
        connection_id: connection.id,
        auth_version: connection.auth_version,
        selection_digest: dispatch.selection_digest,
        quote: quote,
        input_tokens: input,
        max_tokens: output
      }
    end)
  end

  def prepare(_, _), do: {:error, :invalid_inference_request}

  def start(%Permit{} = permit, %Lease{} = lease, body)
      when is_binary(body) and byte_size(body) <= 1_048_576 do
    result =
      Admission.with_lease(lease, fn run, now ->
        dispatch = owned!(permit)
        unless dispatch.status == "prepared", do: Repo.rollback(:dispatch_consumed)

        unless dispatch.run_id == run.id and dispatch.fence == run.fence and
                 DateTime.compare(dispatch.permit_until, now) == :gt,
               do: Repo.rollback(:stale_execution)

        root = Admission.get_locked!(lease.scope, run.root_id)

        if root.selected_provider && root.selected_provider != dispatch.provider,
          do: Repo.rollback(:provider_route_changed)

        connection = connection!(lease.scope, dispatch.provider, run, now)

        unless connection.id == dispatch.connection_id and
                 connection.auth_version == dispatch.auth_version and
                 ProfileProof.digest(connection.selections[run.profile]) ==
                   dispatch.selection_digest,
               do: Repo.rollback(:provider_unverified)

        if dispatch.provider == "openrouter" do
          Allowances.dispatchable!(lease.scope)

          unless permit.quote && DateTime.compare(permit.quote.valid_until, now) == :gt,
            do: Repo.rollback(:pricing_unavailable)
        end

        sent =
          Repo.aggregate(
            from(d in Dispatch,
              where:
                d.invocation_id == ^dispatch.invocation_id and
                  not is_nil(d.attempt)
            ),
            :count,
            log: false
          )

        if sent >= 2, do: Repo.rollback(:retry_exhausted)
        Admission.consume!(run, :provider_calls)

        sent_dispatch =
          update!(dispatch,
            status: "in_flight",
            attempt: sent + 1,
            request_digest: hash(body),
            sent_at: now
          )

        AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker.enqueue!(
          sent_dispatch
        )

        sent_dispatch
      end)

    case result do
      {:error, :provider_route_changed} ->
        Settlement.release_unsent(permit)
        result

      _ ->
        result
    end
  end

  def start(_, _, _), do: {:error, :invalid_dispatch}

  @doc false
  def owned!(%Permit{id: id, token: token}) when is_binary(token) do
    dispatch = Repo.get(Dispatch, id, log: false) || Repo.rollback(:dispatch_unavailable)

    unless Plug.Crypto.secure_compare(dispatch.permit_digest, hash(token)),
      do: Repo.rollback(:dispatch_unavailable)

    dispatch
  end

  def owned!(_), do: Repo.rollback(:dispatch_unavailable)

  @doc false
  def heartbeat!(run) do
    Repo.update_all(
      from(d in Dispatch,
        where:
          d.run_id == ^run.id and d.fence == ^run.fence and
            d.status in ["prepared", "in_flight"]
      ),
      [set: [permit_until: run.lease_until]],
      log: false
    )
  end

  defp choose!(root, nil), do: root.selected_provider || "openai"

  defp choose!(root, last) do
    unless last.status in ["finished", "unknown"] and last.outcome in @eligible,
      do: Repo.rollback(:provider_stopped)

    root.selected_provider || if(last.provider == "openai", do: "openrouter", else: last.provider)
  end

  defp connection!(scope, provider, run, now) do
    query = Scope.owned_query(ProviderConnection, scope)

    connection =
      Repo.one(from(c in query, where: c.provider == ^provider, lock: "FOR SHARE"), log: false)

    unless connection && connection.status in ["ready", "pending_proof"] &&
             connection.encrypted_credentials &&
             is_nil(connection.refresh_lease),
           do: Repo.rollback(:provider_unverified)

    if run.purpose == "proof" do
      ProofRuns.authorize!(run, connection, now)
    else
      unless connection.status == "ready" and ProfileProof.valid?(connection, run.profile),
        do: Repo.rollback(:provider_unverified)
    end

    if connection.auth_mode == "oauth" and
         (is_nil(connection.expires_at) or DateTime.compare(connection.expires_at, now) != :gt),
       do: Repo.rollback(:provider_unverified)

    connection
  end

  defp quote!("openai", _, _, _), do: nil

  defp quote!("openrouter", model, input, output) do
    case Pricing.quote(model, input, output) do
      {:ok, quote} -> quote
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp slots!(account, lane, background, now) do
    active =
      from(d in Dispatch, where: d.status in ["prepared", "in_flight"] and d.permit_until > ^now)

    count = fn query -> Repo.aggregate(query, :count, log: false) end

    lane_limit =
      if lane == "admin",
        do: Limits.get(:admin_provider_slots),
        else: Limits.get(:non_admin_provider_slots)

    if count.(active) >= Limits.get(:provider_slots) or
         count.(from(d in active, where: d.lane == ^lane)) >= lane_limit or
         count.(from(d in active, where: d.account_digest == ^account)) >=
           Limits.get(:account_provider_slots) or
         (background and
            count.(from(d in active, where: d.background)) >= Limits.get(:background_slots)),
       do: Repo.rollback(:provider_capacity)
  end

  defp provider_atom("openai"), do: :openai
  defp provider_atom("openrouter"), do: :openrouter
  defp hash(value), do: :crypto.hash(:sha256, value)
  defp update!(row, attrs), do: row |> Ecto.Changeset.change(attrs) |> Repo.update!(log: false)
end
