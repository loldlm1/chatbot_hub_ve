defmodule AgenticAssistantPlatformVe.AgentRuntime.Traces do
  @moduledoc "Current owner/native merchant authorization around bounded, first-party traces."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    ContentLifetime,
    Run,
    RunEvent,
    Scope,
    TraceContent,
    TraceProjection
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Authorization,
    Integration,
    Sessions,
    StaffSession
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Connections, ProviderConnection}

  @names ~w(catalog_search describe_resource get_resource search_resources describe_report query_report update_resource write_todos task)
  @phases ~w(started finished failed)

  def record(lease, kind, data, body \\ nil)

  def record(lease, kind, data, body) when kind in ["model", "tool", "plan"] and is_map(data) do
    Admission.with_lease(lease, fn run, _now ->
      if run.event_sequence >= 2_000, do: Repo.rollback(:trace_limit)

      data =
        Enum.reduce(data, %{}, fn
          {key, value}, acc when key in [:phase, "phase"] and value in @phases ->
            Map.put(acc, "phase", value)

          {key, value}, acc when key in [:name, "name"] and value in @names ->
            Map.put(acc, "name", value)

          _, acc ->
            acc
        end)

      run = Admission.update!(run, %{event_sequence: run.event_sequence + 1})

      event =
        Repo.insert!(
          %RunEvent{run_id: run.id, sequence: run.event_sequence, kind: kind, data: data},
          log: false
        )

      if not is_nil(body) do
        prepared = TraceContent.prepare(body, secrets(run))

        Repo.insert!(
          %TraceContent{
            run_id: run.id,
            event_id: event.id,
            encrypted_body: Jason.encode!(prepared),
            expires_at: run.content_expires_at
          },
          log: false
        )
      end

      event
    end)
  end

  def record(_, _, _, _), do: {:error, :invalid_event}

  def owner_list(ref, scope), do: owner(ref, scope, &list/1)
  def owner_show(ref, scope, id), do: owner(ref, scope, &detail(&1, id))
  def owner_content(ref, scope, id, event), do: owner(ref, scope, &content(&1, id, event))
  def merchant_list(ref), do: merchant(ref, &list/1)
  def merchant_show(ref, id), do: merchant(ref, &detail(&1, id))
  def merchant_content(ref, id, event), do: merchant(ref, &content(&1, id, event))

  defp owner(ref, scope, fun) do
    Repo.transaction(
      fn ->
        Connections.authorize_owner!(ref)
        Scope.lock!(scope)
        fun.(Scope.owned_query(Run, scope))
      end,
      log: false
    )
  end

  defp merchant(ref, fun) do
    with {:ok, authority} <- Authorization.check(ref), true <- authority.trace_access do
      Repo.transaction(
        fn ->
          {session, integration} = Sessions.locked_snapshot!(ref, ["ready"])
          Sessions.local!(session.id, authority.tenant_id, DateTime.utc_now())

          unless session.tenant_id == authority.tenant_id and
                   session.store_id == authority.store_id and
                   session.delegation_id == authority.delegation_id and
                   integration.version == authority.integration.version,
                 do: Repo.rollback(:admin_authorization_required)

          query =
            Scope.owned_query(Run, {:tenant, authority.tenant_id})
            |> where(
              [r],
              r.commerce_store_id == ^authority.store_id and
                r.commerce_issuer == ^authority.integration.issuer
            )

          fun.(query)
        end,
        log: false
      )
    else
      false -> {:error, :trace_forbidden}
      error -> error
    end
  end

  defp list(query) do
    Repo.all(
      from(r in query, where: is_nil(r.parent_id), order_by: [desc: r.inserted_at], limit: 50),
      log: false
    )
    |> Enum.map(&TraceProjection.summary/1)
  end

  defp detail(query, id) do
    run = run!(query, id)
    TraceProjection.detail(run, query)
  end

  defp content(query, id, event) do
    run = run!(query, id)
    now = DateTime.utc_now()
    ContentLifetime.current!(run, now)
    ids = from(r in query, where: r.id == ^run.id or r.parent_id == ^run.id, select: r.id)
    event = positive_id(event)

    row =
      Repo.one(
        from(c in TraceContent,
          where: c.run_id in subquery(ids) and c.event_id == ^event and c.expires_at > ^now
        ),
        log: false
      ) || Repo.rollback(:not_found)

    decoded = Jason.decode!(row.encrypted_body)
    %{body: decoded["body"], redacted: decoded["redacted"], truncated: decoded["truncated"]}
  end

  defp run!(query, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Run{} = run <- Repo.one(from(r in query, where: r.id == ^id), log: false),
         do: run,
         else: (_ -> Repo.rollback(:not_found))
  end

  defp positive_id(value) when is_integer(value) and value > 0, do: value

  defp positive_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} when id > 0 -> id
      _ -> Repo.rollback(:not_found)
    end
  end

  defp positive_id(_), do: Repo.rollback(:not_found)

  defp secrets(run) do
    values =
      Scope.owned_query(ProviderConnection, Scope.of(run))
      |> select([c], c.encrypted_credentials)
      |> Repo.all(log: false)

    values =
      if run.admin_session_id do
        session = Repo.get!(StaffSession, run.admin_session_id, log: false)
        integration = Repo.get!(Integration, session.integration_id, log: false)
        [session.encrypted_grant, integration.encrypted_token | values]
      else
        values
      end

    Enum.flat_map(values, fn
      value when is_binary(value) ->
        case Jason.decode(value) do
          {:ok, data} when is_map(data) -> leaves(data)
          _ -> [value]
        end

      _ ->
        []
    end)
  end

  defp leaves(map) when is_map(map), do: Enum.flat_map(Map.values(map), &leaves/1)
  defp leaves(value) when is_binary(value) and byte_size(value) >= 8, do: [value]
  defp leaves(_), do: []
end
