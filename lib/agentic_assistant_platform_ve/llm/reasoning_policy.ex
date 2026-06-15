defmodule AgenticAssistantPlatformVe.LLM.ReasoningPolicy do
  alias AgenticAssistantPlatformVe.LLM.Error

  @efforts ~w(low medium high)
  @effort_rank %{"low" => 0, "medium" => 1, "high" => 2}

  def efforts, do: @efforts

  def for(scenario, opts \\ [])

  def for(:simple_chat, opts), do: build(Keyword.get(opts, :effort, "low"))
  def for(:planner, opts), do: build(Keyword.get(opts, :effort, "medium"))
  def for(:grounded_answer, opts), do: build(Keyword.get(opts, :effort, "low"))
  def for(:product_comparison, opts), do: build(Keyword.get(opts, :effort, "medium"))
  def for(:ambiguous_grounded_answer, opts), do: build(Keyword.get(opts, :effort, "medium"))
  def for(:session_compaction, opts), do: build(Keyword.get(opts, :effort, "medium"))
  def for(:compaction_repair, opts), do: build(Keyword.get(opts, :effort, "high"))
  def for(:high_risk_session, opts), do: build(Keyword.get(opts, :effort, "high"))
  def for(_scenario, opts), do: build(Keyword.get(opts, :effort, "low"))

  def validate(%{"effort" => effort} = policy), do: validate_effort(policy, effort)
  def validate(%{effort: effort} = policy), do: validate_effort(policy, effort)
  def validate(nil), do: {:ok, nil}

  def validate(_policy) do
    {:error, Error.configuration_error("Invalid reasoning policy")}
  end

  def apply_effort_override(reasoning, phase, overrides)
      when is_map(reasoning) and is_map(overrides) do
    case override_effort(phase, overrides) do
      effort when is_binary(effort) and effort != "" ->
        reasoning
        |> normalize_policy()
        |> Map.put(:effort, normalize_effort(effort))

      _other ->
        reasoning
    end
  end

  def apply_effort_override(reasoning, _phase, _overrides), do: reasoning

  def clamp_effort(effort, min_effort, max_effort) do
    effort = normalize_effort(effort)
    min_effort = normalize_effort(min_effort)
    max_effort = normalize_effort(max_effort)

    effort
    |> max_effort(min_effort)
    |> min_effort(max_effort)
  end

  def compare_efforts(left, right) do
    left_rank = Map.get(@effort_rank, left)
    right_rank = Map.get(@effort_rank, right)

    cond do
      is_nil(left_rank) or is_nil(right_rank) -> :error
      left_rank < right_rank -> :lt
      left_rank > right_rank -> :gt
      true -> :eq
    end
  end

  defp build(effort) do
    %{
      effort: normalize_effort(effort),
      exclude: true
    }
  end

  defp validate_effort(policy, effort) when effort in @efforts do
    {:ok, normalize_policy(policy)}
  end

  defp validate_effort(_policy, _effort) do
    {:error, Error.configuration_error("Invalid reasoning effort")}
  end

  defp normalize_policy(policy) do
    %{
      effort: policy[:effort] || policy["effort"],
      exclude: Map.get(policy, :exclude, Map.get(policy, "exclude", true))
    }
  end

  defp normalize_effort(effort) when effort in @efforts, do: effort
  defp normalize_effort(_effort), do: "low"

  defp max_effort(effort, min_effort) do
    if compare_efforts(effort, min_effort) == :lt, do: min_effort, else: effort
  end

  defp min_effort(effort, max_effort) do
    if compare_efforts(effort, max_effort) == :gt, do: max_effort, else: effort
  end

  defp override_effort(phase, overrides) do
    phase
    |> phase_keys()
    |> Enum.find_value(&Map.get(overrides, &1))
  end

  defp phase_keys(phase) when is_atom(phase), do: [phase, Atom.to_string(phase)]

  defp phase_keys(phase) when is_binary(phase) do
    case phase do
      "planner" -> ["planner", :planner]
      "answer" -> ["answer", :answer, "final_answer", :final_answer]
      "final_answer" -> ["final_answer", :final_answer, "answer", :answer]
      "compaction" -> ["compaction", :compaction]
      value -> [value]
    end
  end

  defp phase_keys(_phase), do: []
end
