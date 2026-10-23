defmodule AgenticAssistantPlatformVe.Chat do
  @moduledoc "Scoped chat sessions, messages and durable native assistant turns."
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

  alias AgenticAssistantPlatformVe.Chat.{
    MessageStore,
    NativeFacade,
    Session,
    SessionStore,
    StreamEvent,
    Turn,
    TurnEvents,
    TurnStore
  }

  alias AgenticAssistantPlatformVe.Tenants.Scope

  def start_session(scope, attrs \\ %{})

  def start_session(%Scope{} = scope, attrs) do
    SessionStore.start_session(scope, attrs)
  end

  def start_session(%RuntimeScope{} = scope, attrs) do
    SessionStore.start_session(scope, attrs)
  end

  def get_session(%Scope{} = scope, id) do
    SessionStore.get(scope, id)
  end

  def get_session(%RuntimeScope{} = scope, id) do
    SessionStore.get(scope, id)
  end

  def get_session_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    SessionStore.get_by_public_id(scope, public_id)
  end

  def get_session_by_public_id(%Scope{}, _public_id), do: nil

  def get_session_by_public_id(%RuntimeScope{} = scope, public_id) when is_binary(public_id) do
    SessionStore.get_by_public_id(scope, public_id)
  end

  def get_session_by_public_id(%RuntimeScope{}, _public_id), do: nil

  def resume_session(scope, public_id, attrs \\ %{})

  def resume_session(%Scope{} = scope, public_id, attrs) when is_binary(public_id) do
    SessionStore.resume(scope, public_id, attrs)
  end

  def resume_session(%RuntimeScope{} = scope, public_id, attrs) when is_binary(public_id) do
    SessionStore.resume(scope, public_id, attrs)
  end

  def resume_widget_session(%Scope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    SessionStore.resume_widget(scope, public_id, origin)
  end

  def resume_widget_session(%Scope{}, _public_id, _origin), do: {:error, :not_found}

  def resume_widget_session(%RuntimeScope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    SessionStore.resume_widget(scope, public_id, origin)
  end

  def resume_widget_session(%RuntimeScope{}, _public_id, _origin), do: {:error, :not_found}

  def close_session(%Scope{} = scope, public_id) do
    SessionStore.close(scope, public_id)
  end

  def close_session(%RuntimeScope{} = scope, public_id) do
    SessionStore.close(scope, public_id)
  end

  def append_user_message(scope, session_or_public_id, content, attrs \\ [])

  def append_user_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_user(scope, session, content, attrs)
  end

  def append_user_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_user(scope, session_public_id, content, attrs)
  end

  def append_user_message(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_user(scope, session, content, attrs)
  end

  def append_user_message(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_user(scope, session_public_id, content, attrs)
  end

  def append_assistant_message(scope, session_or_public_id, content, attrs \\ [])

  def append_assistant_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_assistant(scope, session, content, attrs)
  end

  def append_assistant_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_assistant(scope, session_public_id, content, attrs)
  end

  def append_assistant_message(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_assistant(scope, session, content, attrs)
  end

  def append_assistant_message(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_assistant(scope, session_public_id, content, attrs)
  end

  def respond_to_user_message(%Scope{} = scope, session, content, attrs \\ []),
    do: NativeFacade.respond(scope, session, content, attrs)

  def respond_to_user_message_stream(%Scope{} = scope, session, content, attrs \\ []),
    do: NativeFacade.respond_stream(scope, session, content, attrs)

  def start_widget_turn(scope, session_public_id, content, attrs \\ [])

  def start_widget_turn(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    TurnStore.start(scope, session_public_id, content, attrs)
  end

  def start_widget_turn(%Scope{}, _session_public_id, _content, _attrs), do: {:error, :not_found}

  def start_runtime_turn(scope, session_public_id, content, attrs \\ [])

  def start_runtime_turn(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    TurnStore.start(scope, session_public_id, content, attrs)
  end

  def start_runtime_turn(%RuntimeScope{}, _session_public_id, _content, _attrs),
    do: {:error, :not_found}

  def retry_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    TurnStore.retry(scope, session_public_id, turn_public_id)
  end

  def retry_widget_turn(%Scope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def retry_runtime_turn(%RuntimeScope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    TurnStore.retry(scope, session_public_id, turn_public_id)
  end

  def retry_runtime_turn(%RuntimeScope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def cancel_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    case TurnStore.request_cancellation(scope, session_public_id, turn_public_id) do
      {:ok, %Turn{} = turn, :requested} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelling_event(turn))

        if turn.status == "cancelled",
          do: safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))

        {:ok, turn}

      {:ok, %Turn{} = turn, :cancelled} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :noop} ->
        {:ok, turn}

      {:error, _reason} = error ->
        error
    end
  end

  def cancel_widget_turn(%Scope{}, _session_public_id, _turn_public_id), do: {:error, :not_found}

  def cancel_runtime_turn(%RuntimeScope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    case TurnStore.request_cancellation(scope, session_public_id, turn_public_id) do
      {:ok, %Turn{} = turn, :requested} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelling_event(turn))

        if turn.status == "cancelled",
          do: safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))

        {:ok, turn}

      {:ok, %Turn{} = turn, :cancelled} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :noop} ->
        {:ok, turn}

      {:error, _reason} = error ->
        error
    end
  end

  def cancel_runtime_turn(%RuntimeScope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def get_turn(%Scope{} = scope, id) when is_integer(id) do
    TurnStore.get(scope, id)
  end

  def get_turn(%Scope{}, _id), do: nil

  def get_turn(%RuntimeScope{} = scope, id) when is_integer(id) do
    TurnStore.get(scope, id)
  end

  def get_turn(%RuntimeScope{}, _id), do: nil

  def get_turn_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    TurnStore.get_by_public_id(scope, session, public_id)
  end

  def get_turn_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def get_turn_by_public_id(%RuntimeScope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    TurnStore.get_by_public_id(scope, session, public_id)
  end

  def get_turn_by_public_id(%RuntimeScope{}, %Session{}, _public_id), do: nil

  def list_recent_turns(scope, session, opts \\ [])

  def list_recent_turns(%Scope{} = scope, %Session{} = session, opts) do
    TurnStore.list_recent(scope, session, opts)
  end

  def list_recent_turns(%RuntimeScope{} = scope, %Session{} = session, opts) do
    TurnStore.list_recent(scope, session, opts)
  end

  def stream_widget_turn(%Turn{} = turn), do: NativeFacade.stream(turn)

  def run_widget_turn(%Scope{} = scope, %Turn{} = turn, _attrs \\ []),
    do: NativeFacade.run(scope, turn)

  def run_runtime_turn(%RuntimeScope{} = scope, %Turn{} = turn, _attrs \\ []),
    do: NativeFacade.run(scope, turn)

  def list_recent_messages(scope, session, opts \\ [])

  def list_recent_messages(%Scope{} = scope, %Session{} = session, opts) do
    MessageStore.list_recent(scope, session, opts)
  end

  def list_recent_messages(%RuntimeScope{} = scope, %Session{} = session, opts) do
    MessageStore.list_recent(scope, session, opts)
  end

  defp safe_turn_event_broadcast(%Turn{} = turn, %StreamEvent{} = event) do
    TurnEvents.broadcast(turn, event)
    :ok
  end
end
