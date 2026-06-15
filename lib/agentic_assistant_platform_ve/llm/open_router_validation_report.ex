defmodule AgenticAssistantPlatformVe.LLM.OpenRouterValidationReport do
  @moduledoc """
  Safe operator-facing OpenRouter validation and provider ranking report.

  The projection is whitelist-based. It intentionally excludes raw prompts,
  provider payloads, credentials, message content, hidden reasoning, and
  endpoint metadata snapshots that have not been normalized into safe fields.
  """

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModelValidationRun
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint

  @strict_capabilities ~w(reasoning tools tool_choice structured_outputs response_format)

  def for_model(%OpenRouterModel{} = model) do
    build(
      model,
      OpenRouterCatalog.latest_validation_run(model),
      OpenRouterCatalog.list_provider_endpoints(model)
    )
  end

  def build(%OpenRouterModel{} = model, validation_run, provider_endpoints) do
    provider_scores =
      provider_endpoints
      |> List.wrap()
      |> Enum.filter(&match?(%OpenRouterProviderEndpoint{}, &1))
      |> Enum.map(&provider_score/1)

    steps = validation_steps(validation_run)

    %{
      model_id: model.model_id,
      route_id: OpenRouterModel.route_id(model),
      label: model.label || model.model_id,
      status: model.status,
      enabled: model.enabled,
      attempt_count: model.validation_attempt_count,
      failure_code: validation_run && safe_text(validation_run.safe_failure_code, 120),
      failure_message: validation_run && safe_text(validation_run.safe_failure_message, 500),
      strict_flags: strict_flags(model),
      selected_provider_names: selected_provider_names(steps, provider_scores),
      steps: steps,
      provider_score_summary: provider_scores,
      provider_ranking_summary: provider_ranking_summary(provider_scores)
    }
  end

  def build(_model, _validation_run, _provider_endpoints) do
    %{
      model_id: nil,
      route_id: nil,
      label: nil,
      status: nil,
      enabled: false,
      attempt_count: 0,
      failure_code: nil,
      failure_message: nil,
      strict_flags: %{},
      selected_provider_names: [],
      steps: [],
      provider_score_summary: [],
      provider_ranking_summary: provider_ranking_summary([])
    }
  end

  defp strict_flags(%OpenRouterModel{capabilities: capabilities}) when is_map(capabilities) do
    Map.new(@strict_capabilities, fn capability ->
      {capability, capability?(capabilities, capability)}
    end)
  end

  defp strict_flags(_model), do: %{}

  defp capability?(capabilities, capability) do
    Map.get(capabilities, capability) == true or
      Map.get(capabilities, to_string(capability)) == true
  end

  defp validation_steps(nil), do: []

  defp validation_steps(%OpenRouterModelValidationRun{step_summaries: summaries})
       when is_map(summaries) do
    summaries
    |> Enum.sort_by(fn {step, _summary} -> to_string(step) end)
    |> Enum.map(fn {step, summary} -> validation_step(step, summary) end)
  end

  defp validation_steps(_run), do: []

  defp validation_step(step, summary) do
    summary = normalize_summary(summary)
    step_name = safe_text(step, 80) || "recorded"

    %{
      name: step_name,
      label: humanize(step_name),
      status: safe_text(first_present(summary, ["status", "result"]) || "recorded", 80),
      failure_code: safe_text(first_present(summary, ["failure_code", "code"]), 120),
      failure_category: safe_text(first_present(summary, ["failure_category"]), 120),
      selected_provider: safe_text(first_present(summary, ["selected_provider"]), 160),
      selected_model: safe_text(first_present(summary, ["selected_model"]), 180),
      schema: safe_text(first_present(summary, ["schema"]), 80),
      counts: count_fields(summary),
      strict_flags: strict_step_flags(summary)
    }
  end

  defp normalize_summary(summary) when is_map(summary) do
    Map.new(summary, fn {key, value} -> {to_string(key), value} end)
  end

  defp normalize_summary(summary) when is_binary(summary), do: %{"status" => summary}
  defp normalize_summary(_summary), do: %{"status" => "recorded"}

  defp count_fields(summary) do
    summary
    |> Map.take([
      "attempt_count",
      "compatible_endpoint_count",
      "endpoint_count",
      "hidden_model_fallback_count",
      "input_tokens",
      "max_native_tool_rounds",
      "max_planner_attempts",
      "output_tokens",
      "ranked_provider_count"
    ])
    |> Map.new(fn {key, value} -> {key, safe_integer(value)} end)
  end

  defp strict_step_flags(summary) do
    summary
    |> Map.take([
      "degraded",
      "provider_require_parameters",
      "response_format_sent",
      "response_healing_requested",
      "structured_outputs_sent"
    ])
    |> Map.new(fn {key, value} -> {key, value == true} end)
  end

  defp provider_score(%OpenRouterProviderEndpoint{} = endpoint) do
    score_explanation = score_explanation(endpoint)
    components = score_components(score_explanation)
    missing_metrics = missing_metrics(endpoint, components)

    %{
      provider_slug: safe_text(endpoint.provider_slug, 120),
      provider_name: safe_text(endpoint.provider_name || endpoint.provider_slug, 180),
      provider_tag: safe_text(endpoint.provider_tag, 120),
      endpoint_status: safe_text(endpoint.status, 80),
      eligible: endpoint.eligible == true,
      eligibility_reason:
        safe_text(endpoint.eligibility_reason || eligibility_label(endpoint), 220),
      supported_parameters: safe_string_list(endpoint.supported_parameters, 60),
      weighted_score: decimal_string(endpoint.weighted_score),
      score_components: components,
      missing_metrics: missing_metrics,
      metrics: %{
        latency_p90_ms: endpoint.latency_p90_ms,
        throughput_p90_tokens_per_second:
          decimal_string(endpoint.throughput_p90_tokens_per_second)
      },
      pricing: %{
        prompt_micros_per_million: endpoint.prompt_micros_per_million,
        completion_micros_per_million: endpoint.completion_micros_per_million
      }
    }
  end

  defp score_explanation(%OpenRouterProviderEndpoint{metadata_snapshot: snapshot})
       when is_map(snapshot) do
    case Map.get(snapshot, "score_explanation") || Map.get(snapshot, :score_explanation) do
      explanation when is_map(explanation) ->
        Map.new(explanation, fn {key, value} -> {to_string(key), value} end)

      _explanation ->
        %{}
    end
  end

  defp score_explanation(_endpoint), do: %{}

  defp score_components(%{"components" => components}) when is_map(components) do
    components
    |> Map.take(["input_price", "output_price", "latency_p90", "throughput_p90"])
    |> Map.new(fn {key, value} -> {key, safe_text(value, 60)} end)
  end

  defp score_components(_score_explanation), do: %{}

  defp missing_metrics(%OpenRouterProviderEndpoint{} = endpoint, components) do
    [
      {"input price", endpoint.prompt_micros_per_million},
      {"output price", endpoint.completion_micros_per_million},
      {"p90 latency", endpoint.latency_p90_ms},
      {"p90 throughput", endpoint.throughput_p90_tokens_per_second}
    ]
    |> Enum.filter(fn {_label, value} -> metric_missing?(value) end)
    |> Enum.map(&elem(&1, 0))
    |> maybe_mark_components_missing(components)
  end

  defp maybe_mark_components_missing(missing, components) do
    if components == %{} do
      Enum.uniq(missing ++ ["score components"])
    else
      missing
    end
  end

  defp metric_missing?(nil), do: true
  defp metric_missing?(%Decimal{} = decimal), do: Decimal.compare(decimal, Decimal.new(0)) != :gt
  defp metric_missing?(value) when is_integer(value), do: value <= 0
  defp metric_missing?(_value), do: false

  defp provider_ranking_summary(provider_scores) do
    eligible = Enum.filter(provider_scores, & &1.eligible)

    scored =
      Enum.filter(eligible, &(&1.weighted_score not in [nil, ""] and &1.missing_metrics == []))

    %{
      total_count: length(provider_scores),
      eligible_count: length(eligible),
      excluded_count: length(provider_scores) - length(eligible),
      scored_count: length(scored),
      missing_metric_count: Enum.count(provider_scores, &(&1.missing_metrics != [])),
      top_provider_name:
        provider_scores |> Enum.find(& &1.eligible) |> then(&(&1 && &1.provider_name))
    }
  end

  defp selected_provider_names(steps, provider_scores) do
    known_names =
      Map.new(provider_scores, fn provider ->
        {provider.provider_slug, provider.provider_name}
      end)

    steps
    |> Enum.map(& &1.selected_provider)
    |> Enum.reject(&is_nil/1)
    |> Enum.map(fn provider -> Map.get(known_names, provider, provider) end)
    |> Enum.uniq()
  end

  defp eligibility_label(%OpenRouterProviderEndpoint{eligible: true}), do: "eligible"
  defp eligibility_label(_endpoint), do: "not_eligible"

  defp first_present(map, keys) do
    Enum.find_value(keys, fn key ->
      value = Map.get(map, key)
      if value in [nil, ""], do: nil, else: value
    end)
  end

  defp safe_string_list(values, max_length) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&safe_text(&1, max_length))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp safe_string_list(_values, _max_length), do: []

  defp safe_text(nil, _max_length), do: nil

  defp safe_text(value, max_length) do
    text =
      value
      |> to_string()
      |> String.trim()

    cond do
      text == "" -> nil
      sensitive_value?(text) -> "[redacted]"
      true -> String.slice(text, 0, max_length)
    end
  end

  defp sensitive_value?(text) do
    Regex.match?(~r/raw[_\s-]?(prompt|provider|body|message|payload|response)/i, text) or
      Regex.match?(~r/provider[_\s-]?response/i, text) or
      Regex.match?(~r/widget[_\s-]?token/i, text) or
      Regex.match?(~r/hidden[_\s-]?reasoning/i, text) or
      Regex.match?(~r/customer[_\s-]?message/i, text) or
      Regex.match?(~r/transcript/i, text) or
      Regex.match?(~r/credential/i, text) or
      Regex.match?(~r/authorization/i, text) or
      Regex.match?(~r/bearer\s+[a-z0-9._-]+/i, text) or
      Regex.match?(~r/sk-[a-z0-9._-]+/i, text) or
      Regex.match?(~r/aapv_[a-z0-9._-]+/i, text)
  end

  defp safe_integer(value) when is_integer(value), do: value

  defp safe_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp safe_integer(_value), do: nil

  defp decimal_string(nil), do: nil
  defp decimal_string(%Decimal{} = decimal), do: Decimal.to_string(decimal, :normal)
  defp decimal_string(value) when is_integer(value), do: Integer.to_string(value)

  defp decimal_string(value) when is_float(value),
    do: value |> Decimal.from_float() |> decimal_string()

  defp decimal_string(value) when is_binary(value), do: safe_text(value, 60)
  defp decimal_string(_value), do: nil

  defp humanize(step) do
    step
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end
end
