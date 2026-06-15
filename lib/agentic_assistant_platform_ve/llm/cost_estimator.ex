defmodule AgenticAssistantPlatformVe.LLM.CostEstimator do
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ModelCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.Usage.Pricing

  def estimate_request(%Request{} = request, model_or_models, opts \\ []) do
    models = normalize_models(model_or_models)
    max_completion_tokens = max_completion_tokens(request, opts)
    input_tokens = PromptBudget.messages_tokens(request.messages)
    provider = opts[:provider] || :openrouter

    with {:ok, estimates} <-
           estimates_for_models(provider, models, input_tokens, max_completion_tokens) do
      worst = Enum.max_by(estimates, & &1.estimated_cost_micros)

      {:ok,
       %{
         input_tokens: input_tokens,
         max_completion_tokens: max_completion_tokens,
         estimated_cost_micros: worst.estimated_cost_micros,
         worst_model: worst.model,
         models: estimates
       }}
    end
  end

  def estimate(model_id, input_tokens, output_tokens)
      when is_binary(model_id) and is_integer(input_tokens) and is_integer(output_tokens) do
    estimate(:openrouter, model_id, input_tokens, output_tokens)
  end

  def estimate(_model_id, _input_tokens, _output_tokens) do
    {:error, Error.invalid_request("Invalid token estimate")}
  end

  def estimate(provider, model_id, input_tokens, output_tokens)
      when is_binary(model_id) and is_integer(input_tokens) and is_integer(output_tokens) do
    with :ok <- ensure_estimable_model(model_id) do
      pricing = Pricing.estimate(provider, model_id, input_tokens, output_tokens)

      {:ok,
       %{
         model: model_id,
         input_tokens: nonnegative(input_tokens),
         output_tokens: nonnegative(output_tokens),
         estimated_cost_micros: pricing.estimated_cost_micros,
         pricing: pricing.pricing
       }}
    end
  end

  def estimate(_provider, _model_id, _input_tokens, _output_tokens) do
    {:error, Error.invalid_request("Invalid token estimate")}
  end

  defp estimates_for_models(_provider, [], _input_tokens, _output_tokens) do
    {:error, Error.configuration_error("No LLM models configured")}
  end

  defp estimates_for_models(provider, models, input_tokens, output_tokens) do
    Enum.reduce_while(models, {:ok, []}, fn model_id, {:ok, estimates} ->
      case estimate(provider, model_id, input_tokens, output_tokens) do
        {:ok, estimate} -> {:cont, {:ok, [estimate | estimates]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, estimates} -> {:ok, Enum.reverse(estimates)}
      {:error, error} -> {:error, error}
    end
  end

  defp max_completion_tokens(%Request{} = request, opts) do
    value =
      Keyword.get(opts, :max_completion_tokens) ||
        request.max_output_tokens ||
        llm_config()
        |> Keyword.get(:openrouter, [])
        |> Keyword.get(:max_completion_tokens) ||
        Keyword.get(llm_config(), :max_output_tokens, 2_000)

    if is_integer(value) and value > 0, do: value, else: 2_000
  end

  defp normalize_models(models) when is_list(models), do: Enum.filter(models, &is_binary/1)
  defp normalize_models(model) when is_binary(model), do: [model]
  defp normalize_models(_model), do: []

  defp ensure_estimable_model(model_id) do
    case ModelCatalog.fetch(model_id) do
      {:ok, _model} ->
        :ok

      {:error, error} ->
        ensure_estimable_openrouter_model(model_id, error)
    end
  end

  defp ensure_estimable_openrouter_model(model_id, fallback_error) do
    case OpenRouterCatalog.fetch_model_by_model_id(model_id) do
      {:ok, %OpenRouterModel{status: "validated", enabled: true}} -> :ok
      _reason -> {:error, fallback_error}
    end
  rescue
    DBConnection.OwnershipError -> {:error, fallback_error}
  end

  defp nonnegative(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative(_value), do: 0

  defp llm_config, do: Application.get_env(:agentic_assistant_platform_ve, :llm, [])
end
