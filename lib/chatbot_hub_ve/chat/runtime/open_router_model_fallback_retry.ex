defmodule ChatbotHubVe.Chat.Runtime.OpenRouterModelFallbackRetry do
  @moduledoc false

  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget

  @retry_policy "openrouter_primary_model_contract_retry"
  @ordered_route_fallback_policy "ordered_route_fallback"

  def retry_policy, do: @retry_policy

  def eligible?(%{} = opts, %LLMError{} = error) do
    ResponseRetryBudget.allowed?(llm_opts(opts)) and
      not retried?(opts) and
      structured_contract_failure?(error) and
      openrouter_response?(opts) and
      (fallback_model_response?(opts) or primary_model_retryable_failure?(error, opts))
  end

  def ordered_route_fallback_eligible?(%{} = opts, %LLMError{} = error, attempts) do
    structured_contract_failure?(error) and
      not message_refusal?(error) and
      openrouter_response?(opts) and
      remaining_route_ids(opts, attempts) != []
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

  def ordered_route_fallback_opts(%{} = opts, llm_opts, attempts, %LLMError{} = error)
      when is_list(llm_opts) do
    llm_opts
    |> Keyword.delete(:openrouter_primary_model_contract_retry)
    |> Keyword.delete(:structured_contract_retry)
    |> Keyword.delete(:llm_response_retry_budget_remaining)
    |> Keyword.put(:route_ids, remaining_route_ids(opts, attempts))
    |> Keyword.put(:retry_policy, @ordered_route_fallback_policy)
    |> Keyword.put(:ordered_route_fallback_reason, contract_failure(error))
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

  defp message_refusal?(%LLMError{metadata: metadata}) do
    metadata["message_refusal_present"] in [true, "true"]
  end

  defp contract_failure(%LLMError{metadata: %{"contract_failure" => failure}})
       when is_binary(failure) and failure != "",
       do: failure

  defp contract_failure(%LLMError{type: type}), do: Atom.to_string(type)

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

  defp remaining_route_ids(opts, attempts) do
    route_ids =
      opts
      |> llm_opts()
      |> Keyword.get(:route_ids, [])
      |> RouteCatalog.normalize_route_ids()

    current_route_id = current_route_id(attempts)

    cond do
      route_ids == [] ->
        []

      is_binary(current_route_id) ->
        remaining_after_route_id(route_ids, current_route_id)

      is_integer(current_route_index(attempts)) ->
        Enum.drop(route_ids, current_route_index(attempts))

      true ->
        []
    end
  end

  defp remaining_after_route_id(route_ids, current_route_id) do
    case Enum.split_while(route_ids, &(&1 != current_route_id)) do
      {_seen, [_current | remaining]} -> remaining
      _other -> []
    end
  end

  defp current_route_id(attempts) do
    attempts
    |> List.wrap()
    |> Enum.reverse()
    |> Enum.find_value(fn attempt ->
      metadata = field(attempt, :metadata) || %{}

      case metadata["route_id"] do
        route_id when is_binary(route_id) and route_id != "" -> route_id
        _other -> nil
      end
    end)
  end

  defp current_route_index(attempts) do
    attempts
    |> List.wrap()
    |> Enum.reverse()
    |> Enum.find_value(fn attempt ->
      metadata = field(attempt, :metadata) || %{}
      positive_integer(metadata["ordered_route_index"])
    end)
  end

  defp field(%Request{} = request, :model), do: request.model
  defp field(%Response{} = response, :model), do: response.model
  defp field(%Response{} = response, :provider), do: response.provider
  defp field(%{model: model}, :model), do: model
  defp field(%{provider: provider}, :provider), do: provider
  defp field(%{metadata: metadata}, :metadata), do: metadata
  defp field(_struct_or_map, _field), do: nil

  defp first_model(models) when is_list(models), do: Enum.find(models, &present_string?/1)
  defp first_model(_models), do: nil

  defp positive_integer(value) when is_integer(value) and value > 0, do: value

  defp positive_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> nil
    end
  end

  defp positive_integer(_value), do: nil

  defp openrouter?(:openrouter), do: true
  defp openrouter?("openrouter"), do: true
  defp openrouter?(_provider), do: false

  defp present_string?(value), do: is_binary(value) and String.trim(value) != ""
end
