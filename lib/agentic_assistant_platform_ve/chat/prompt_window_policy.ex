defmodule AgenticAssistantPlatformVe.Chat.PromptWindowPolicy do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Chat.Message

  @policy_name "phase_43_fixed_count_v1"
  @prior_limits %{
    planner: 3,
    tool_orchestrator: 0,
    final_answer: 6
  }

  def policy_name, do: @policy_name

  def prior_limit(phase) do
    phase
    |> normalize_phase()
    |> then(&Map.get(@prior_limits, &1, 3))
  end

  def select(phase, messages, latest_message \\ nil) when is_list(messages) do
    limit = prior_limit(phase)
    latest = latest_message || latest_user_message(messages)

    prior_messages =
      messages
      |> Enum.filter(&transcript_message?/1)
      |> reject_same_message(latest)
      |> Enum.take(-limit)

    prior_messages ++ List.wrap(latest)
  end

  def manifest_metadata(phase, selected_messages, opts \\ []) when is_list(selected_messages) do
    %{
      "transcript_window" =>
        %{
          "policy" => @policy_name,
          "phase" => phase |> normalize_phase() |> Atom.to_string(),
          "phase_variant" => Keyword.get(opts, :phase_variant),
          "prior_message_limit" => prior_limit(phase),
          "selected_message_count" => length(selected_messages),
          "selected_sequence_range" => sequence_range(selected_messages)
        }
        |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
        |> Map.new()
    }
  end

  defp normalize_phase(:planner_after_tools), do: :planner
  defp normalize_phase(:final_answer_tool_result), do: :final_answer

  defp normalize_phase(phase) when phase in [:planner, :tool_orchestrator, :final_answer],
    do: phase

  defp normalize_phase(phase) when is_atom(phase), do: :planner

  defp normalize_phase(phase) when is_binary(phase) do
    phase
    |> String.trim()
    |> String.replace("-", "_")
    |> case do
      "planner_after_tools" -> :planner
      "final_answer_tool_result" -> :final_answer
      "planner" -> :planner
      "tool_orchestrator" -> :tool_orchestrator
      "final_answer" -> :final_answer
      _other -> :planner
    end
  end

  defp normalize_phase(_phase), do: :planner

  defp latest_user_message(messages) do
    messages
    |> Enum.filter(fn
      %Message{role: "user"} -> true
      %{role: "user"} -> true
      _message -> false
    end)
    |> List.last()
  end

  defp transcript_message?(%Message{role: role, content_redacted: content})
       when role in ["user", "assistant"] and is_binary(content),
       do: String.trim(content) != ""

  defp transcript_message?(%{role: role, content_redacted: content})
       when role in ["user", "assistant"] and is_binary(content),
       do: String.trim(content) != ""

  defp transcript_message?(_message), do: false

  defp reject_same_message(messages, nil), do: messages

  defp reject_same_message(messages, latest) do
    Enum.reject(messages, &same_message?(&1, latest))
  end

  defp same_message?(%{id: id}, %{id: id}) when not is_nil(id), do: true

  defp same_message?(%{sequence: sequence}, %{sequence: sequence}) when not is_nil(sequence),
    do: true

  defp same_message?(_left, _right), do: false

  defp sequence_range(messages) do
    sequences =
      messages
      |> Enum.map(fn
        %{sequence: sequence} when is_integer(sequence) -> sequence
        _message -> nil
      end)
      |> Enum.reject(&is_nil/1)

    case sequences do
      [] -> %{}
      values -> %{"start_sequence" => Enum.min(values), "end_sequence" => Enum.max(values)}
    end
  end
end
