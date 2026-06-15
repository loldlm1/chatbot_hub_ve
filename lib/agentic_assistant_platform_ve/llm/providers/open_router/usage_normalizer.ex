defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.UsageNormalizer do
  @moduledoc """
  Normalizes OpenRouter usage and generation accounting into safe platform fields.

  OpenRouter response bodies and generation details may include provider-owned
  token and cost accounting. This module stores only compact counters and cost
  values; raw prompts, completions, provider bodies, and credentials stay out of
  attempt and usage-event metadata.
  """

  alias AgenticAssistantPlatformVe.LLM.CostEstimator
  alias AgenticAssistantPlatformVe.LLM.Usage

  @provider_actual_cost_unit "openrouter_credits"

  def response_usage(%{} = usage, model) do
    input_tokens = usage_input_tokens(usage)
    output_tokens = usage_output_tokens(usage)
    provider_actual_cost_micros = cost_micros(usage["cost"])

    Usage.new(%{
      input_tokens: input_tokens,
      output_tokens: output_tokens,
      estimated_cost_micros: estimated_cost_micros(model, input_tokens, output_tokens),
      provider_actual_cost_micros: provider_actual_cost_micros,
      metadata:
        usage
        |> response_metadata()
        |> Map.merge(pricing_metadata(model, input_tokens, output_tokens))
    })
  end

  def missing_usage do
    Usage.new(%{metadata: %{"usage_source" => "missing_provider_usage"}})
  end

  def error_body_usage_metadata(%{"usage" => usage}) when is_map(usage) do
    usage
    |> response_metadata()
    |> Map.put("usage_source", "openrouter_response")
  end

  def error_body_usage_metadata(_body), do: %{}

  def generation_usage(payload, model, opts \\ [])

  def generation_usage(%{} = payload, model, opts) do
    data = generation_data(payload)

    if invalid_generation_data?(data) do
      {:error, :invalid_generation_payload}
    else
      reconciled_at = Keyword.get_lazy(opts, :reconciled_at, &DateTime.utc_now/0)
      input_tokens = generation_input_tokens(data)
      output_tokens = generation_output_tokens(data)
      cost_source = generation_cost_source(data)
      provider_actual_cost_micros = cost_micros(cost_source)

      {:ok,
       Usage.new(%{
         input_tokens: input_tokens,
         output_tokens: output_tokens,
         estimated_cost_micros: estimated_cost_micros(model, input_tokens, output_tokens),
         provider_actual_cost_micros: provider_actual_cost_micros,
         metadata: generation_metadata(data, cost_source, reconciled_at)
       })}
    end
  end

  def generation_usage(_payload, _model, _opts), do: {:error, :invalid_generation_payload}

  defp response_metadata(%{} = usage) do
    %{
      "usage_source" => "openrouter_response",
      "total_tokens" => integer_or_nil(usage["total_tokens"]),
      "provider_usage_input_tokens" => integer_or_nil(usage_input_tokens(usage)),
      "provider_usage_output_tokens" => integer_or_nil(usage_output_tokens(usage)),
      "provider_usage_total_tokens" => integer_or_nil(usage["total_tokens"]),
      "provider_usage_cost" => decimal_string(usage["cost"]),
      "provider_actual_cost_micros" => cost_micros(usage["cost"]),
      "provider_actual_cost_unit" => @provider_actual_cost_unit,
      "reasoning_tokens" => integer_or_nil(reasoning_tokens(usage)),
      "cached_tokens" => integer_or_nil(cached_tokens(usage)),
      "cache_write_tokens" => integer_or_nil(cache_write_tokens(usage)),
      "prompt_audio_tokens" => integer_or_nil(prompt_audio_tokens(usage)),
      "completion_audio_tokens" => integer_or_nil(completion_audio_tokens(usage)),
      "prompt_media_tokens" => integer_or_nil(prompt_media_tokens(usage)),
      "completion_media_tokens" => integer_or_nil(completion_media_tokens(usage))
    }
    |> reject_nil_or_zero_cost_without_source(usage)
  end

  defp generation_metadata(data, cost_source, reconciled_at) do
    %{
      "usage_source" => "openrouter_generation",
      "generation_reconciliation_status" => "succeeded",
      "generation_reconciled_at" => DateTime.to_iso8601(reconciled_at),
      "generation_id" => safe_text(data["id"] || data["generation_id"]),
      "generation_provider_name" => safe_text(data["provider_name"] || data["provider"]),
      "generation_finish_reason" => safe_text(data["finish_reason"]),
      "generation_latency_ms" => integer_or_nil(latency_ms(data)),
      "provider_usage_input_tokens" => integer_or_nil(generation_input_tokens(data)),
      "provider_usage_output_tokens" => integer_or_nil(generation_output_tokens(data)),
      "provider_usage_total_tokens" => integer_or_nil(generation_total_tokens(data)),
      "provider_usage_cost" => decimal_string(cost_source),
      "provider_actual_cost_micros" => cost_micros(cost_source),
      "provider_actual_cost_unit" => @provider_actual_cost_unit,
      "reasoning_tokens" => integer_or_nil(generation_reasoning_tokens(data)),
      "cached_tokens" => integer_or_nil(generation_cached_tokens(data))
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp reject_nil_or_zero_cost_without_source(metadata, usage) do
    metadata
    |> Enum.reject(fn
      {"provider_actual_cost_micros", 0} -> is_nil(decimal_value(usage["cost"]))
      {"provider_actual_cost_unit", _unit} -> is_nil(decimal_value(usage["cost"]))
      {_key, nil} -> true
      {_key, _value} -> false
    end)
    |> Map.new()
  end

  defp usage_input_tokens(usage),
    do: integer(usage["prompt_tokens"] || usage["input_tokens"])

  defp usage_output_tokens(usage),
    do: integer(usage["completion_tokens"] || usage["output_tokens"])

  defp reasoning_tokens(usage) do
    get_in(usage, ["completion_tokens_details", "reasoning_tokens"]) ||
      get_in(usage, ["output_tokens_details", "reasoning_tokens"]) ||
      usage["reasoning_tokens"]
  end

  defp cached_tokens(usage) do
    get_in(usage, ["prompt_tokens_details", "cached_tokens"]) ||
      get_in(usage, ["input_tokens_details", "cached_tokens"]) ||
      usage["cached_tokens"]
  end

  defp cache_write_tokens(usage) do
    get_in(usage, ["prompt_tokens_details", "cache_write_tokens"]) ||
      get_in(usage, ["input_tokens_details", "cache_write_tokens"]) ||
      get_in(usage, ["prompt_tokens_details", "cache_creation_tokens"]) ||
      usage["cache_write_tokens"] ||
      usage["cache_creation_tokens"]
  end

  defp prompt_audio_tokens(usage) do
    get_in(usage, ["prompt_tokens_details", "audio_tokens"]) ||
      get_in(usage, ["input_tokens_details", "audio_tokens"]) ||
      usage["prompt_audio_tokens"] ||
      usage["input_audio_tokens"]
  end

  defp completion_audio_tokens(usage) do
    get_in(usage, ["completion_tokens_details", "audio_tokens"]) ||
      get_in(usage, ["output_tokens_details", "audio_tokens"]) ||
      usage["completion_audio_tokens"] ||
      usage["output_audio_tokens"]
  end

  defp prompt_media_tokens(usage) do
    get_in(usage, ["prompt_tokens_details", "image_tokens"]) ||
      get_in(usage, ["input_tokens_details", "image_tokens"]) ||
      usage["prompt_media_tokens"] ||
      usage["input_media_tokens"] ||
      usage["image_tokens"]
  end

  defp completion_media_tokens(usage) do
    get_in(usage, ["completion_tokens_details", "image_tokens"]) ||
      get_in(usage, ["output_tokens_details", "image_tokens"]) ||
      usage["completion_media_tokens"] ||
      usage["output_media_tokens"]
  end

  defp generation_data(%{"data" => data}) when is_map(data), do: data
  defp generation_data(%{} = payload), do: payload

  defp invalid_generation_data?(data) when data == %{}, do: true

  defp invalid_generation_data?(data) do
    not Enum.any?(
      [
        data["id"],
        data["generation_id"],
        generation_input_tokens(data),
        generation_output_tokens(data),
        generation_reasoning_tokens(data),
        generation_cost_source(data)
      ],
      &present?/1
    )
  end

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(value) when is_integer(value), do: value > 0
  defp present?(value) when is_float(value), do: value > 0
  defp present?(%Decimal{} = value), do: Decimal.compare(value, Decimal.new(0)) == :gt
  defp present?(_value), do: false

  defp generation_input_tokens(data) do
    integer(data["native_tokens_prompt"] || data["tokens_prompt"] || data["prompt_tokens"])
  end

  defp generation_output_tokens(data) do
    integer(
      data["native_tokens_completion"] || data["tokens_completion"] ||
        data["completion_tokens"]
    )
  end

  defp generation_total_tokens(data) do
    integer(
      data["native_tokens_total"] || data["tokens_total"] || data["total_tokens"] ||
        generation_input_tokens(data) + generation_output_tokens(data)
    )
  end

  defp generation_reasoning_tokens(data) do
    data["native_tokens_reasoning"] || data["tokens_reasoning"] || data["reasoning_tokens"]
  end

  defp generation_cached_tokens(data) do
    data["native_tokens_cached"] || data["tokens_cached"] || data["cached_tokens"]
  end

  defp generation_cost_source(data) do
    data["total_cost"] || data["cost"] || get_in(data, ["usage", "cost"])
  end

  defp latency_ms(data) do
    data["latency_ms"] || data["generation_time_ms"] ||
      seconds_to_millis(data["generation_time"]) ||
      seconds_to_millis(data["latency"])
  end

  defp seconds_to_millis(value) do
    with %Decimal{} = decimal <- decimal_value(value),
         true <- Decimal.compare(decimal, Decimal.new(0)) != :lt do
      decimal
      |> Decimal.mult(Decimal.new(1000))
      |> Decimal.round(0, :half_up)
      |> Decimal.to_integer()
    else
      _other -> nil
    end
  end

  defp estimated_cost_micros(model, input_tokens, output_tokens) do
    case CostEstimator.estimate(:openrouter, model, input_tokens, output_tokens) do
      {:ok, estimate} -> estimate.estimated_cost_micros
      {:error, _error} -> 0
    end
  end

  defp pricing_metadata(model, input_tokens, output_tokens) do
    case CostEstimator.estimate(:openrouter, model, input_tokens, output_tokens) do
      {:ok, estimate} ->
        AgenticAssistantPlatformVe.Usage.Pricing.pricing_metadata(estimate.pricing)

      {:error, _error} ->
        %{}
    end
  end

  defp cost_micros(value) do
    with %Decimal{} = decimal <- decimal_value(value),
         true <- Decimal.compare(decimal, Decimal.new(0)) != :lt do
      decimal
      |> Decimal.mult(Decimal.new(1_000_000))
      |> Decimal.round(0, :half_up)
      |> Decimal.to_integer()
    else
      _other -> 0
    end
  end

  defp decimal_string(value) do
    case decimal_value(value) do
      %Decimal{} = decimal -> Decimal.to_string(decimal, :normal)
      nil -> nil
    end
  end

  defp decimal_value(%Decimal{} = value), do: value
  defp decimal_value(value) when is_integer(value), do: Decimal.new(value)
  defp decimal_value(value) when is_float(value), do: Decimal.from_float(value)

  defp decimal_value(value) when is_binary(value) do
    value = String.trim(value)

    with false <- value == "",
         {decimal, ""} <- Decimal.parse(value) do
      decimal
    else
      _other -> float_decimal_value(value)
    end
  end

  defp decimal_value(_value), do: nil

  defp float_decimal_value(value) do
    case Float.parse(value) do
      {float, ""} when float >= 0 -> Decimal.from_float(float)
      _other -> nil
    end
  end

  defp integer(value) when is_integer(value) and value >= 0, do: value
  defp integer(value) when is_float(value) and value >= 0, do: trunc(value)

  defp integer(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} when integer >= 0 -> integer
      _other -> 0
    end
  end

  defp integer(_value), do: 0

  defp integer_or_nil(nil), do: nil
  defp integer_or_nil(value), do: integer(value)

  defp safe_text(value) when is_binary(value) and value != "",
    do: String.slice(value, 0, 160)

  defp safe_text(_value), do: nil
end
