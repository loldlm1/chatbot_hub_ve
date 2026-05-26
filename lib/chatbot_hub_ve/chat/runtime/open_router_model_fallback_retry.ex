defmodule ChatbotHubVe.Chat.Runtime.OpenRouterModelFallbackRetry do
  @moduledoc false

  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget

  @retry_policy "openrouter_primary_model_contract_retry"

  def retry_policy, do: @retry_policy

  def eligible?(%{} = opts, %LLMError{} = error) do
    ResponseRetryBudget.allowed?(llm_opts(opts)) and
      not retried?(opts) and
      structured_contract_failure?(error) and
      openrouter_response?(opts) and
      (fallback_model_response?(opts) or primary_model_retryable_failure?(error, opts))
  end

  def retry_opts(%{} = opts, llm_opts) when is_list(llm_opts) do
    primary_model = primary_model(opts)

    llm_opts
    |> ResponseRetryBudget.consume()
    |> Keyword.put(:model, primary_model)
    |> Keyword.put(:models, [primary_model])
    |> Keyword.put(:openrouter_primary_model_contract_retry, true)
    |> Keyword.put(:retry_policy, @retry_policy)
  end

  def primary_model(%{} = opts) do
    [
      field(Map.get(opts, :started_attempt), :model),
      field(Map.get(opts, :request), :model),
      Keyword.get(llm_opts(opts), :model),
      first_model(Keyword.get(llm_opts(opts), :models))
    ]
    |> Enum.find(&present_string?/1)
  end

  defp retried?(opts) do
    Keyword.get(llm_opts(opts), :openrouter_primary_model_contract_retry) == true
  end

  defp structured_contract_failure?(%LLMError{
         type: :invalid_response,
         metadata: %{"contract_failure" => failure}
       })
       when is_binary(failure) and failure != "",
       do: true

  defp structured_contract_failure?(_error), do: false

  defp openrouter_response?(opts) do
    [
      field(Map.get(opts, :response), :provider),
      field(Map.get(opts, :started_attempt), :provider),
      Keyword.get(llm_opts(opts), :provider)
    ]
    |> Enum.any?(&openrouter?/1)
  end

  defp fallback_model_response?(opts) do
    primary_model = primary_model(opts)
    response_model = field(Map.get(opts, :response), :model)

    present_string?(primary_model) and present_string?(response_model) and
      response_model != primary_model
  end

  defp primary_model_retryable_failure?(
         %LLMError{metadata: %{"contract_failure" => failure}},
         opts
       )
       when failure in [
              "invalid_json",
              "invalid_shape",
              "inconsistent_answer_now",
              "inconsistent_clarification",
              "inconsistent_evidence",
              "inconsistent_final_answer",
              "inconsistent_safety_limit",
              "inconsistent_tool_assessment",
              "inconsistent_turn_action",
              "missing_message_content",
              "missing_required_fields",
              "query_required"
            ] do
    present_string?(primary_model(opts))
  end

  defp primary_model_retryable_failure?(_error, _opts), do: false

  defp llm_opts(opts) do
    Map.get(opts, :llm_opts) || Map.get(opts, :answer_opts) || []
  end

  defp field(%Request{} = request, :model), do: request.model
  defp field(%Response{} = response, :model), do: response.model
  defp field(%Response{} = response, :provider), do: response.provider
  defp field(%{model: model}, :model), do: model
  defp field(%{provider: provider}, :provider), do: provider
  defp field(_struct_or_map, _field), do: nil

  defp first_model(models) when is_list(models), do: Enum.find(models, &present_string?/1)
  defp first_model(_models), do: nil

  defp openrouter?(:openrouter), do: true
  defp openrouter?("openrouter"), do: true
  defp openrouter?(_provider), do: false

  defp present_string?(value), do: is_binary(value) and String.trim(value) != ""
end
