defmodule AgenticAssistantPlatformVe.Chat.TurnLifecycle do
  @moduledoc "Generation-fenced tenant turns and atomic accepted conversation state."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants}

  alias AgenticAssistantPlatformVe.Chat.{
    EventStore,
    Message,
    MessageStore,
    Redactor,
    Session,
    SessionStore,
    Turn,
    TurnStore
  }

  alias AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker
  @private [log: false, telemetry_event: nil, timeout: 3_000]
  @reasons ~w(provider_unavailable provider_timeout rate_limited provider_cooldown output_limit cancelled forbidden request_limit accounting_unavailable invalid_provider_response tenant_inactive deadline_exceeded context_limit summary_unavailable invalid_tool_call input_limit execution_failed event_unavailable stale_attempt stale_conversation session_expired session_closed worker_lost ambiguous_send)

  def claim(scope, identity, expected_generation \\ nil, expected_retry_count \\ nil) do
    with_locked(scope, identity, fn session, turn ->
      cond do
        not is_nil(expected_retry_count) and turn.retry_count != expected_retry_count ->
          Repo.rollback(:stale_attempt)

        not is_nil(expected_generation) and turn.attempt_generation != expected_generation ->
          Repo.rollback(:stale_attempt)

        turn.status == "running" ->
          Repo.rollback(:already_running)

        turn.status != "queued" ->
          Repo.rollback(:terminal_turn)

        turn.attempt_generation >= 1000 ->
          Repo.rollback(:attempt_limit)

        earlier_pending?(turn) ->
          Repo.rollback(:turn_pending)

        true ->
          now = SessionStore.utc_now()

          turn =
            turn
            |> Ecto.Changeset.change(
              status: "running",
              public_status: "thinking",
              attempt_generation: turn.attempt_generation + 1,
              conversation_version: session.conversation_version,
              started_at: now,
              deadline_at: DateTime.add(now, 120, :second)
            )
            |> Repo.update!(@private)

          case TurnDeadlineWorker.enqueue(
                 turn.tenant_id,
                 turn.id,
                 turn.attempt_generation,
                 turn.deadline_at
               ) do
            {:ok, %Oban.Job{conflict?: false}} -> :ok
            _ -> Repo.rollback(:enqueue_failed)
          end

          turn = EventStore.insert!(scope, session, turn, "turn.started", %{})
          {turn, snapshot!(scope, session, turn)}
      end
    end)
    |> case do
      {:ok, {turn, snapshot}} ->
        EventStore.notify(turn)
        {:ok, turn, snapshot}

      error ->
        error
    end
  end

  def complete(scope, %Turn{} = attempt, %{text: text} = result) do
    {text, _} = Redactor.redact(text)

    with :ok <- MessageStore.validate_answer(text) do
      with_locked(scope, attempt.id, fn session, turn ->
        require_current!(attempt, session, turn)
        session_attrs = summary_attrs!(session, turn, Map.get(result, :summary))
        sequence = TurnStore.user_sequence!(turn) + 1
        message = MessageStore.insert!(scope, session, "assistant", sequence, text)

        session
        |> Ecto.Changeset.change(
          session_attrs ++
            [
              conversation_version: session.conversation_version + 1,
              last_seen_at: SessionStore.utc_now()
            ]
        )
        |> Repo.update!(@private)

        completed =
          turn
          |> Ecto.Changeset.change(
            status: "completed",
            public_status: "completed",
            assistant_message_id: message.id,
            completed_at: SessionStore.utc_now()
          )
          |> Repo.update!(@private)

        EventStore.insert!(
          scope,
          session,
          completed,
          "turn.completed",
          EventStore.completed_payload(session, result)
        )
      end)
      |> EventStore.notify_result()
    end
  end

  def complete(_, _, _), do: {:error, :invalid_provider_response}

  def fail(scope, %Turn{} = attempt, reason) do
    SessionStore.settle_locked(scope, attempt.chat_session_id, fn session ->
      turn = TurnStore.locked!(scope, session, attempt.id)

      if turn.attempt_generation != attempt.attempt_generation or
           turn.retry_count != attempt.retry_count or
           turn.status not in ["queued", "running"],
         do: Repo.rollback(:stale_attempt)

      reason = safe_reason(reason)
      status = if reason == "cancelled", do: "cancelled", else: "failed"

      failed =
        turn
        |> Ecto.Changeset.change(
          status: status,
          public_status: status,
          error_type: reason,
          error_message: nil,
          completed_at: SessionStore.utc_now()
        )
        |> Repo.update!(@private)

      EventStore.insert!(scope, session, failed, "turn.#{status}", %{"reason" => reason})
    end)
    |> EventStore.notify_result()
  end

  def cancel(scope, session_id, origin, identity) do
    SessionStore.with_locked(scope, session_id, fn session ->
      SessionStore.require_origin!(scope, session, origin)
      turn = TurnStore.locked!(scope, session, identity)

      if turn.status in ["queued", "running"] do
        cancelled =
          turn
          |> Ecto.Changeset.change(
            status: "cancelled",
            public_status: "cancelled",
            error_type: "cancelled",
            error_message: nil,
            cancel_requested_at: SessionStore.utc_now(),
            completed_at: SessionStore.utc_now()
          )
          |> Repo.update!(@private)

        EventStore.insert!(scope, session, cancelled, "turn.cancelled", %{"reason" => "cancelled"})
      else
        turn
      end
    end)
    |> EventStore.notify_result()
  end

  def check(scope, %Turn{} = attempt) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         %Turn{} = turn <- TurnStore.get(scope, attempt.id),
         %Session{} = session <- SessionStore.get(scope, turn.chat_session_id),
         {:ok, _} <- SessionStore.ensure_active(session) do
      cond do
        turn.status != "running" or turn.attempt_generation != attempt.attempt_generation ->
          {:error, :cancelled}

        turn.conversation_version != session.conversation_version ->
          {:error, :stale_conversation}

        deadline_due?(turn.deadline_at) ->
          {:error, :deadline_exceeded}

        true ->
          :ok
      end
    else
      {:error, _} = error -> error
      _ -> {:error, :cancelled}
    end
  end

  def deadline_due?(%DateTime{} = time),
    do: DateTime.compare(time, SessionStore.utc_now()) != :gt

  def deadline_due?(_), do: true

  defp with_locked(scope, identity, fun) do
    case TurnStore.get(scope, identity) do
      %Turn{} = turn ->
        SessionStore.with_locked(scope, turn.chat_session_id, fn session ->
          fun.(session, TurnStore.locked!(scope, session, identity))
        end)

      nil ->
        case Tenants.ensure_active_scope(scope) do
          {:error, _} = error -> error
          _ -> {:error, :not_found}
        end
    end
  end

  defp earlier_pending?(turn) do
    sequence = TurnStore.user_sequence!(turn)

    Repo.exists?(
      from(t in Turn,
        join: m in Message,
        on: m.id == t.user_message_id,
        where:
          t.tenant_id == ^turn.tenant_id and t.chat_session_id == ^turn.chat_session_id and
            t.status in ["queued", "running"] and m.sequence < ^sequence
      ),
      @private
    )
  end

  defp snapshot!(scope, session, turn) do
    last = TurnStore.user_sequence!(turn)

    summary =
      if session.summary_redacted do
        %{
          tenant_id: scope.tenant_id,
          session_public_id: session.public_id,
          text: session.summary_redacted,
          covered_sequence: session.summary_covered_sequence,
          version: session.summary_version,
          expires_at: session.summary_expires_at
        }
      end

    %{
      tenant_id: scope.tenant_id,
      session_public_id: session.public_id,
      turn_public_id: turn.public_id,
      version: session.conversation_version,
      attempt: turn.attempt_generation,
      last_sequence: last,
      summary: summary,
      messages: MessageStore.snapshot_rows!(scope, session, last)
    }
  end

  @doc false
  def require_current!(attempt, session, turn) do
    cond do
      turn.status != "running" or turn.cancel_requested_at != nil or
        turn.attempt_generation != attempt.attempt_generation or
          turn.retry_count != attempt.retry_count ->
        Repo.rollback(:stale_attempt)

      deadline_due?(turn.deadline_at) ->
        Repo.rollback(:deadline_exceeded)

      turn.conversation_version != session.conversation_version ->
        Repo.rollback(:stale_conversation)

      true ->
        :ok
    end
  end

  defp summary_attrs!(_session, _turn, nil), do: []

  defp summary_attrs!(session, turn, %{
         text: text,
         covered_sequence: covered,
         expected_version: version
       })
       when is_binary(text) and byte_size(text) in 1..600 and
              is_integer(covered) and covered > 0 do
    {text, _} = Redactor.redact(text)

    if version != turn.conversation_version or version != session.conversation_version or
         not String.valid?(text) or byte_size(text) not in 1..600 or
         covered < (session.summary_covered_sequence || 0) or
         covered > TurnStore.user_sequence!(turn),
       do: Repo.rollback(:stale_summary)

    [
      summary_redacted: text,
      summary_covered_sequence: covered,
      summary_version: session.conversation_version + 1,
      summary_expires_at: session.expires_at
    ]
  end

  defp summary_attrs!(_, _, _), do: Repo.rollback(:invalid_summary)
  defp safe_reason(reason) when is_atom(reason), do: safe_reason(Atom.to_string(reason))
  defp safe_reason(reason) when reason in @reasons, do: reason
  defp safe_reason(_), do: "execution_failed"
end
