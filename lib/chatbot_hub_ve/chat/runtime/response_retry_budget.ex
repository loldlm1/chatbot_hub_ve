defmodule ChatbotHubVe.Chat.Runtime.ResponseRetryBudget do
  @moduledoc """
  Bounded retry budget for known LLM response-shape failures.

  This budget is separate from provider/internal fallback. It controls Hub-owned
  retries after a provider returned an invalid structured response shape.
  """

  @default_budget 1
  @max_budget 2

  def default_budget, do: @default_budget
  def max_budget, do: @max_budget

  def initial(opts) when is_list(opts) do
    opts
    |> Keyword.get(:llm_response_retry_budget, @default_budget)
    |> normalize()
  end

  def initial(_opts), do: @default_budget

  def remaining(opts) when is_list(opts) do
    case Keyword.fetch(opts, :llm_response_retry_budget_remaining) do
      {:ok, value} -> normalize(value)
      :error -> initial(opts)
    end
  end

  def remaining(_opts), do: @default_budget

  def allowed?(opts), do: remaining(opts) > 0

  def consume(opts) when is_list(opts) do
    Keyword.put(opts, :llm_response_retry_budget_remaining, max(remaining(opts) - 1, 0))
  end

  def metadata(opts) when is_list(opts) do
    %{
      "llm_response_retry_budget" => initial(opts),
      "llm_response_retry_remaining" => remaining(opts)
    }
  end

  def metadata(_opts), do: %{}

  def normalize(value) when is_integer(value), do: value |> max(0) |> min(@max_budget)

  def normalize(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} -> normalize(integer)
      _other -> @default_budget
    end
  end

  def normalize(_value), do: @default_budget
end
