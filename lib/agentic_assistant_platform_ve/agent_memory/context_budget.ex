defmodule AgenticAssistantPlatformVe.AgentMemory.ContextBudget do
  @moduledoc """
  Token budget selection for AgentMemory context layers.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.ContextLayer
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  defstruct phase: :planner,
            target_tokens: 5_120,
            hard_cap_tokens: 12_288,
            reserved_tokens: 0

  def new(phase, prompt_budget \\ PromptBudget.new(), opts \\ []) do
    prompt_budget = normalize_prompt_budget(prompt_budget)
    max_context_tokens = Keyword.get(opts, :max_context_tokens)

    target_tokens =
      max_context_tokens ||
        phase_target_tokens(phase, prompt_budget) - nonnegative_integer(opts[:reserved_tokens], 0)

    %__MODULE__{
      phase: normalize_phase(phase),
      target_tokens: max(target_tokens, 0),
      hard_cap_tokens: prompt_budget.hard_input_cap_tokens,
      reserved_tokens: nonnegative_integer(opts[:reserved_tokens], 0)
    }
  end

  def select(layers, %__MODULE__{} = budget) when is_list(layers) do
    layers =
      layers
      |> Enum.filter(&match?(%ContextLayer{}, &1))
      |> Enum.sort_by(fn layer -> {layer.priority, layer.position, layer.name} end)

    {selected, omitted, used_tokens} =
      Enum.reduce(layers, {[], [], 0}, fn layer, {selected, omitted, used_tokens} ->
        next_tokens = used_tokens + layer.token_estimate

        cond do
          layer.required? ->
            {[layer | selected], omitted, next_tokens}

          next_tokens <= budget.target_tokens ->
            {[layer | selected], omitted, next_tokens}

          true ->
            omitted_layer = %{
              "name" => layer.name,
              "token_estimate" => layer.token_estimate,
              "reason" => "token_budget_exceeded"
            }

            {selected, [omitted_layer | omitted], used_tokens}
        end
      end)

    selected =
      selected
      |> Enum.reverse()
      |> Enum.sort_by(fn layer -> {layer.position, layer.priority, layer.name} end)

    %{
      selected_layers: selected,
      omitted_layers: Enum.reverse(omitted),
      used_tokens: used_tokens,
      budget: manifest(budget)
    }
  end

  def manifest(%__MODULE__{} = budget) do
    %{
      "phase" => Atom.to_string(budget.phase),
      "target_tokens" => budget.target_tokens,
      "hard_cap_tokens" => budget.hard_cap_tokens,
      "reserved_tokens" => budget.reserved_tokens
    }
  end

  def normalize_phase(:planner_after_tools), do: :planner
  def normalize_phase(:final_answer_tool_result), do: :final_answer

  def normalize_phase(phase) when phase in [:planner, :tool_orchestrator, :final_answer],
    do: phase

  def normalize_phase(phase) when is_binary(phase) do
    phase
    |> String.trim()
    |> String.replace("-", "_")
    |> case do
      "tool_orchestrator" -> :tool_orchestrator
      "final_answer" -> :final_answer
      _other -> :planner
    end
  end

  def normalize_phase(_phase), do: :planner

  defp phase_target_tokens(:tool_orchestrator, %PromptBudget{target_input_tokens: target}),
    do: min(target, 2_400)

  defp phase_target_tokens(:planner, %PromptBudget{target_input_tokens: target}),
    do: min(target, 3_200)

  defp phase_target_tokens(:final_answer, %PromptBudget{target_input_tokens: target}), do: target
  defp phase_target_tokens(_phase, %PromptBudget{target_input_tokens: target}), do: target

  defp normalize_prompt_budget(%PromptBudget{} = budget), do: budget
  defp normalize_prompt_budget(opts) when is_list(opts), do: PromptBudget.new(opts)
  defp normalize_prompt_budget(_budget), do: PromptBudget.new()

  defp nonnegative_integer(value, _default) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value, default), do: default
end
