defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Report do
  @moduledoc """
  Builds safe workflow eval report JSON for durable gate evidence.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion

  def build(%{
        suite: %Suite{} = suite,
        workflow: %Workflow{} = workflow,
        version: %WorkflowVersion{} = version,
        owner_attrs: owner_attrs,
        assistant_id: assistant_id,
        assistant_surface: assistant_surface,
        environment: environment,
        rollout_scope: rollout_scope,
        case_results: case_results,
        counts: counts,
        generated_at: %DateTime{} = generated_at
      }) do
    report =
      %{
        "kind" => "agentic_workflow_eval_report",
        "generated_at" => DateTime.to_iso8601(generated_at),
        "owner" => owner_summary(owner_attrs),
        "assistant" => %{
          "id" => assistant_id,
          "surface" => assistant_surface,
          "environment" => environment,
          "rollout_scope" => rollout_scope
        },
        "workflow" => %{
          "public_id" => workflow.public_id,
          "key" => workflow.key,
          "version_public_id" => version.public_id,
          "version_number" => version.version_number
        },
        "suite" => Suite.summary(suite),
        "runner" => %{
          "name" => suite.runner,
          "version" => suite.runner_version
        },
        "candidate_hashes" => %{
          "graph_hash" => version.graph_hash,
          "sidecar_hash" => version.sidecar_hash,
          "compiled_hash" => version.compiled_hash
        },
        "counts" => stringify_keys(counts),
        "conclusion" => conclusion(counts),
        "cases" => Enum.map(case_results, &case_summary/1),
        "baseline" => %{"mode" => "thresholds_only"}
      }
      |> reject_empty()

    if ArtifactSafety.safe?(report), do: {:ok, report}, else: {:error, :unsafe_eval_report}
  end

  def hash(%{} = report) do
    report
    |> Jason.encode!()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp owner_summary(%{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    %{"scope_type" => "tenant", "tenant_id" => tenant_id}
  end

  defp owner_summary(%{owner_scope_type: "organization", organization_id: organization_id}) do
    %{"scope_type" => "organization", "organization_id" => organization_id}
  end

  defp owner_summary(owner_attrs) do
    %{"scope_type" => to_string(owner_attrs[:owner_scope_type] || "unknown")}
  end

  defp case_summary(attrs) when is_map(attrs) do
    %{
      "case_id" => attrs[:case_id],
      "case_ref" => attrs[:case_ref],
      "required" => attrs[:required],
      "category" => attrs[:category],
      "status" => attrs[:status],
      "reason_code" => attrs[:reason_code],
      "terminal_status" => attrs[:terminal_status],
      "terminal_node_id" => attrs[:terminal_node_id],
      "failure_labels" => attrs[:failure_labels],
      "budget_summary" => attrs[:budget_summary]
    }
    |> reject_empty()
  end

  defp conclusion(%{blocked_case_count: count}) when count > 0, do: "blocked"
  defp conclusion(%{failed_case_count: count}) when count > 0, do: "failed"
  defp conclusion(_counts), do: "passed"

  defp stringify_keys(%{} = map) do
    Map.new(map, fn {key, value} -> {to_string(key), value} end)
  end

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
