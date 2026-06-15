defmodule AgenticAssistantPlatformVe.LLM.OpenRouterMetadata do
  @moduledoc """
  Normalizes OpenRouter model and endpoint metadata into safe internal maps.
  """

  @required_parameters ~w(reasoning tools tool_choice structured_outputs response_format)
  @micros_per_million_tokens Decimal.new("1000000000000")
  @latency_second_threshold Decimal.new("30")

  def required_parameters, do: @required_parameters

  def normalize_model(%{} = model) do
    supported_parameters = normalize_parameters(model["supported_parameters"])
    pricing = model["pricing"] || %{}

    %{
      model_id: safe_text(model["id"], 180),
      label: safe_text(model["name"] || model["id"], 180),
      prompt_micros_per_million: price_to_micros_per_million(pricing["prompt"]),
      completion_micros_per_million: price_to_micros_per_million(pricing["completion"]),
      currency: "USD",
      context_length: integer_value(model["context_length"]),
      max_completion_tokens: integer_value(model["max_completion_tokens"]),
      supported_parameters: supported_parameters,
      capabilities: capabilities(supported_parameters),
      metadata: %{
        "source" => "openrouter_metadata",
        "supported_parameters" => supported_parameters
      }
    }
  end

  def normalize_model(_model), do: nil

  def normalize_endpoints(endpoints, opts \\ [])

  def normalize_endpoints(endpoints, opts) when is_list(endpoints) do
    required_parameters = Keyword.get(opts, :required_parameters, @required_parameters)

    Enum.map(endpoints, &normalize_endpoint(&1, required_parameters))
  end

  def normalize_endpoints(_endpoints, _opts), do: []

  def normalize_endpoint(endpoint, required_parameters \\ @required_parameters)

  def normalize_endpoint(%{} = endpoint, required_parameters) do
    supported_parameters = normalize_parameters(endpoint["supported_parameters"])
    provider_name = safe_text(endpoint["provider_name"] || endpoint["provider"], 180)
    provider_slug = provider_slug(endpoint, provider_name)
    pricing = endpoint["pricing"] || %{}
    status = safe_text(endpoint["status"], 80)
    missing_parameters = missing_parameters(required_parameters, supported_parameters)
    metadata_snapshot = metadata_snapshot(endpoint)

    %{
      provider_slug: provider_slug,
      provider_tag: safe_text(endpoint["provider_tag"] || endpoint["tag"], 120),
      provider_name: provider_name,
      endpoint_id: safe_text(endpoint["endpoint_id"] || endpoint["id"], 180),
      status: status,
      supported_parameters: supported_parameters,
      prompt_micros_per_million: price_to_micros_per_million(pricing["prompt"]),
      completion_micros_per_million: price_to_micros_per_million(pricing["completion"]),
      context_length: integer_value(endpoint["context_length"]),
      max_completion_tokens: integer_value(endpoint["max_completion_tokens"]),
      latency_p50_ms: latency_ms(endpoint, "p50"),
      latency_p90_ms: latency_ms(endpoint, "p90"),
      throughput_p50_tokens_per_second:
        decimal_value(endpoint_metric(endpoint, "throughput", "p50")),
      throughput_p90_tokens_per_second:
        decimal_value(endpoint_metric(endpoint, "throughput", "p90")),
      uptime_percent: uptime_percent(endpoint),
      eligible: missing_parameters == [] and healthy_status?(status),
      eligibility_reason: eligibility_reason(missing_parameters, status),
      missing_parameters: missing_parameters,
      metadata_sha256: metadata_sha256(metadata_snapshot),
      metadata_snapshot: metadata_snapshot
    }
  end

  def normalize_endpoint(_endpoint, _required_parameters), do: nil

  defp normalize_parameters(parameters) when is_list(parameters) do
    parameters
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end

  defp normalize_parameters(_parameters), do: []

  defp capabilities(supported_parameters) do
    Map.new(@required_parameters, fn parameter ->
      {parameter, parameter in supported_parameters}
    end)
  end

  defp missing_parameters(required_parameters, supported_parameters) do
    Enum.reject(required_parameters, &(&1 in supported_parameters))
  end

  defp eligibility_reason([], status) do
    if healthy_status?(status), do: "eligible", else: "endpoint_status_unhealthy"
  end

  defp eligibility_reason(missing_parameters, _status) do
    "missing_required_parameters:" <> Enum.join(missing_parameters, ",")
  end

  defp healthy_status?(nil), do: true
  defp healthy_status?(""), do: true

  defp healthy_status?(status) when is_binary(status) do
    status
    |> String.downcase()
    |> then(&(&1 not in ~w(unavailable offline down disabled error failed unhealthy)))
  end

  defp price_to_micros_per_million(value) do
    with %Decimal{} = decimal <- decimal_value(value),
         true <- Decimal.compare(decimal, Decimal.new(0)) != :lt do
      decimal
      |> Decimal.mult(@micros_per_million_tokens)
      |> Decimal.round(0)
      |> Decimal.to_integer()
    else
      _other -> nil
    end
  end

  defp latency_ms(endpoint, percentile) do
    value =
      endpoint["latency_#{percentile}_ms"] ||
        endpoint["latency_#{percentile}"] ||
        endpoint_metric(endpoint, "latency", "#{percentile}_ms") ||
        endpoint_metric(endpoint, "latency", percentile)

    with %Decimal{} = decimal <- decimal_value(value),
         true <- Decimal.compare(decimal, Decimal.new(0)) != :lt do
      decimal =
        if Decimal.compare(decimal, @latency_second_threshold) in [:lt, :eq] do
          Decimal.mult(decimal, Decimal.new(1000))
        else
          decimal
        end

      decimal
      |> Decimal.round(0)
      |> Decimal.to_integer()
    else
      _other -> nil
    end
  end

  defp endpoint_metric(endpoint, metric, percentile) do
    endpoint[metric]
    |> case do
      %{} = metrics ->
        metrics[percentile] || metrics[to_string(percentile)]

      _other ->
        nil
    end
  end

  defp uptime_percent(endpoint) do
    value = endpoint["uptime_percent"] || endpoint["uptime"]

    with %Decimal{} = decimal <- decimal_value(value),
         true <- Decimal.compare(decimal, Decimal.new(0)) != :lt do
      if Decimal.compare(decimal, Decimal.new(1)) in [:lt, :eq] do
        Decimal.mult(decimal, Decimal.new(100))
      else
        decimal
      end
    else
      _other -> nil
    end
  end

  defp integer_value(value) when is_integer(value) and value > 0, do: value

  defp integer_value(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} when integer > 0 -> integer
      _other -> nil
    end
  end

  defp integer_value(_value), do: nil

  defp decimal_value(%Decimal{} = decimal), do: decimal
  defp decimal_value(value) when is_integer(value), do: Decimal.new(value)
  defp decimal_value(value) when is_float(value), do: Decimal.from_float(value)

  defp decimal_value(value) when is_binary(value) do
    case Decimal.parse(String.trim(value)) do
      {decimal, ""} -> decimal
      _other -> nil
    end
  end

  defp decimal_value(_value), do: nil

  defp provider_slug(endpoint, provider_name) do
    endpoint["provider_slug"] ||
      endpoint["slug"] ||
      endpoint["provider_tag"] ||
      slugify(provider_name)
  end

  defp slugify(value) when is_binary(value) and value != "" do
    value
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 120)
  end

  defp slugify(_value), do: "unknown"

  defp metadata_snapshot(endpoint) do
    endpoint
    |> Map.take([
      "id",
      "endpoint_id",
      "provider",
      "provider_name",
      "provider_slug",
      "provider_tag",
      "tag",
      "status",
      "supported_parameters",
      "pricing",
      "context_length",
      "max_completion_tokens",
      "latency",
      "latency_p50_ms",
      "latency_p90_ms",
      "throughput",
      "uptime",
      "uptime_percent"
    ])
  end

  defp metadata_sha256(metadata_snapshot) do
    metadata_snapshot
    |> Jason.encode!()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp safe_text(value, max) when is_binary(value) do
    value
    |> String.trim()
    |> String.slice(0, max)
  end

  defp safe_text(_value, _max), do: nil
end
