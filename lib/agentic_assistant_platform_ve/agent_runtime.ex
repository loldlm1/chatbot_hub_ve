defmodule AgenticAssistantPlatformVe.AgentRuntime do
  @moduledoc "Application-owned, scoped and durable execution around BeamWeaver."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    Lease,
    Limits,
    Run,
    RunEvent,
    RunWorker,
    Scope
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectLedger

  @terminal ~w(completed failed cancelled expired unavailable)
  @owned ~w(queued running awaiting_approval blocked_unknown)

  def enqueue(_scope, %{profile: "admin", chat_session_id: _}),
    do: {:error, :admin_session_required}

  def enqueue({:tenant, tenant_id} = scope, %{
        profile: "admin",
        admin_conversation_id: conversation_id,
        authorization:
          %AgenticAssistantPlatformVe.AgentRuntime.Admin.Authorization.Authority{} = authority
      })
      when is_binary(conversation_id) do
    Admission.transaction(fn now ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      attrs = Scope.lock!(scope)
      unless authority.tenant_id == tenant_id, do: Repo.rollback(:admin_authorization_required)

      AgenticAssistantPlatformVe.AgentRuntime.Admin.Sessions.local!(
        authority.session_id,
        tenant_id,
        now
      )

      conversation =
        Repo.one(
          from(c in AgenticAssistantPlatformVe.AgentRuntime.Admin.Conversation,
            where:
              c.id == ^conversation_id and c.session_id == ^authority.session_id and
                c.tenant_id == ^tenant_id and c.status == "active",
            lock: "FOR SHARE"
          ),
          log: false
        )

      unless conversation, do: Repo.rollback(:admin_authorization_required)
      key = "admin:" <> conversation.id
      assert_queue!(scope, key)
      id = Ecto.UUID.generate()

      run =
        Repo.insert!(
          struct!(
            Run,
            Map.merge(attrs, %{
              id: id,
              root_id: id,
              profile: "admin",
              admin_session_id: authority.session_id,
              admin_conversation_id: conversation.id,
              commerce_store_id: authority.store_id || conversation_store!(authority.session_id),
              commerce_issuer: conversation_issuer!(authority.session_id),
              conversation_key: key,
              queued_until: DateTime.add(now, Limits.queue_ms("admin"), :millisecond)
            })
          ),
          log: false
        )

      enqueue_job!(run)
      run
    end)
  end

  def enqueue(scope, %{profile: profile, chat_session_id: session_id})
      when profile in ["storefront", "admin"] and is_integer(session_id) do
    Admission.transaction(fn now ->
      unless Limits.enabled?(), do: Repo.rollback(:runtime_disabled)
      attrs = Scope.lock!(scope)
      session = Scope.session!(scope, session_id, now)
      key = "chat:" <> Integer.to_string(session.id)

      if Repo.exists?(
           from(r in Run,
             where: r.conversation_key == ^key and is_nil(r.parent_id) and r.status in ^@owned
           ),
           log: false
         ),
         do: Repo.rollback(:conversation_busy)

      queued = Scope.owned_query(Run, scope)

      if Repo.aggregate(
           from(r in queued, where: r.status == "queued" and is_nil(r.parent_id)),
           :count,
           log: false
         ) >= Limits.get(:queue_roots),
         do: Repo.rollback(:queue_full)

      id = Ecto.UUID.generate()

      run =
        struct!(
          Run,
          Map.merge(attrs, %{
            id: id,
            root_id: id,
            profile: profile,
            chat_session_id: session.id,
            conversation_key: key,
            queued_until: DateTime.add(now, Limits.queue_ms(profile), :millisecond)
          })
        )

      run =
        run
        |> AgenticAssistantPlatformVe.AgentRuntime.TraceScope.bind_storefront()
        |> Repo.insert!(log: false)

      enqueue_job!(run)
      run
    end)
  end

  def enqueue(_, _), do: {:error, :invalid_run}

  defp assert_queue!(scope, key) do
    if Repo.exists?(
         from(r in Run,
           where:
             r.conversation_key == ^key and
               is_nil(r.parent_id) and r.status in ^@owned
         ),
         log: false
       ),
       do: Repo.rollback(:conversation_busy)

    scoped = Scope.owned_query(Run, scope)

    if Repo.aggregate(
         from(r in scoped, where: r.status == "queued" and is_nil(r.parent_id)),
         :count,
         log: false
       ) >= Limits.get(:queue_roots),
       do: Repo.rollback(:queue_full)
  end

  def enqueue_child(%Lease{} = lease) do
    Admission.with_lease(lease, fn parent, now ->
      if parent.parent_id, do: Repo.rollback(:child_depth_exceeded)

      if parent.child_count >= Limits.children(parent.profile),
        do: Repo.rollback(:child_limit_exceeded)

      Admission.update!(parent, %{child_count: parent.child_count + 1})

      child = %Run{
        id: Ecto.UUID.generate(),
        root_id: parent.id,
        parent_id: parent.id,
        tenant_id: parent.tenant_id,
        organization_id: parent.organization_id,
        chat_session_id: parent.chat_session_id,
        admin_session_id: parent.admin_session_id,
        admin_conversation_id: parent.admin_conversation_id,
        commerce_store_id: parent.commerce_store_id,
        commerce_issuer: parent.commerce_issuer,
        content_expires_at: parent.content_expires_at,
        conversation_key: parent.conversation_key,
        profile: parent.profile,
        profile_version: parent.profile_version,
        purpose: "child",
        queued_until:
          Admission.min_time(
            DateTime.add(now, Limits.queue_ms(parent.profile), :millisecond),
            parent.active_until
          ),
        remaining_active_ms: DateTime.diff(parent.active_until, now, :millisecond)
      }

      child = Repo.insert!(child, log: false)
      enqueue_job!(child)
      child
    end)
  end

  def cancel(scope, id) do
    Admission.transaction(fn _now ->
      Scope.lock!(scope)
      run = Admission.get_locked!(scope, id)
      cancel_tree!(run, "cancelled")
      Repo.get!(Run, run.id, log: false)
    end)
    |> notify_terminal()
  end

  @doc false
  def cancel_tree!(%Run{} = run, status) when status in @terminal do
    if EffectLedger.held?(run) do
      EffectLedger.hold!(run)
    else
      cancel_unheld_tree!(run, status)
    end
  end

  defp cancel_unheld_tree!(run, status) do
    query =
      from(r in Run,
        where:
          (r.id == ^run.id or r.parent_id == ^run.id) and
            r.status in ["queued", "running", "awaiting_approval"]
      )

    Repo.update_all(
      query,
      [set: [status: status, lease_token: nil, lease_until: nil], inc: [fence: 1]],
      log: false
    )

    run
    |> Repo.reload!(log: false)
    |> AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.project_terminal!()
  end

  @doc false
  def enqueue_job!(%Run{id: id, parent_id: parent}) do
    queue = if parent, do: :agent_children, else: :agents
    %{run_id: id} |> RunWorker.new(queue: queue) |> Oban.insert!()
  end

  def emit(%Lease{} = lease, "status", %{"status" => value})
      when value in ~w(running waiting completed failed late) do
    Admission.with_lease(lease, fn run, _now ->
      run = Admission.update!(run, %{event_sequence: run.event_sequence + 1})

      Repo.insert!(
        %RunEvent{
          run_id: run.id,
          sequence: run.event_sequence,
          kind: "status",
          data: %{"status" => value}
        },
        log: false
      )
    end)
  end

  def emit(%Lease{}, _, _), do: {:error, :invalid_event}

  def finish(%Lease{} = lease, status) when status in @terminal do
    Admission.with_lease(lease, fn run, _now ->
      if EffectLedger.held?(run), do: EffectLedger.hold!(run), else: finish_unheld!(run, status)
    end)
    |> notify_terminal()
  end

  defp conversation_store!(id),
    do:
      Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Admin.StaffSession, id, log: false).store_id

  defp conversation_issuer!(id) do
    session =
      Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Admin.StaffSession, id, log: false)

    Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration, session.integration_id,
      log: false
    ).issuer
  end

  defp finish_unheld!(run, status) do
    if status == "completed" and
         Repo.exists?(from(r in Run, where: r.parent_id == ^run.id and r.status in ^@owned),
           log: false
         ),
       do: Repo.rollback(:children_active)

    if status != "completed", do: cancel_tree!(run, status)
    run = Repo.get!(Run, run.id, log: false)

    Admission.update!(run, %{
      status: status,
      fence: run.fence + 1,
      lease_token: nil,
      lease_until: nil
    })
  end

  defp notify_terminal({:ok, run} = result) do
    AgenticAssistantPlatformVe.AgentRuntime.TurnExecution.notify_terminal(run)
    result
  end

  defp notify_terminal(error), do: error

  def pause(%Lease{} = lease, "awaiting_approval") do
    Admission.with_lease(lease, fn run, now ->
      if Repo.exists?(from(r in Run, where: r.parent_id == ^run.id and r.status in ^@owned),
           log: false
         ),
         do: Repo.rollback(:children_active)

      Admission.update!(run, %{
        status: "awaiting_approval",
        fence: run.fence + 1,
        lease_token: nil,
        lease_until: nil,
        remaining_active_ms: DateTime.diff(run.active_until, now, :millisecond),
        active_until: nil,
        approval_until: DateTime.add(now, Limits.get(:approval_ms), :millisecond)
      })
    end)
  end

  @doc false
  def verify_paused(%Lease{} = lease) do
    Admission.transaction(fn now ->
      Scope.lock!(lease.scope)
      run = Admission.get_locked!(lease.scope, lease.run_id)

      unless run.root_id == lease.root_id and run.fence == lease.fence + 1 and
               run.status == "awaiting_approval" and
               DateTime.compare(run.approval_until, now) == :gt,
             do: Repo.rollback(:invalid_executor_transition)

      run
    end)
  end
end
