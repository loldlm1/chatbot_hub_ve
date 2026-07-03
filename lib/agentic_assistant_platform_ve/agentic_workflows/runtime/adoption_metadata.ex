defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata do
  @moduledoc """
  Safe projection for Phase 67 workflow-runtime adoption decisions.

  The projection is intentionally narrow so it can be copied into audit events,
  attempt metadata, workflow-step metadata, and diagnostics without exposing
  prompts, messages, credentials, provider payloads, tool payloads, or internal
  database IDs.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  @safe_keys ~w(
    workflow_runtime_source
    workflow_key
    workflow_public_id
    workflow_version_public_id
    assignment_public_id
    environment
    rollout_scope
    gate_decision_public_id
    eval_run_public_id
    live_eval_run_public_id
    graph_hash
    sidecar_hash
    compiled_hash
    compiler_version
    adoption_decision
    canary_strategy
    canary_selection
    default_strategy
    default_selection
    observation_status
    rollback_recommendation
    blocked_reason
  )
  @max_value_length 240

  def project(attrs) when is_map(attrs) do
    attrs
    |> stringify_keys()
    |> Map.take(@safe_keys)
    |> sanitize_values()
    |> reject_empty()
    |> safe_or_minimal(attrs)
  end

  def project(_attrs), do: %{}

  def static(environment, rollout_scope, reason) do
    project(%{
      workflow_runtime_source: "static",
      environment: environment,
      rollout_scope: rollout_scope,
      adoption_decision: "static_runtime",
      blocked_reason: reason
    })
  end

  def blocked(base_metadata, reason) when is_map(base_metadata) do
    base_metadata
    |> Map.put("workflow_runtime_source", "assignment")
    |> Map.put("adoption_decision", "blocked")
    |> Map.put("blocked_reason", reason)
    |> project()
  end

  def selected(loaded, environment, rollout_scope, gate_summary) do
    project(%{
      workflow_runtime_source: "assignment",
      workflow_key: loaded.workflow.key,
      workflow_public_id: loaded.workflow.public_id,
      workflow_version_public_id: loaded.workflow_version.public_id,
      assignment_public_id: loaded.assignment.public_id,
      environment: environment,
      rollout_scope: rollout_scope,
      gate_decision_public_id: gate_summary["gate_decision_public_id"],
      eval_run_public_id: gate_summary["eval_run_public_id"],
      graph_hash: loaded.workflow_version.graph_hash,
      compiler_version: loaded.workflow_version.compiler_version,
      adoption_decision: "selected"
    })
  end

  def candidate(workflow_contract, environment, rollout_scope) do
    project(%{
      workflow_runtime_source: "assignment",
      workflow_key: workflow_contract,
      environment: environment,
      rollout_scope: rollout_scope,
      adoption_decision: "candidate"
    })
  end

  defp stringify_keys(map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp sanitize_values(map) do
    Map.new(map, fn {key, value} -> {key, sanitize_value(value)} end)
  end

  defp sanitize_value(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.slice(0, @max_value_length)
  end

  defp sanitize_value(value) when is_atom(value),
    do: value |> Atom.to_string() |> sanitize_value()

  defp sanitize_value(value) when is_integer(value) or is_boolean(value), do: value
  defp sanitize_value(nil), do: nil

  defp sanitize_value(values) when is_list(values) do
    values
    |> Enum.map(&sanitize_value/1)
    |> Enum.reject(&(&1 in [nil, "", [], %{}]))
    |> Enum.take(10)
  end

  defp sanitize_value(_value), do: nil

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end

  defp safe_or_minimal(metadata, original_attrs) do
    if ArtifactSafety.safe?(metadata) do
      metadata
    else
      %{
        "workflow_runtime_source" =>
          safe_source(
            original_attrs["workflow_runtime_source"] || original_attrs[:workflow_runtime_source]
          ),
        "adoption_decision" => "blocked",
        "blocked_reason" => "unsafe_metadata"
      }
    end
  end

  defp safe_source("assignment"), do: "assignment"
  defp safe_source(:assignment), do: "assignment"
  defp safe_source(_source), do: "static"
end
