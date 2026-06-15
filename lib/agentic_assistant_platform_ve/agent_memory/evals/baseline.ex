defmodule AgenticAssistantPlatformVe.AgentMemory.Evals.Baseline do
  @moduledoc false

  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @prior_limits %{
    "planner" => 3,
    "tool_orchestrator" => 0,
    "final_answer" => 6
  }

  def build_prompt_manifest(eval_case, phase \\ "planner")
      when is_map(eval_case) and is_binary(phase) do
    messages = Map.fetch!(eval_case, "messages")
    selected_messages = select_messages(messages, phase)

    layers =
      []
      |> maybe_add_expected_layer(eval_case)
      |> Kernel.++([transcript_layer(selected_messages)])
      |> Enum.reject(&is_nil/1)

    %{
      "case_id" => eval_case["id"],
      "phase" => phase,
      "layers" => layers,
      "source_tokens" => source_tokens(layers),
      "input_token_estimate" => token_estimate(selected_messages),
      "memory_snapshot" => memory_snapshot(eval_case),
      "summary_snapshot" => summary_snapshot(eval_case),
      "transcript_range" => transcript_range(selected_messages),
      "recall" => %{
        "enabled" => false,
        "status" => "not_evaluated",
        "strategy" => "phase_48_baseline_fixture"
      },
      "metadata" => %{
        "fixture_category" => eval_case["category"],
        "known_failure_labels" =>
          get_in(eval_case, ["expectations", "known_failure_labels"]) || []
      }
    }
  end

  def select_messages(messages, phase) when is_list(messages) and is_binary(phase) do
    limit = Map.get(@prior_limits, phase, @prior_limits["planner"])
    latest = latest_user_message(messages)

    prior_messages =
      messages
      |> Enum.filter(&transcript_message?/1)
      |> reject_same_sequence(latest)
      |> Enum.take(-limit)

    prior_messages ++ List.wrap(latest)
  end

  defp maybe_add_expected_layer(layers, eval_case) do
    case get_in(eval_case, ["expectations", "baseline_memory_snapshot"]) do
      snapshot when is_map(snapshot) and map_size(snapshot) > 0 ->
        [
          %{
            "name" => "baseline_memory_snapshot",
            "messages" => [%{"role" => "system", "content" => Jason.encode!(snapshot)}],
            "token_estimate" => PromptBudget.estimate_tokens(Jason.encode!(snapshot)) + 4
          }
          | layers
        ]

      _other ->
        layers
    end
  end

  defp transcript_layer(messages) do
    %{
      "name" => "recent_transcript",
      "messages" =>
        Enum.map(messages, fn message ->
          %{
            "role" => message["role"],
            "content" => message["content_redacted"],
            "metadata" => %{"sequence" => message["sequence"]}
          }
        end),
      "token_estimate" => token_estimate(messages)
    }
  end

  defp source_tokens(layers) do
    Map.new(layers, fn layer -> {layer["name"], layer["token_estimate"]} end)
  end

  defp memory_snapshot(eval_case) do
    eval_case
    |> get_in(["expectations", "baseline_memory_snapshot"])
    |> case do
      snapshot when is_map(snapshot) -> snapshot
      _other -> %{}
    end
  end

  defp summary_snapshot(eval_case) do
    eval_case
    |> get_in(["expectations", "baseline_summary_snapshot"])
    |> case do
      snapshot when is_map(snapshot) -> snapshot
      _other -> %{}
    end
  end

  defp transcript_range(messages) do
    sequences =
      messages
      |> Enum.map(& &1["sequence"])
      |> Enum.filter(&is_integer/1)

    case sequences do
      [] -> %{}
      values -> %{"start_sequence" => Enum.min(values), "end_sequence" => Enum.max(values)}
    end
  end

  defp token_estimate(messages) do
    messages
    |> Enum.map(&%{content: &1["content_redacted"] || &1["content"] || ""})
    |> PromptBudget.messages_tokens()
  end

  defp latest_user_message(messages) do
    messages
    |> Enum.filter(&(&1["role"] == "user"))
    |> List.last()
  end

  defp transcript_message?(%{"role" => role, "content_redacted" => content})
       when role in ["user", "assistant"] and is_binary(content),
       do: String.trim(content) != ""

  defp transcript_message?(_message), do: false

  defp reject_same_sequence(messages, nil), do: messages

  defp reject_same_sequence(messages, latest) do
    Enum.reject(messages, &(&1["sequence"] == latest["sequence"]))
  end
end
