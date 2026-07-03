defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.RollbackTrigger do
  @moduledoc """
  Pure Phase 68 rollback-trigger evaluator.

  The evaluator returns an operator recommendation only. It never mutates
  workflow assignments, kill switches, or runtime adoption config.
  """

  @default_min_canary_turns 10
  @default_provider_error_threshold 3
  @default_schema_failure_threshold 1

  @hold_only_codes MapSet.new(
                     ~w(insufficient_canary_sample insufficient_default_sample missing_assignment)
                   )

  def evaluate(summary, opts \\ [])

  def evaluate(summary, opts) when is_map(summary) do
    thresholds = map_value(summary, "thresholds")
    observation = map_value(summary, "observation")
    counts = map_value(summary, "counts")

    min_observed_turns = min_observed_turns(opts, thresholds)

    provider_error_threshold =
      int_option(
        opts,
        :provider_error_threshold,
        int_value(thresholds["provider_error_threshold"], @default_provider_error_threshold)
      )

    schema_failure_threshold =
      int_option(
        opts,
        :schema_failure_threshold,
        int_value(thresholds["schema_failure_threshold"], @default_schema_failure_threshold)
      )

    trigger_codes =
      []
      |> maybe_trigger(missing_assignment?(summary), "missing_assignment")
      |> maybe_trigger(gate_failed?(summary), "deterministic_gate_failed")
      |> maybe_trigger(live_eval_failed?(summary), "live_eval_failed")
      |> maybe_trigger(kill_switch_active?(summary), "active_kill_switch")
      |> maybe_trigger(
        int_value(counts["unsafe_runtime_metadata_count"], 0) > 0,
        "unsafe_runtime_metadata"
      )
      |> maybe_trigger(
        int_value(counts["unsupported_workflow_shape_count"], 0) > 0,
        "unsupported_workflow_shape"
      )
      |> maybe_trigger(
        int_value(counts["provider_error_count"], 0) >= provider_error_threshold,
        "provider_error_threshold_exceeded"
      )
      |> maybe_trigger(
        int_value(counts["schema_failure_count"], 0) >= schema_failure_threshold,
        "schema_failure_threshold_exceeded"
      )
      |> maybe_trigger(
        int_value(counts["tool_authorization_failure_count"], 0) > 0,
        "tool_authorization_failure"
      )
      |> maybe_trigger(
        int_value(counts["request_cap_breach_count"], 0) > 0,
        "provider_request_cap_exceeded"
      )
      |> maybe_trigger(
        int_value(counts["public_contract_regression_count"], 0) > 0,
        "public_contract_regression"
      )
      |> maybe_trigger(
        observed_turn_count(observation) < min_observed_turns,
        insufficient_sample_code(observation)
      )

    %{
      "recommendation" => recommendation(trigger_codes),
      "trigger_codes" => trigger_codes,
      "automatic_rollback" => false,
      "rollback_target_requires_known_good_eval" => true
    }
  end

  def evaluate(_summary, _opts) do
    %{
      "recommendation" => "hold",
      "trigger_codes" => ["invalid_observation_summary"],
      "automatic_rollback" => false,
      "rollback_target_requires_known_good_eval" => true
    }
  end

  defp missing_assignment?(summary) do
    summary
    |> map_value("assignment")
    |> Map.get("status")
    |> Kernel.==("missing")
  end

  defp gate_failed?(summary) do
    summary
    |> map_value("deterministic_gate")
    |> Map.get("status")
    |> Kernel.!=("passed")
  end

  defp live_eval_failed?(summary) do
    summary
    |> map_value("live_provider_eval")
    |> Map.get("status")
    |> Kernel.!=("passed")
  end

  defp kill_switch_active?(summary) do
    summary
    |> map_value("kill_switch")
    |> Map.get("active")
    |> Kernel.==(true)
  end

  defp maybe_trigger(codes, true, code), do: codes ++ [code]
  defp maybe_trigger(codes, _false, _code), do: codes

  defp recommendation([]), do: "ready"

  defp recommendation(trigger_codes) do
    if Enum.all?(trigger_codes, &MapSet.member?(@hold_only_codes, &1)) do
      "hold"
    else
      "rollback_recommended"
    end
  end

  defp map_value(map, key) do
    case Map.get(map, key) do
      value when is_map(value) -> value
      _other -> %{}
    end
  end

  defp min_observed_turns(opts, thresholds) do
    cond do
      Map.has_key?(thresholds, "min_default_turns") ->
        int_option(opts, :min_default_turns, int_value(thresholds["min_default_turns"], 10))

      true ->
        int_option(
          opts,
          :min_canary_turns,
          int_value(thresholds["min_canary_turns"], @default_min_canary_turns)
        )
    end
  end

  defp observed_turn_count(%{"default_turn_count" => value}), do: int_value(value, 0)
  defp observed_turn_count(%{"canary_turn_count" => value}), do: int_value(value, 0)
  defp observed_turn_count(_observation), do: 0

  defp insufficient_sample_code(%{"default_turn_count" => _value}),
    do: "insufficient_default_sample"

  defp insufficient_sample_code(_observation), do: "insufficient_canary_sample"

  defp int_option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} -> int_value(value, default)
      :error -> default
    end
  end

  defp int_option(%{} = opts, key, default),
    do: opts |> Map.get(key, Map.get(opts, to_string(key), default)) |> int_value(default)

  defp int_option(_opts, _key, default), do: default

  defp int_value(value, _default) when is_integer(value), do: value

  defp int_value(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> default
    end
  end

  defp int_value(_value, default), do: default
end
