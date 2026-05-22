defmodule ChatbotHubVe.LLM.ReasoningPolicy do
  alias ChatbotHubVe.LLM.Error

  @efforts ~w(low medium high)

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
end
