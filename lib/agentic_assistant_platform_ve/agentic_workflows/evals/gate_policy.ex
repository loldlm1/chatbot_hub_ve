defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy do
  @moduledoc """
  Normalizes Phase 66 activation gate policy from immutable workflow versions.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  @gate_policy_ref "workflow_eval.required_activation_gate.phase_66_v1"
  @allowed_gate_modes ~w(default_scope metadata_only)

  @enforce_keys [
    :ref,
    :required_before_activation,
    :suite_ref,
    :suite_version,
    :runner,
    :runner_version,
    :baseline_strategy,
    :failure_policy,
    :rollback_policy,
    :stale_report_policy,
    :gate_mode
  ]
  defstruct [
    :ref,
    :required_before_activation,
    :suite_ref,
    :suite_version,
    :runner,
    :runner_version,
    :baseline_strategy,
    :failure_policy,
    :rollback_policy,
    :stale_report_policy,
    :gate_mode
  ]

  def normalize(%WorkflowVersion{} = version) do
    version.compiled_workflow_json
    |> safe_map()
    |> Map.get("eval_gate_policy")
    |> normalize_policy()
  end

  def normalize(_version), do: {:error, :not_found}

  def to_safe_map(%__MODULE__{} = policy) do
    %{
      "ref" => policy.ref,
      "required_before_activation" => policy.required_before_activation,
      "suite_ref" => policy.suite_ref,
      "suite_version" => policy.suite_version,
      "runner" => policy.runner,
      "runner_version" => policy.runner_version,
      "baseline_strategy" => policy.baseline_strategy,
      "failure_policy" => policy.failure_policy,
      "rollback_policy" => policy.rollback_policy,
      "stale_report_policy" => policy.stale_report_policy,
      "gate_mode" => policy.gate_mode
    }
  end

  defp normalize_policy(%{} = attrs) do
    with :ok <- ensure_safe(attrs),
         :ok <- ensure_required(attrs),
         {:ok, suite} <- SuiteRegistry.fetch(attrs["suite_ref"]),
         :ok <- ensure_runner(attrs["runner"]),
         :ok <- ensure_supported_values(attrs) do
      policy = %__MODULE__{
        ref: @gate_policy_ref,
        required_before_activation: true,
        suite_ref: suite.ref,
        suite_version: suite.version,
        runner: attrs["runner"],
        runner_version: suite.runner_version,
        baseline_strategy: attrs["baseline_strategy"],
        failure_policy: attrs["failure_policy"],
        rollback_policy: attrs["rollback_policy"],
        stale_report_policy: attrs["stale_report_policy"],
        gate_mode: get_in(attrs, ["rollout_gate", "mode"]) || "default_scope"
      }

      if ArtifactSafety.safe?(to_safe_map(policy)) do
        {:ok, policy}
      else
        {:error, :unsafe_eval_gate_policy}
      end
    end
  end

  defp normalize_policy(_attrs), do: {:error, :missing_required_eval_gate}

  defp ensure_safe(attrs) do
    cond do
      not ArtifactSafety.safe?(attrs) ->
        {:error, :unsafe_eval_gate_policy}

      not ArtifactSafety.safe?(safe_map(attrs["rollout_gate"])) ->
        {:error, :unsafe_rollout_gate_metadata}

      not ArtifactSafety.safe?(safe_map(attrs["kill_switch"])) ->
        {:error, :unsafe_kill_switch_metadata}

      true ->
        :ok
    end
  end

  defp ensure_required(%{"required_before_activation" => true}), do: :ok
  defp ensure_required(_attrs), do: {:error, :missing_required_eval_gate}

  defp ensure_runner(runner) do
    if SuiteRegistry.supported_runner?(runner), do: :ok, else: {:error, :unsupported_eval_runner}
  end

  defp ensure_supported_values(attrs) do
    cond do
      attrs["minimum_scope"] != "golden_tasks_for_owner_surface" ->
        {:error, :invalid_eval_gate_policy}

      attrs["baseline_strategy"] != "active_assignment_or_thresholds" ->
        {:error, :unsupported_eval_baseline_strategy}

      attrs["failure_policy"] != "block_activation" ->
        {:error, :unsupported_eval_failure_policy}

      attrs["rollback_policy"] != "prior_known_good_only" ->
        {:error, :unsupported_eval_rollback_policy}

      attrs["stale_report_policy"] != "block_activation" ->
        {:error, :unsupported_eval_stale_report_policy}

      get_in(attrs, ["rollout_gate", "mode"]) not in @allowed_gate_modes ->
        {:error, :unsupported_rollout_gate_mode}

      true ->
        :ok
    end
  end

  defp safe_map(%{} = map), do: map
  defp safe_map(_value), do: %{}
end
