defmodule ChatbotHubVe.Chat.TurnEvents do
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.Repo

  @pubsub ChatbotHubVe.PubSub
  @stream_timeout 120_000

  def subscribe(%Turn{} = turn), do: Phoenix.PubSub.subscribe(@pubsub, topic(turn))

  def broadcast(%Turn{} = turn, %StreamEvent{} = event) do
    Phoenix.PubSub.broadcast(@pubsub, topic(turn), {:chat_turn_event, turn.public_id, event})
  end

  def stream(%Turn{} = turn, initial_events_fun \\ nil) do
    Stream.resource(
      fn ->
        :ok = subscribe(turn)
        turn = current_turn(turn)
        initial_events = build_initial_events(turn, initial_events_fun)
        {initial_events, terminal?(turn)}
      end,
      fn
        {[], true} ->
          {:halt, nil}

        {[event | rest], terminal?} ->
          {[event], {rest, terminal? or terminal_event?(event)}}

        {[], false} ->
          receive do
            {:chat_turn_event, _public_id, %StreamEvent{} = event} ->
              {[event], {[], terminal_event?(event)}}
          after
            @stream_timeout ->
              event = StreamEvent.failed(Error.timeout("Chat turn stream timed out"))
              {[event], {[], true}}
          end
      end,
      fn _state -> :ok end
    )
  end

  def initial_events(%Turn{status: "completed"}), do: []

  def initial_events(%Turn{status: status} = turn) when status in ["failed", "cancelled"],
    do: [failed_event(turn)]

  def initial_events(%Turn{public_status: "tool_running"}), do: [tool_event()]
  def initial_events(%Turn{public_status: "thinking"}), do: [started_event()]
  def initial_events(_turn), do: []

  def started_event, do: StreamEvent.started(%{"stage" => "thinking"})

  def tool_event(metadata \\ %{}) do
    metadata =
      metadata
      |> safe_metadata()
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
    turn
    |> Repo.reload!()
    |> Repo.preload([:session, :user_message, :assistant_message])
  end

  defp topic(%Turn{} = turn), do: "chat_turn:#{turn.public_id}"
  defp terminal?(%Turn{status: status}), do: status in ["completed", "failed", "cancelled"]
  defp terminal_event?(%StreamEvent{type: type}), do: type in [:completed, :failed]

  defp safe_metadata(%{} = metadata) do
    metadata
    |> Map.take(["tool_activity_text"])
    |> Map.new(fn {key, value} -> {key, safe_string(value, 140)} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_string(value, max) when is_binary(value),
    do: value |> String.trim() |> String.slice(0, max)

  defp safe_string(_value, _max), do: nil
end
