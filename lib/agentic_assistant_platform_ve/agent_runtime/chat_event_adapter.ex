defmodule AgenticAssistantPlatformVe.AgentRuntime.ChatEventAdapter do
  @moduledoc "Whitelist native activity into the existing public widget contract."
  alias AgenticAssistantPlatformVe.Chat.{StreamEvent, TurnEvents}
  alias AgenticAssistantPlatformVe.AgentRuntime.TurnExecution
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Response, Usage}
  alias BeamWeaver.Stream.Events

  def started(turn) do
    TurnEvents.broadcast(turn, TurnEvents.started_event())
    TurnEvents.broadcast(turn, TurnEvents.progress_event("understanding"))
  end

  def consume(lease, %{event: %Events.ToolStart{tool_name: "catalog_search"}}),
    do: progress(lease, "checking_catalog")

  def consume(lease, %{event: %Events.ToolFinish{}}), do: progress(lease, "answering")
  def consume(_lease, %{event: %Events.Error{}}), do: {:error, :execution_unavailable}
  def consume(_lease, _event), do: :ok

  def completed(turn) do
    TurnEvents.broadcast(turn, completed_event(turn))
  end

  def completed_event(turn) do
    message = turn.assistant_message

    response = %Response{
      content: message.content_redacted,
      provider: message.metadata["provider"] || "unknown",
      model: message.metadata["model"] || "unknown",
      usage: %Usage{}
    }

    StreamEvent.completed(response, %{
      "assistant_message" => message,
      "grounding" => message.metadata["grounding"] || %{},
      "turn" => turn
    })
  end

  defp progress(lease, phase) do
    with {:ok, turn} <- TurnExecution.progress(lease, phase) do
      if phase == "checking_catalog", do: TurnEvents.broadcast(turn, TurnEvents.tool_event())
      TurnEvents.broadcast(turn, TurnEvents.progress_event(phase))
      :ok
    end
  end
end
