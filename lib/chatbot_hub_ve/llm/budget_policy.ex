defmodule ChatbotHubVe.LLM.BudgetPolicy do
  import Ecto.Query

  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.CostEstimator
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  def check(%Scope{} = scope, %Request{} = request, model_or_models, opts \\ []) do
    if Keyword.get(opts, :skip_budget, false) do
      :ok
    else
      with {:ok, estimate} <- CostEstimator.estimate_request(request, model_or_models, opts),
           :ok <- check_per_message(estimate),
           :ok <- check_daily_cap(scope, estimate) do
        :ok
      end
    end
  end

  def daily_spend_micros(%Scope{} = scope, date \\ Date.utc_today()) do
    start_at = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
    end_at = DateTime.add(start_at, 1, :day)

    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.inserted_at >= ^start_at and attempt.inserted_at < ^end_at)
    |> select([attempt], coalesce(sum(attempt.estimated_cost_micros), 0))
    |> Repo.one()
    |> Kernel.||(0)
  end

  defp check_per_message(%{estimated_cost_micros: estimated_cost_micros}) do
    case budget_config()[:max_cost_per_message_micros] do
      value when is_integer(value) and value > 0 and estimated_cost_micros > value ->
        {:error,
         Error.new(:budget_exceeded, "LLM request exceeds per-message budget", %{
           estimated_cost_micros: estimated_cost_micros,
           max_cost_per_message_micros: value
         })}

      _other ->
        :ok
    end
  end

  defp check_daily_cap(%Scope{} = scope, %{estimated_cost_micros: estimated_cost_micros}) do
    case budget_config()[:max_daily_cost_per_tenant_micros] do
      value when is_integer(value) and value > 0 ->
        current = daily_spend_micros(scope)

        if current + estimated_cost_micros > value do
          {:error,
           Error.new(:budget_exceeded, "LLM request exceeds tenant daily budget", %{
             estimated_cost_micros: estimated_cost_micros,
             current_daily_cost_micros: current,
             max_daily_cost_per_tenant_micros: value
           })}
        else
          :ok
        end

      _other ->
        :ok
    end
  end

  defp budget_config do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:budget, [])
  end
end
