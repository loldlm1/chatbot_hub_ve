defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectLedger do
  @moduledoc "Durable write intent fences cancellation and recovery until native terminal evidence."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run, Scope}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approval, Effect}
  @unresolved ~w(dispatching unknown)

  @doc false
  def held?(%Run{} = run) do
    root = if run.id == run.root_id, do: run, else: Repo.get!(Run, run.root_id, log: false)

    root.status == "blocked_unknown" or
      Repo.exists?(
        from(e in Effect,
          where: e.root_id == ^run.root_id and e.status in ^@unresolved
        ),
        log: false
      )
  end

  @doc false
  def hold!(%Run{} = run) do
    root = Admission.get_locked!(Scope.of(run), run.root_id)

    Repo.update_all(
      from(e in Effect, where: e.root_id == ^root.id and e.status == "dispatching"),
      [set: [status: "unknown", updated_at: DateTime.utc_now()]],
      log: false
    )

    root =
      if root.status == "blocked_unknown",
        do: root,
        else:
          Admission.update!(root, %{
            status: "blocked_unknown",
            fence: root.fence + 1,
            lease_token: nil,
            lease_until: nil,
            active_until: nil,
            approval_until: nil,
            terminal_reason: "unknown_native_effect"
          })

    Repo.update_all(
      from(r in Run,
        where:
          r.parent_id == ^root.id and
            r.status in ["queued", "running", "awaiting_approval"]
      ),
      [set: [status: "cancelled", lease_token: nil, lease_until: nil], inc: [fence: 1]],
      log: false
    )

    root
  end

  def begin_dispatch(lease, approval_id, authority_digest, manifest_digest) do
    Admission.with_lease(lease, fn run, now ->
      unless run.profile == "admin" and is_nil(run.parent_id) and not held?(run),
        do: Repo.rollback(:write_unavailable)

      approval =
        Repo.one(
          from(a in Approval,
            where:
              a.id == ^approval_id and a.run_id == ^run.id and
                a.session_id == ^run.admin_session_id,
            lock: "FOR UPDATE"
          ),
          log: false
        )

      unless approval && approval.status == "approved" &&
               approval.authority_digest == authority_digest &&
               approval.manifest_digest == manifest_digest &&
               DateTime.compare(approval.expires_at, now) == :gt,
             do: Repo.rollback(:approval_required)

      approval
      |> Ecto.Changeset.change(status: "consumed", encrypted_native_nonce: nil)
      |> Repo.update!(log: false)

      Repo.insert!(
        %Effect{
          root_id: run.root_id,
          run_id: run.id,
          approval_id: approval.id,
          operation_id: approval.operation_id,
          action_digest: approval.action_digest
        },
        log: false
      )
    end)
  end

  def unknown(effect_id) do
    Admission.transaction(fn _ ->
      effect = Repo.get!(Effect, effect_id, log: false)
      run = Repo.get!(Run, effect.root_id, log: false)
      if effect.status in @unresolved, do: hold!(run), else: run
    end)
  end

  @doc false
  def record_native_receipt(effect_id, operation_id, outcome, integration_id, store_id)
      when outcome in ["applied", "confirmed_not_applied"] do
    Admission.transaction(fn _ ->
      effect = Repo.get!(Effect, effect_id, log: false)
      root = Repo.get!(Run, effect.root_id, log: false)

      session =
        Repo.get!(
          AgenticAssistantPlatformVe.AgentRuntime.Admin.StaffSession,
          root.admin_session_id,
          log: false
        )

      unless effect.operation_id == operation_id and session.integration_id == integration_id and
               session.store_id == store_id,
             do: Repo.rollback(:invalid_effect_evidence)

      if effect.status not in @unresolved and effect.status != outcome,
        do: Repo.rollback(:conflicting_effect_evidence)

      effect =
        effect
        |> Ecto.Changeset.change(status: outcome, evidence_source: "native_operation_receipt")
        |> Repo.update!(log: false)

      if root.status == "blocked_unknown" and
           not Repo.exists?(
             from(e in Effect,
               where: e.root_id == ^root.id and e.status in ^@unresolved
             ),
             log: false
           ) do
        Admission.update!(root, %{
          status: "failed",
          terminal_reason: "reconciled_" <> outcome,
          fence: root.fence + 1,
          lease_token: nil,
          lease_until: nil
        })
      end

      effect
    end)
  end

  def record_native_receipt(_, _, _, _, _), do: {:error, :invalid_effect_evidence}
end
