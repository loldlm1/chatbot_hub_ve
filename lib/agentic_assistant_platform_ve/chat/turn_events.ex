defmodule AgenticAssistantPlatformVe.Chat.TurnEvents do
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error
  alias AgenticAssistantPlatformVe.Chat.StreamEvent
  alias AgenticAssistantPlatformVe.Repo

  @pubsub AgenticAssistantPlatformVe.PubSub
  @stream_timeout 120_000
  @terminal_poll_ms 500

  def subscribe(%Turn{} = turn), do: Phoenix.PubSub.subscribe(@pubsub, topic(turn))

  def broadcast(%Turn{} = turn, %StreamEvent{} = event) do
    Phoenix.PubSub.broadcast(
      @pubsub,
      topic(turn),
      {:chat_turn_event, turn.public_id, turn.retry_count, event}
    )
  end

  def stream(%Turn{} = turn, initial_events_fun \\ nil) do
    public_id = turn.public_id
    generation = turn.retry_count

    Stream.resource(
      fn ->
        :ok = subscribe(turn)
        current = current_turn(turn)
        {events, terminal?} = initial_state(current, initial_events_fun)
        {events, terminal?, System.monotonic_time(:millisecond) + @stream_timeout}
      end,
      fn
        {[], true, _deadline} ->
          {:halt, nil}

        {[event | rest], terminal?, deadline} ->
          {[event], {rest, terminal? or terminal_event?(event), deadline}}

        {[], false, deadline} ->
          remaining = max(deadline - System.monotonic_time(:millisecond), 0)

          receive do
            {:chat_turn_event, ^public_id, ^generation, %StreamEvent{} = event} ->
              if current_turn(turn),
                do: {[event], {[], terminal_event?(event), deadline}},
                else: {[unavailable_event()], {[], true, deadline}}
          after
            min(@terminal_poll_ms, remaining) ->
              case current_turn(turn) do
                %Turn{} = current ->
                  cond do
                    terminal?(current) ->
                      {terminal_events(current), {[], true, deadline}}

                    remaining == 0 ->
                      {[StreamEvent.failed(Error.timeout("Chat turn stream timed out"))],
                       {[], true, deadline}}

                    true ->
                      {[], {[], false, deadline}}
                  end

                nil ->
                  {[unavailable_event()], {[], true, deadline}}
              end
          end
      end,
      fn _state -> Phoenix.PubSub.unsubscribe(@pubsub, topic(turn)) end
    )
  end

  def initial_events(%Turn{status: "completed"} = turn), do: terminal_events(turn)

  def initial_events(%Turn{status: "cancelled"} = turn), do: [cancelled_event(turn)]

  def initial_events(%Turn{status: "failed"} = turn),
    do: [failed_event(turn)]

  def initial_events(%Turn{status: status, public_status: "tool_running", metadata: metadata})
      when status in ["queued", "running"],
      do: [tool_event(metadata || %{})] ++ initial_progress_events(metadata, "checking_catalog")

  def initial_events(%Turn{status: status, public_status: "thinking", metadata: metadata})
      when status in ["queued", "running"],
      do: [started_event()] ++ initial_progress_events(metadata, "understanding")

  def initial_events(_turn), do: []

  def started_event, do: StreamEvent.started(%{"stage" => "thinking"})

  def cancelling_event(%Turn{} = turn) do
    StreamEvent.cancelling(%{
      "turn_id" => turn.public_id,
      "status" => "cancelling"
    })
  end

  def cancelled_event(%Turn{} = turn) do
    StreamEvent.cancelled(%{
      "turn_id" => turn.public_id,
      "status" => "cancelled"
    })
  end

  def progress_event(phase_id, metadata \\ %{}) do
    phase_id = ToolActivity.progress_phase(metadata, phase_id)
    StreamEvent.workflow_progress(ToolActivity.progress_metadata(phase_id))
  end

  def tool_event(metadata \\ %{}) do
    metadata =
      metadata
      |> tool_activity_metadata()
      |> Map.put("tool_calls", [%{"function" => %{"name" => "tool"}}])

    StreamEvent.tool_call_delta(metadata)
  end

  def failed_event(%Turn{} = turn) do
    type = turn.error_type || "provider_unavailable"
    StreamEvent.failed(Error.new(type, turn.error_message || "Assistant unavailable"))
  end

  defp build_initial_events(%Turn{} = turn, fun) when is_function(fun, 1), do: fun.(turn)
  defp build_initial_events(%Turn{} = turn, _fun), do: initial_events(turn)

  defp current_turn(%Turn{} = turn) do
    query =
      AgenticAssistantPlatformVe.AgentRuntime.Scope.owned_query(
        Turn,
        AgenticAssistantPlatformVe.AgentRuntime.Scope.of(turn)
      )

    case Repo.get_by(query,
           id: turn.id,
           public_id: turn.public_id,
           chat_session_id: turn.chat_session_id,
           retry_count: turn.retry_count
         ) do
      %Turn{} = current ->
        current = AgenticAssistantPlatformVe.Chat.TurnLifecycle.preload(current)

        if current.assistant_id == turn.assistant_id and
             AgenticAssistantPlatformVe.Chat.Session.active?(current.session) and
             match?(%AgenticAssistantPlatformVe.Chat.Message{}, current.user_message) and
             (current.status != "completed" or
                match?(%AgenticAssistantPlatformVe.Chat.Message{}, current.assistant_message)),
           do: current

      nil ->
        nil
    end
  end

  defp initial_state(nil, _fun), do: {[unavailable_event()], true}
  defp initial_state(turn, fun), do: {build_initial_events(turn, fun), terminal?(turn)}

  defp terminal_events(%Turn{status: "completed", assistant_message: message} = turn)
       when not is_nil(message),
       do: [AgenticAssistantPlatformVe.AgentRuntime.ChatEventAdapter.completed_event(turn)]

  defp terminal_events(%Turn{status: "completed"}), do: [unavailable_event()]
  defp terminal_events(turn), do: initial_events(turn)

  defp unavailable_event,
    do: StreamEvent.failed(Error.new(:provider_unavailable, "Assistant unavailable"))

  defp topic(%Turn{} = turn), do: "chat_turn:#{turn.public_id}"
  defp terminal?(%Turn{status: status}), do: status in ["completed", "failed", "cancelled"]
  defp terminal_event?(%StreamEvent{type: type}), do: type in [:completed, :cancelled, :failed]

  defp initial_progress_events(metadata, fallback_phase) do
    case ToolActivity.public_progress(metadata || %{}) do
      %{} = progress ->
        [StreamEvent.workflow_progress(%{ToolActivity.workflow_progress_key() => progress})]

      _other ->
        [progress_event(fallback_phase)]
    end
  end

  defp tool_activity_metadata(%{} = metadata) do
    ToolActivity.metadata(metadata["tool_activity_text"] || metadata[:tool_activity_text])
  end

  defp tool_activity_metadata(_metadata), do: ToolActivity.metadata(nil)
end
