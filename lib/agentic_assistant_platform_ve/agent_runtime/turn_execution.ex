defmodule AgenticAssistantPlatformVe.AgentRuntime.TurnExecution do
  @moduledoc "Binds native execution to one authoritative turn generation and fenced transcript commit."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CatalogEvidence,
    ExecutionContext,
    FinalAnswer,
    Run,
    Scope
  }

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.{MessageStore, Session, Turn, TurnLifecycle}
  alias AgenticAssistantPlatformVe.Tenants.Scope, as: TenantScope

  def enqueue(scope, %Turn{id: id}) do
    Admission.transaction(fn now -> enqueue!(scope, id, now) end)
  end

  @doc false
  def lock_scope!(scope), do: Scope.lock!(owner(scope))

  @doc false
  def lock_turn!(scope, id) do
    turn =
      Repo.one(
        from(t in Scope.owned_query(Turn, owner(scope)), where: t.id == ^id, lock: "FOR UPDATE"),
        log: false
      ) || Repo.rollback(:not_found)

    unless TurnLifecycle.ensure_scope(scope, turn) == :ok, do: Repo.rollback(:not_found)
    turn
  end

  @doc false
  def cancel_binding!(turn) do
    case Repo.get_by(Run, [chat_turn_id: turn.id, turn_generation: turn.retry_count], log: false) do
      %Run{status: status} = run
      when status in ["queued", "running", "awaiting_approval", "blocked_unknown"] ->
        AgentRuntime.cancel_tree!(run, "cancelled")

      _ ->
        :ok
    end
  end

  @doc false
  def cancellation_pending?(%Run{chat_turn_id: nil}), do: false

  def cancellation_pending?(%Run{} = run) do
    case Repo.get(Turn, run.chat_turn_id, log: false) do
      %Turn{retry_count: generation} = turn when generation == run.turn_generation ->
        Scope.of(turn) == Scope.of(run) and turn.chat_session_id == run.chat_session_id and
          TurnLifecycle.cancellation_requested?(turn)

      _ ->
        false
    end
  end

  @doc false
  def settle_cancellation(run_id) do
    result =
      Admission.transaction(fn _ ->
        run = Repo.one(from(r in Run, where: r.id == ^run_id, lock: "FOR UPDATE"), log: false)
        if run && cancellation_pending?(run), do: AgentRuntime.cancel_tree!(run, "cancelled")
        if run, do: Repo.reload!(run, log: false)
      end)

    case result do
      {:ok, run} -> notify_terminal(run)
      _ -> :ok
    end

    :ok
  end

  @doc false
  def settle_unavailable(scope, id, fence) do
    result =
      Admission.transaction(fn _ ->
        run = Admission.get_locked!(scope, id)

        if run.fence == fence and run.status in ["queued", "running"],
          do: AgentRuntime.cancel_tree!(run, "unavailable")

        Repo.reload!(run, log: false)
      end)

    case result do
      {:ok, run} -> notify_terminal(run)
      _ -> :ok
    end

    :ok
  end

  @doc false
  def enqueue!(scope, id, now) do
    owner = owner(scope)
    Scope.lock!(owner)

    turn =
      Repo.one(from(t in Scope.owned_query(Turn, owner), where: t.id == ^id, lock: "FOR UPDATE"),
        log: false
      ) || Repo.rollback(:not_found)

    session = Scope.session!(owner, turn.chat_session_id, now)

    unless turn.assistant_id == session.assistant_id and
             TurnLifecycle.ensure_scope(scope, turn) == :ok,
           do: Repo.rollback(:not_found)

    existing =
      Repo.get_by(Run, [chat_turn_id: turn.id, turn_generation: turn.retry_count], log: false)

    if existing do
      existing
    else
      unless turn.status == "queued", do: Repo.rollback(:turn_not_queued)

      case AgentRuntime.enqueue(owner, %{profile: "storefront", chat_session_id: session.id}) do
        {:ok, run} ->
          Admission.update!(run, %{chat_turn_id: turn.id, turn_generation: turn.retry_count})

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end
  end

  def start(lease) do
    Admission.with_lease(lease, fn run, now ->
      {_current, turn} = current!(run, now)
      ensure_open!(turn)

      attrs = %{
        status: "running",
        public_status: "thinking",
        started_at: turn.started_at || DateTime.truncate(now, :second),
        deadline_at: DateTime.truncate(run.active_until, :second)
      }

      updated = turn |> Turn.update_changeset(attrs) |> Repo.update!(log: false)
      TurnLifecycle.preload(updated)
    end)
  end

  def complete(lease, content) do
    Admission.with_lease(lease, fn run, now ->
      {current, turn} = current!(run, now)
      ensure_open!(turn)
      unless turn.status == "running", do: Repo.rollback(:turn_not_running)

      with {:ok, evidence} <- CatalogEvidence.context(lease),
           {:ok, answer} <- FinalAnswer.validate(content, evidence),
           {:ok, %{message: message}} <-
             MessageStore.append_assistant(current.scope, current.session, answer.content,
               metadata: Map.put(completion_metadata(run), "grounding", answer.grounding)
             ),
           {:ok, message} <-
             message
             |> Ecto.Changeset.change(
               retention_until: DateTime.truncate(run.content_expires_at, :second)
             )
             |> Repo.update(log: false),
           {:ok, completed} <- TurnLifecycle.mark_completed(current.scope, turn, message, []) do
        unless completed.status == "completed" and completed.assistant_message_id == message.id,
          do: Repo.rollback(:turn_not_running)

        Admission.update!(run, %{
          status: "completed",
          fence: run.fence + 1,
          lease_token: nil,
          lease_until: nil
        })

        Repo.preload(completed, [:assistant_message], force: true)
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp completion_metadata(run) do
    from(d in AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch,
      where: d.run_id == ^run.id and not is_nil(d.attempt) and d.outcome == "completed",
      order_by: [desc: d.finished_at, desc: d.id],
      limit: 1,
      select: %{provider: d.provider, model: d.model}
    )
    |> Repo.one(log: false)
    |> case do
      %{provider: provider, model: model} -> %{"provider" => provider, "model" => model}
      nil -> %{"provider" => "unknown", "model" => "unknown"}
    end
  end

  def progress(lease, phase) when phase in ["understanding", "checking_catalog", "answering"] do
    Admission.with_lease(lease, fn run, now ->
      {current, turn} = current!(run, now)
      ensure_open!(turn)
      status = if phase == "checking_catalog", do: "tool_running", else: "thinking"
      metadata = AgenticAssistantPlatformVe.Chat.ToolActivity.progress_metadata(phase)

      case TurnLifecycle.update_public_status(current.scope, turn, status, metadata) do
        {:ok, updated} -> updated
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc false
  def current!(run, now) do
    unless run.purpose == "chat" and is_integer(run.chat_turn_id) and
             is_integer(run.turn_generation),
           do: Repo.rollback(:turn_binding_unavailable)

    current = ExecutionContext.load!(run, now)

    turn =
      Repo.one(
        from(t in Scope.owned_query(Turn, Scope.of(run)),
          where: t.id == ^run.chat_turn_id,
          lock: "FOR UPDATE"
        ),
        log: false
      ) || Repo.rollback(:turn_binding_unavailable)

    unless turn.chat_session_id == current.session.id and
             turn.assistant_id == current.session.assistant_id and
             turn.retry_count == run.turn_generation,
           do: Repo.rollback(:stale_turn_generation)

    {current, turn}
  end

  @doc false
  def authorize!(%Run{tenant_id: tenant, organization_id: nil, purpose: "chat"} = run, now)
      when is_integer(tenant) and is_integer(run.chat_turn_id) and is_integer(run.turn_generation) do
    foreign =
      from(e in CatalogEvidence.Row,
        where: e.run_id == ^run.id and e.source_tenant_id != ^tenant,
        select: 1
      )

    # Admission already holds the active tenant and root. Lock the current
    # session and turn together; the evidence subquery uses the same snapshot.
    # This path needs authority facts, not a second full retrieval context.
    current =
      Repo.one(
        from(s in Session,
          join: t in Turn,
          on: t.id == ^run.chat_turn_id,
          where:
            s.id == ^run.chat_session_id and s.tenant_id == ^tenant and
              is_nil(s.organization_id) and s.status == "active" and s.expires_at > ^now and
              t.tenant_id == ^tenant and is_nil(t.organization_id),
          select: {s, t, exists(subquery(foreign))},
          lock: fragment("FOR SHARE OF ? FOR UPDATE OF ?", s, t)
        ),
        log: false
      )

    case current do
      {session, turn, foreign?} ->
        if session.assistant_id, do: Scope.session!(Scope.of(run), session.id, now)
        if foreign?, do: Repo.rollback(:knowledge_scope_changed)

        unless turn.chat_session_id == session.id and turn.assistant_id == session.assistant_id and
                 turn.retry_count == run.turn_generation,
               do: Repo.rollback(:stale_turn_generation)

        ensure_open!(turn)
        session

      nil ->
        # Preserve precise denial reasons for missing or invalid bindings.
        authorize_current!(run, now)
    end
  end

  def authorize!(run, now) do
    authorize_current!(run, now)
  end

  defp authorize_current!(run, now) do
    {current, turn} = current!(run, now)
    ensure_open!(turn)
    current.session
  end

  @doc false
  def project_terminal!(%Run{chat_turn_id: nil}), do: :ok

  def project_terminal!(%Run{} = run) do
    turn =
      Repo.one(
        from(t in Scope.owned_query(Turn, Scope.of(run)),
          where: t.id == ^run.chat_turn_id,
          lock: "FOR UPDATE"
        ),
        log: false
      )

    if turn && turn.retry_count == run.turn_generation &&
         turn.chat_session_id == run.chat_session_id && turn.status in ["queued", "running"] do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs =
        if run.status == "cancelled" do
          %{
            status: "cancelled",
            public_status: "cancelled",
            completed_at: now,
            metadata:
              Map.merge(turn.metadata || %{}, %{
                "cancellation_requested" => true,
                "cancellation_settled_at" => DateTime.to_iso8601(now)
              })
          }
        else
          type = if run.status == "expired", do: "timeout", else: "provider_unavailable"

          %{
            status: "failed",
            public_status: "failed",
            completed_at: now,
            error_type: type,
            error_message: "Assistant unavailable"
          }
        end

      turn |> Turn.update_changeset(attrs) |> Repo.update!(log: false)
    end

    :ok
  end

  @doc false
  def notify_terminal(%Run{chat_turn_id: id, turn_generation: generation}) when is_integer(id) do
    case Repo.get(Turn, id, log: false) do
      %Turn{retry_count: ^generation, status: "cancelled"} = turn ->
        AgenticAssistantPlatformVe.Chat.TurnEvents.broadcast(
          turn,
          AgenticAssistantPlatformVe.Chat.TurnEvents.cancelled_event(turn)
        )

      %Turn{retry_count: ^generation, status: "failed"} = turn ->
        AgenticAssistantPlatformVe.Chat.TurnEvents.broadcast(
          turn,
          AgenticAssistantPlatformVe.Chat.TurnEvents.failed_event(turn)
        )

      _ ->
        :ok
    end
  end

  def notify_terminal(_), do: :ok

  defp ensure_open!(turn) do
    unless turn.status in ["queued", "running"] and
             not TurnLifecycle.cancellation_requested?(turn),
           do: Repo.rollback(:turn_cancelled)
  end

  defp owner(%TenantScope{tenant_id: id}), do: {:tenant, id}
  defp owner(%RuntimeScope{scope_type: "tenant", tenant_id: id}), do: {:tenant, id}

  defp owner(%RuntimeScope{scope_type: "organization", organization_id: id}),
    do: {:organization, id}
end
