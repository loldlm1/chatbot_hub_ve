defmodule AgenticAssistantPlatformVe.Chat.NativeFacade do
  @moduledoc "Compatibility entrypoints over the one durable native storefront execution path."
  alias AgenticAssistantPlatformVe.AgentRuntime.{ChatEventAdapter, RunWorker, TurnExecution}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error
  alias AgenticAssistantPlatformVe.Chat.{Session, StreamEvent, Turn, TurnEvents, TurnStore}

  def respond(scope, session, content, attrs) do
    with {:ok, result} <- respond_stream(scope, session, content, attrs) do
      Enum.reduce(result.stream, {:error, %{reason: unavailable()}}, fn
        %StreamEvent{type: :completed, metadata: metadata, response: response}, _ ->
          {:ok,
           %{
             session: result.session,
             user_message: result.user_message,
             assistant_message: metadata["assistant_message"],
             response: response
           }}

        %StreamEvent{type: :failed, error: error}, _ ->
          {:error, %{reason: error}}

        _, previous ->
          previous
      end)
    end
  end

  def respond_stream(scope, session, content, attrs) do
    session_id = if is_struct(session, Session), do: session.public_id, else: session
    metadata = Map.new(attrs) |> Map.get(:metadata, %{})
    # Old model/workflow/retry attrs are never execution authority.
    with {:ok, %{turn: turn}} <-
           TurnStore.start(scope, session_id, content,
             client_turn_id: "compat_" <> Ecto.UUID.generate(),
             metadata: metadata
           ) do
      events =
        stream(turn)
        |> Stream.reject(&(&1.type in [:started, :cancelling]))
        |> Stream.flat_map(fn
          %StreamEvent{type: :completed, metadata: metadata} = event ->
            [StreamEvent.delta(metadata["assistant_message"].content_redacted), event]

          %StreamEvent{type: :cancelled} ->
            [StreamEvent.failed(unavailable())]

          event ->
            [event]
        end)

      {:ok,
       %{
         session: turn.session,
         user_message: turn.user_message,
         stream: Stream.concat([StreamEvent.started()], events)
       }}
    else
      {:error, reason}
      when reason in [
             :runtime_disabled,
             :queue_full,
             :conversation_busy,
             :scope_unavailable,
             :knowledge_scope_changed
           ] ->
        {:error, %{reason: unavailable()}}

      other ->
        other
    end
  end

  def run(scope, turn) do
    with {:ok, run} <- TurnExecution.enqueue(scope, turn) do
      # Oban may already own this root or be waiting for capacity. Both callers
      # observe the same durable generation; neither starts another invocation.
      _result = RunWorker.perform(%Oban.Job{args: %{"run_id" => run.id}})

      stream(%{turn | retry_count: run.turn_generation})
      |> Enum.reduce_while({:error, %{reason: unavailable()}}, fn
        %StreamEvent{type: type}, _ when type in [:completed, :cancelled] ->
          result =
            case TurnStore.get(scope, turn.id) do
              %Turn{retry_count: generation, status: status} = current
              when generation == run.turn_generation and status in ["completed", "cancelled"] ->
                {:ok, current}

              _ ->
                {:error, %{reason: unavailable()}}
            end

          {:halt, result}

        %StreamEvent{type: :failed, error: error}, _ ->
          {:halt, {:error, %{reason: error}}}

        _, previous ->
          {:cont, previous}
      end)
    end
  end

  def stream(turn), do: TurnEvents.stream(turn, &initial_events/1)

  defp initial_events(%Turn{status: "completed", assistant_message: message} = turn)
       when not is_nil(message),
       do: [ChatEventAdapter.completed_event(turn)]

  defp initial_events(turn), do: TurnEvents.initial_events(turn)
  defp unavailable, do: Error.new(:provider_unavailable, "Assistant unavailable")
end
