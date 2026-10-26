defmodule AgenticAssistantPlatformVe.Chat.TurnStore do
  @moduledoc "Tenant-scoped input acceptance and explicit retry scheduling."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Chat.{Message, MessageStore, SessionStore, Turn}
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnWorker
  alias AgenticAssistantPlatformVe.Tenants
  @private [log: false, telemetry_event: nil, timeout: 3_000]

  def get(scope, id) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope) do
      query = from t in Turn, where: t.tenant_id == ^scope.tenant_id

      query =
        if is_integer(id),
          do: where(query, [t], t.id == ^id),
          else: where(query, [t], t.public_id == ^id)

      Repo.one(query, @private)
    else
      _ -> nil
    end
  end

  def submit(scope, session_id, origin, client_id, content) do
    with :ok <- valid_key(client_id),
         {:ok, content} <- MessageStore.validate_user_message(content) do
      SessionStore.with_locked(scope, session_id, fn session ->
        SessionStore.require_origin!(scope, session, origin)

        case Repo.get_by(
               Turn,
               [
                 tenant_id: scope.tenant_id,
                 chat_session_id: session.id,
                 client_turn_id: client_id
               ],
               @private
             ) do
          %Turn{} = turn ->
            {turn, :existing}

          nil ->
            sequence = MessageStore.reserve_pair!(session)
            message = MessageStore.insert!(scope, session, "user", sequence, content)

            turn =
              %Turn{}
              |> Turn.create_changeset(%{
                tenant_id: scope.tenant_id,
                chat_session_id: session.id,
                user_message_id: message.id,
                client_turn_id: client_id
              })
              |> Repo.insert!(@private)

            enqueue!(turn)
            {turn, :created}
        end
      end)
      |> expand()
    end
  end

  def retry(scope, session_id, origin, turn_id, retry_key) do
    with :ok <- valid_key(retry_key) do
      SessionStore.with_locked(scope, session_id, fn session ->
        SessionStore.require_origin!(scope, session, origin)
        turn = locked!(scope, session, turn_id)

        cond do
          Map.has_key?(turn.metadata["retry_keys"] || %{}, retry_key) ->
            {turn, :existing}

          turn.status not in ["failed", "cancelled"] ->
            Repo.rollback(:not_retryable)

          turn.attempt_generation >= 1000 or turn.retry_count >= 1000 ->
            Repo.rollback(:attempt_limit)

          later_turn?(turn) ->
            Repo.rollback(:stale_retry)

          true ->
            turn =
              turn
              |> Ecto.Changeset.change(
                status: "queued",
                public_status: "searching",
                error_type: nil,
                error_message: nil,
                started_at: nil,
                deadline_at: nil,
                completed_at: nil,
                cancel_requested_at: nil,
                conversation_version: nil,
                event_count: 0,
                event_bytes: 0,
                event_text_bytes: 0,
                last_retry_key: retry_key,
                metadata: %{
                  "retry_keys" =>
                    Map.put(
                      turn.metadata["retry_keys"] || %{},
                      retry_key,
                      turn.attempt_generation + 1
                    )
                },
                retry_count: turn.retry_count + 1
              )
              |> Repo.update!(@private)

            enqueue!(turn)
            {turn, :retried}
        end
      end)
      |> expand()
    end
  end

  def locked!(scope, session, identity) do
    query =
      from t in Turn,
        where:
          t.tenant_id == ^scope.tenant_id and
            t.chat_session_id == ^session.id,
        lock: "FOR UPDATE"

    query =
      if is_integer(identity),
        do: where(query, [t], t.id == ^identity),
        else: where(query, [t], t.public_id == ^identity)

    Repo.one(query, @private) || Repo.rollback(:not_found)
  end

  def user_sequence!(turn) do
    Repo.one!(
      from(m in Message,
        where:
          m.tenant_id == ^turn.tenant_id and
            m.chat_session_id == ^turn.chat_session_id and m.id == ^turn.user_message_id,
        select: m.sequence
      ),
      @private
    )
  end

  defp enqueue!(turn) do
    case TurnWorker.enqueue(turn.tenant_id, turn.id, turn.attempt_generation, turn.retry_count) do
      {:ok, %Oban.Job{conflict?: false}} -> :ok
      _ -> Repo.rollback(:enqueue_failed)
    end
  end

  defp later_turn?(turn) do
    sequence = user_sequence!(turn)

    Repo.exists?(
      from(t in Turn,
        join: m in Message,
        on: m.id == t.user_message_id,
        where:
          t.tenant_id == ^turn.tenant_id and t.chat_session_id == ^turn.chat_session_id and
            m.sequence > ^sequence
      ),
      @private
    )
  end

  defp valid_key(value) when is_binary(value) and byte_size(value) in 8..160 do
    if Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, value),
      do: :ok,
      else: {:error, :invalid_idempotency_key}
  end

  defp valid_key(_), do: {:error, :invalid_idempotency_key}
  defp expand({:ok, {turn, status}}), do: {:ok, turn, status}
  defp expand(error), do: error
end
