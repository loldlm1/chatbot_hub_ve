defmodule AgenticAssistantPlatformVe.Chat do
  @moduledoc "Tenant-only conversations executed exclusively by the native assistant."
  alias AgenticAssistantPlatformVe.{Accounts, Assistant}
  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.Assistant.{ExecutionGuard, LiveBudget}

  alias AgenticAssistantPlatformVe.Chat.{
    ConversationAccess,
    EventStore,
    MessageStore,
    SessionStore,
    Turn,
    TurnLifecycle,
    TurnStore
  }

  @registry AgenticAssistantPlatformVe.Chat.ActiveTurns

  def start_session(scope, attrs \\ %{}), do: SessionStore.start_session(scope, attrs)
  def create_conversation(scope, origin), do: ConversationAccess.create(scope, origin)

  def authorize_conversation(scope, id, origin, capability),
    do: ConversationAccess.authorize(scope, id, origin, capability)

  def append_event(scope, turn, event), do: EventStore.append(scope, turn, event)

  def events_after(scope, session_id, turn_id, cursor, opts \\ []),
    do: EventStore.events_after(scope, session_id, turn_id, cursor, opts)

  def get_session(scope, id), do: SessionStore.get(scope, id)
  def get_session_by_public_id(scope, id), do: SessionStore.get_by_public_id(scope, id)
  def resume_session(scope, id, attrs \\ %{}), do: SessionStore.resume(scope, id, attrs)
  def close_session(scope, id), do: SessionStore.close(scope, id)

  def append_user_message(scope, session, text, attrs \\ []),
    do: MessageStore.append_user(scope, session, text, attrs)

  def list_recent_messages(scope, session, opts \\ []),
    do: MessageStore.list_recent(scope, session, opts)

  def get_turn(scope, id), do: TurnStore.get(scope, id)

  def submit_turn(scope, session_id, origin, client_id, content),
    do: TurnStore.submit(scope, session_id, origin, client_id, content)

  @doc "Privileged domain intake for an already authenticated owner; no separate inference path."
  def submit_owner_turn(%User{id: id}, scope, session_id, origin, client_id, content)
      when is_integer(id) do
    case Accounts.get_user(id) do
      %User{role: "owner", status: "active"} ->
        submit_turn(scope, session_id, origin, client_id, content)

      _ ->
        {:error, :forbidden}
    end
  end

  def submit_owner_turn(_, _, _, _, _, _), do: {:error, :forbidden}

  def retry_turn(scope, session_id, origin, turn_id, retry_key),
    do: TurnStore.retry(scope, session_id, origin, turn_id, retry_key)

  def cancel_turn(scope, session_id, origin, turn_id) do
    case TurnLifecycle.cancel(scope, session_id, origin, turn_id) do
      {:ok, %Turn{status: "cancelled"} = turn} = result ->
        cancel_active(turn)
        result

      result ->
        result
    end
  end

  def cancel_active(%Turn{} = turn) do
    key = active_key(turn)
    for {_pid, guard} <- Registry.lookup(@registry, key), do: ExecutionGuard.cancel(guard)
    :ok
  end

  def run_turn(scope, turn_or_id, opts \\ []) do
    id = if is_struct(turn_or_id, Turn), do: turn_or_id.id, else: turn_or_id

    with :ok <- claim_authority(scope, opts[:live_acceptance]) do
      case TurnLifecycle.claim(scope, id, opts[:expected_generation], opts[:expected_retry_count]) do
        {:ok, turn, snapshot} -> execute(scope, turn, snapshot, opts)
        {:error, :terminal_turn} -> {:ok, TurnStore.get(scope, id)}
        error -> error
      end
    end
  end

  defp claim_authority(scope, handle) do
    case LiveBudget.authorize(scope, handle) do
      :ok -> :ok
      _ -> {:error, :live_acceptance_required}
    end
  end

  defp execute(scope, turn, snapshot, opts) do
    callback = opts[:on_event]
    ready = opts[:on_guard]

    engine_opts =
      opts
      |> Keyword.put(:execution_check, fn -> TurnLifecycle.check(scope, turn) end)
      |> Keyword.put(:max_output_bytes, 8_000)
      |> Keyword.put(:on_guard, fn guard ->
        {:ok, _} = Registry.register(@registry, active_key(turn), guard)
        if TurnLifecycle.check(scope, turn) != :ok, do: ExecutionGuard.cancel(guard)
        if ready, do: ready.(guard)
      end)
      |> Keyword.put(:on_event, fn event ->
        with :ok <- TurnLifecycle.check(scope, turn),
             :ok <- EventStore.append(scope, turn, event) do
          if callback, do: callback.(event), else: :ok
        end
      end)

    try do
      case Assistant.run(scope, snapshot, engine_opts) do
        {:ok, result} ->
          case TurnLifecycle.complete(scope, turn, result) do
            {:ok, _} = accepted ->
              accepted

            {:error, reason} = error ->
              TurnLifecycle.fail(scope, turn, reason)
              error
          end

        {:error, reason} = error ->
          TurnLifecycle.fail(scope, turn, reason)
          error
      end
    after
      Registry.unregister(@registry, active_key(turn))
    end
  end

  defp active_key(turn), do: {turn.tenant_id, turn.id, turn.attempt_generation}
end
