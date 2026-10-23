defmodule AgenticAssistantPlatformVe.AgentRuntime.TraceCapture do
  @moduledoc "Whitelist native model/tool activity into encrypted first-party capture; no hosted tracing or reasoning envelopes."
  use BeamWeaver.Agent.Middleware
  alias AgenticAssistantPlatformVe.AgentRuntime.Traces
  alias BeamWeaver.Core.Message

  @impl true
  def before_agent(_, %{messages: messages}, %{context: %{lease: lease}}) do
    case Enum.find(Enum.reverse(messages), &match?(%Message{role: :user}, &1)) do
      %Message{} = message ->
        recorded(
          Traces.record(lease, "model", %{phase: "started"}, %{
            "user_message" => Message.text(message)
          })
        )

      _ ->
        nil
    end
  end

  def before_agent(_, _, _), do: nil

  @impl true
  def after_model(_, %{messages: messages}, %{context: %{lease: lease}}) do
    case List.last(messages) do
      %Message{role: :assistant} = message ->
        body = %{
          "assistant_message" => Message.text(message),
          "proposed_tools" =>
            Enum.map(message.tool_calls, &%{"name" => &1.name, "arguments" => &1.args})
        }

        recorded(Traces.record(lease, "model", %{phase: "finished"}, body))

      _ ->
        nil
    end
  end

  def after_model(_, _, _), do: nil

  @impl true
  def wrap_tool_call(
        _,
        %{runtime: %{context: %{lease: lease}}, tool_call: call} = request,
        handler
      ) do
    kind = if call.name in ["write_todos", "task"], do: "plan", else: "tool"

    with {:ok, _} <-
           Traces.record(lease, kind, %{phase: "started", name: call.name}, %{
             "arguments" => call.args
           }) do
      # Interrupts and failures intentionally need not produce a finish event.
      # Approval/effect tables remain the authoritative outcome.
      result = handler.(request)

      _ =
        Traces.record(lease, kind, %{phase: "finished", name: call.name}, result_content(result))

      result
    else
      _ -> {:error, :trace_unavailable}
    end
  end

  defp result_content(%Message{} = m), do: %{"result" => decode(Message.text(m))}
  defp result_content({:ok, %Message{} = m}), do: result_content(m)

  defp result_content({:ok, result}) when is_map(result) and not is_struct(result),
    do: %{"result" => result}

  defp result_content({:error, _}), do: %{"status" => "tool_unavailable"}
  defp result_content(_), do: %{"status" => "finished"}

  defp decode(value) do
    case Jason.decode(value) do
      {:ok, decoded} -> decoded
      _ -> value
    end
  end

  defp recorded({:ok, _}), do: nil
  defp recorded(_), do: {:error, :trace_unavailable}
end
