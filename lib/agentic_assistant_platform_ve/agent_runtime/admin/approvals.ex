defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Approvals do
  @moduledoc "Exact native previews and durable human decisions; tools cannot grant approval."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approval,
    Authorization,
    Client,
    Content,
    EffectLedger,
    MCPClient,
    Sessions,
    ToolCatalog,
    Tools
  }

  def preview(
        lease,
        %{
          id: interrupt_id,
          value: %{
            type: "tool_approval",
            name: "update_resource",
            tool_call_id: call_id,
            args: args
          }
        },
        opts \\ []
      )
      when is_binary(interrupt_id) and byte_size(interrupt_id) in 1..256 and is_binary(call_id) and
             byte_size(call_id) in 1..256 do
    with {:ok, run, authority, catalog} <-
           Tools.authorize_call(lease, "update_resource", args, opts),
         true <- is_nil(run.parent_id),
         {:ok, native} <-
           Client.request(
             authority.integration,
             :preview,
             authority.delegation_id,
             %{tool: "update_resource", arguments: args},
             authority.bearer,
             opts
           ),
         {:ok, expiry} <- validate_preview(native, args),
         {:ok, result} <-
           Admission.with_lease(lease, fn run, _now ->
             approval =
               Repo.insert!(
                 %Approval{
                   run_id: run.id,
                   session_id: run.admin_session_id,
                   operation_id: native["operation_id"],
                   interrupt_id: interrupt_id,
                   tool_call_id: call_id,
                   manifest_digest: catalog.digest,
                   authority_digest: authority.digest,
                   action_digest: native["action_digest"],
                   decision_digest: digest({"update_resource", args, call_id, interrupt_id}),
                   encrypted_payload:
                     Jason.encode!(%{
                       "arguments" => args,
                       "preview" => safe_preview(native, authority)
                     }),
                   encrypted_native_nonce: native["approval_nonce"],
                   expires_at: Admission.min_time(expiry, authority.expires_at),
                   content_expires_at: run.content_expires_at
                 },
                 log: false
               )

             case AgentRuntime.pause(lease, "awaiting_approval") do
               {:ok, _} -> public(approval)
               {:error, reason} -> Repo.rollback(reason)
             end
           end) do
      {:ok, result}
    else
      _ -> {:error, :approval_unavailable}
    end
  end

  def get(ref, approval_id, opts \\ []) do
    with {:ok, authority} <- Authorization.check(ref, opts),
         %Approval{} = approval <- owned(approval_id, authority),
         true <-
           DateTime.compare(approval.content_expires_at, DateTime.utc_now()) == :gt and
             not is_nil(approval.encrypted_payload),
         true <- approval.authority_digest == authority.digest do
      {:ok, public(approval)}
    else
      _ -> {:error, :approval_unavailable}
    end
  end

  def decide(ref, id, decision, action_digest, opts \\ [])

  def decide(ref, id, decision, action_digest, opts) when decision in ["approve", "reject"] do
    with {:ok, authority} <- Authorization.check(ref, opts),
         {:ok, catalog} <- ToolCatalog.discover(authority, opts),
         {:ok, approval} <- claim_decision(ref, id, decision, action_digest, authority, catalog),
         :ok <- native_decision(approval, decision, authority, opts),
         {:ok, current} <- Authorization.check(ref, opts),
         true <- current.digest == authority.digest,
         {:ok, result} <- finish_decision(ref, approval, decision, current) do
      {:ok, result}
    else
      _ -> {:error, :approval_unavailable}
    end
  end

  def decide(_, _, _, _, _), do: {:error, :approval_unavailable}

  def execute(lease, args, tool_call_id, opts \\ []) do
    with {:ok, run, authority, catalog} <-
           Tools.authorize_call(lease, "update_resource", args, opts),
         %Approval{} = approval <-
           Repo.one(
             from(a in Approval,
               where:
                 a.run_id == ^run.id and
                   a.tool_call_id == ^tool_call_id and a.status == "approved"
             ),
             log: false
           ),
         true <-
           approval.encrypted_payload &&
             Jason.decode!(approval.encrypted_payload)["arguments"] == args,
         true <-
           approval.decision_digest ==
             digest({"update_resource", args, tool_call_id, approval.interrupt_id}),
         {:ok, effect} <-
           EffectLedger.begin_dispatch(lease, approval.id, authority.digest, catalog.digest) do
      dispatch(effect, authority, args, opts)
    else
      _ -> {:error, :approval_required}
    end
  end

  defp dispatch(effect, authority, args, opts) do
    result =
      MCPClient.call(
        authority,
        "update_resource",
        args,
        Keyword.put(opts, :operation_id, effect.operation_id)
      )

    case result do
      {:ok, %{"operation_id" => id, "outcome" => "applied"} = data}
      when id == effect.operation_id ->
        case EffectLedger.record_native_receipt(
               effect.id,
               id,
               "applied",
               authority.integration.id,
               authority.store_id
             ) do
          {:ok, _} -> {:ok, data}
          _ -> unknown(effect)
        end

      _ ->
        unknown(effect)
    end
  rescue
    _ -> unknown(effect)
  catch
    _, _ -> unknown(effect)
  end

  defp unknown(effect) do
    EffectLedger.unknown(effect.id)
    {:error, :unknown_native_effect}
  end

  defp claim_decision(ref, id, decision, action_digest, authority, catalog) do
    Admission.transaction(fn now ->
      Scope.lock!({:tenant, authority.tenant_id})
      {session, _} = Sessions.locked_snapshot!(ref, ["ready"])
      approval = owned(id, authority) || Repo.rollback(:approval_unavailable)
      run = Admission.get_locked!({:tenant, authority.tenant_id}, approval.run_id)

      unless run.status == "awaiting_approval" and run.admin_session_id == session.id and
               approval.status == "pending" and approval.action_digest == action_digest and
               approval.authority_digest == authority.digest and
               approval.manifest_digest == catalog.digest and
               run.admin_manifest_digest == catalog.digest and
               DateTime.compare(approval.expires_at, now) == :gt,
             do: Repo.rollback(:approval_unavailable)

      updated =
        approval
        |> Ecto.Changeset.change(
          status: if(decision == "approve", do: "approving", else: "rejecting"),
          encrypted_native_nonce: nil
        )
        |> Repo.update!(log: false)

      %{updated | encrypted_native_nonce: approval.encrypted_native_nonce}
    end)
  end

  defp native_decision(_, "reject", _, _), do: :ok

  defp native_decision(approval, "approve", authority, opts) do
    case Client.request(
           authority.integration,
           :approve,
           {authority.delegation_id, approval.operation_id},
           %{
             approval_nonce: approval.encrypted_native_nonce,
             action_digest: approval.action_digest
           },
           authority.bearer,
           opts
         ) do
      {:ok, %{"operation_id" => id, "outcome" => "approved"}} when id == approval.operation_id ->
        :ok

      _ ->
        {:error, :approval_unavailable}
    end
  end

  defp finish_decision(ref, original, decision, authority) do
    Admission.transaction(fn now ->
      Scope.lock!({:tenant, authority.tenant_id})
      {session, _} = Sessions.locked_snapshot!(ref, ["ready"])
      approval = owned(original.id, authority) || Repo.rollback(:approval_unavailable)
      run = Admission.get_locked!({:tenant, authority.tenant_id}, approval.run_id)

      unless approval.status == if(decision == "approve", do: "approving", else: "rejecting") and
               run.status == "awaiting_approval" and run.admin_session_id == session.id and
               approval.authority_digest == authority.digest and
               DateTime.compare(approval.expires_at, now) == :gt,
             do: Repo.rollback(:approval_unavailable)

      approval =
        approval
        |> Ecto.Changeset.change(
          status: if(decision == "approve", do: "approved", else: "rejected")
        )
        |> Repo.update!(log: false)

      run =
        Admission.update!(run, %{
          status: "queued",
          fence: run.fence + 1,
          lease_token: nil,
          lease_until: nil,
          approval_until: nil,
          queued_until: Admission.min_time(DateTime.add(now, 120), approval.expires_at)
        })

      AgentRuntime.enqueue_job!(run)
      %{id: approval.id, status: approval.status}
    end)
  end

  def resume_decisions(run_id) do
    Repo.all(
      from(a in Approval, where: a.run_id == ^run_id and a.status in ["approved", "rejected"]),
      log: false
    )
    |> Map.new(fn approval ->
      type = if approval.status == "approved", do: "approve", else: "reject"
      {approval.interrupt_id, %{"type" => type}}
    end)
  end

  defp owned(id, authority) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      Repo.one(
        from(a in Approval,
          join: r in Run,
          on: a.run_id == r.id,
          where:
            a.id == ^id and a.session_id == ^authority.session_id and
              r.tenant_id == ^authority.tenant_id and r.admin_session_id == ^authority.session_id and
              r.content_expires_at > ^DateTime.utc_now()
        ),
        log: false
      )
    else
      _ -> nil
    end
  end

  defp validate_preview(p, args) do
    with "previewed" <- p["outcome"],
         {:ok, _} <- Ecto.UUID.cast(p["operation_id"]),
         digest when is_binary(digest) <- p["action_digest"],
         true <- Regex.match?(~r/\A[0-9a-f]{64}\z/, digest),
         nonce when is_binary(nonce) and byte_size(nonce) in 32..128 <- p["approval_nonce"],
         {:ok, expiry} <- Authorization.timestamp(p["expires_at"]),
         true <-
           DateTime.compare(expiry, DateTime.utc_now()) == :gt and
             DateTime.diff(expiry, DateTime.utc_now()) <= 900,
         %{"admin_name" => %{"before" => before, "after" => after_value}} <- p["changes"],
         true <-
           (is_binary(before) or is_nil(before)) and
             after_value == args["attributes"]["admin_name"],
         consequence when is_binary(consequence) and byte_size(consequence) in 1..1000 <-
           p["consequence"] do
      {:ok, expiry}
    else
      _ -> {:error, :invalid_preview}
    end
  end

  defp safe_preview(native, authority),
    do:
      Content.scrub(Map.take(native, ~w(changes consequence)), [
        authority.bearer,
        authority.integration.encrypted_token
      ])

  defp public(approval) do
    payload =
      if approval.encrypted_payload, do: Jason.decode!(approval.encrypted_payload), else: %{}

    preview = payload["preview"] || %{}
    target = Map.take(payload["arguments"] || %{}, ~w(resource id))

    %{
      id: approval.id,
      status: approval.status,
      expires_at: approval.expires_at,
      action_digest: approval.action_digest,
      target: target,
      changes: preview["changes"],
      consequence: preview["consequence"]
    }
  end

  defp digest(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
