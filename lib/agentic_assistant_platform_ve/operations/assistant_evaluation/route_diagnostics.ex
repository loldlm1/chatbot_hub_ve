defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.RouteDiagnostics do
  @moduledoc false

  alias AgenticAssistantPlatformVe.LLM.Attempt

  def build(attempts) do
    attempts = Enum.filter(List.wrap(attempts), &match?(%Attempt{}, &1))

    routes =
      attempts
      |> Enum.group_by(&route_diagnostic_key/1)
      |> Enum.map(fn {_key, route_attempts} -> route_diagnostic(route_attempts) end)
      |> Enum.sort_by(fn route ->
        {route.route_index || 999, route.route_id || "", route.models}
      end)

    %{
      routes: routes,
      totals: route_diagnostic_totals(routes)
    }
  end

  defp route_diagnostic_key(%Attempt{} = attempt) do
    metadata = attempt_metadata(attempt)

    {
      route_integer(metadata, "ordered_route_index") || 0,
      metadata["route_id"] || attempt.model || "unknown"
    }
  end

  defp route_diagnostic(route_attempts) do
    metadata_values = Enum.map(route_attempts, &attempt_metadata/1)

    %{
      route_index: first_route_integer(metadata_values, "ordered_route_index"),
      route_count: first_route_integer(metadata_values, "ordered_route_count"),
      route_id: first_route_value(metadata_values, "route_id"),
      route_candidate_role: first_route_value(metadata_values, "route_candidate_role"),
      models: route_attempts |> Enum.map(& &1.model) |> Enum.reject(&is_nil/1) |> Enum.uniq(),
      attempts: length(route_attempts),
      succeeded: Enum.count(route_attempts, &(&1.status == "succeeded")),
      failed: Enum.count(route_attempts, &(&1.status == "failed")),
      timeout_count: Enum.count(route_attempts, &(&1.error_type == "timeout")),
      invalid_response_count: Enum.count(route_attempts, &(&1.error_type == "invalid_response")),
      fallback_count:
        Enum.count(
          route_attempts,
          &(attempt_metadata(&1)["retry_policy"] == "ordered_route_fallback")
        ),
      structured_retry_count: Enum.count(route_attempts, &structured_retry_attempt?/1),
      input_tokens: Enum.sum(Enum.map(route_attempts, &safe_integer(&1.input_tokens))),
      output_tokens: Enum.sum(Enum.map(route_attempts, &safe_integer(&1.output_tokens))),
      estimated_cost_micros:
        Enum.sum(Enum.map(route_attempts, &safe_integer(&1.estimated_cost_micros))),
      provider_actual_cost_micros:
        Enum.sum(Enum.map(route_attempts, &safe_integer(&1.provider_actual_cost_micros))),
      failure_types:
        route_attempts
        |> Enum.map(& &1.error_type)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      fallback_reasons:
        metadata_values
        |> Enum.map(& &1["ordered_route_fallback_reason"])
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp route_diagnostic_totals(routes) do
    %{
      route_count: length(routes),
      attempts: Enum.sum(Enum.map(routes, & &1.attempts)),
      succeeded: Enum.sum(Enum.map(routes, & &1.succeeded)),
      failed: Enum.sum(Enum.map(routes, & &1.failed)),
      timeout_count: Enum.sum(Enum.map(routes, & &1.timeout_count)),
      invalid_response_count: Enum.sum(Enum.map(routes, & &1.invalid_response_count)),
      fallback_count: Enum.sum(Enum.map(routes, & &1.fallback_count)),
      structured_retry_count: Enum.sum(Enum.map(routes, & &1.structured_retry_count)),
      input_tokens: Enum.sum(Enum.map(routes, & &1.input_tokens)),
      output_tokens: Enum.sum(Enum.map(routes, & &1.output_tokens)),
      estimated_cost_micros: Enum.sum(Enum.map(routes, & &1.estimated_cost_micros)),
      provider_actual_cost_micros: Enum.sum(Enum.map(routes, & &1.provider_actual_cost_micros))
    }
  end

  defp structured_retry_attempt?(%Attempt{} = attempt) do
    attempt_metadata(attempt)["retry_policy"] in [
      "structured_contract_retry",
      "openrouter_primary_model_contract_retry"
    ]
  end

  defp first_route_integer(metadata_values, key) do
    Enum.find_value(metadata_values, &route_integer(&1, key))
  end

  defp route_integer(metadata, key) when is_map(metadata) do
    case metadata[key] do
      value when is_integer(value) -> value
      value when is_binary(value) -> parse_positive_integer(value)
      _value -> nil
    end
  end

  defp route_integer(_metadata, _key), do: nil

  defp parse_positive_integer(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> nil
    end
  end

  defp first_route_value(metadata_values, key) do
    Enum.find_value(metadata_values, fn metadata ->
      case metadata[key] do
        value when is_binary(value) and value != "" -> value
        _value -> nil
      end
    end)
  end

  defp attempt_metadata(%Attempt{metadata: metadata}) when is_map(metadata), do: metadata
  defp attempt_metadata(_attempt), do: %{}

  defp safe_integer(value) when is_integer(value), do: value
  defp safe_integer(_value), do: 0
end
