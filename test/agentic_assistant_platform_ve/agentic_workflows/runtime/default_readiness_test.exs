defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.DefaultReadinessTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.Audit

  test "verifies and seals default readiness with safe audit metadata" do
    %{runtime_scope: runtime_scope, workflow: workflow, version: version, assignment: assignment} =
      default_ready_fixture()

    assert {:ok, summary} =
             AgenticWorkflows.default_readiness_summary(runtime_scope, workflow, version)

    assert summary["readiness_status"] == "default_unsealed"
    assert summary["preflight_status"] == "ready"
    assert summary["readiness_seal"]["status"] == "missing"
    assert summary["runtime_default"] == "assignment_default"
    assert summary["runtime_source"] == "assignment_default"
    assert summary["assignment_public_id"] == assignment.public_id
    assert summary["deterministic_gate"]["status"] == "passed"
    assert summary["live_provider_eval"]["status"] == "passed"
    assert ArtifactSafety.safe?(summary)

    assert {:ok, sealed} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    assert sealed["readiness_status"] == "default_ready"
    assert sealed["readiness_seal"]["status"] == "sealed"
    assert ArtifactSafety.safe?(sealed)

    assert [event] =
             Audit.list_events(
               tenant_id: runtime_scope.tenant_id,
               action: "runtime.agentic_workflow.default_readiness"
             )

    assert event.target_type == "agentic_workflow_default_readiness"
    assert event.target_id == version.public_id
    assert event.metadata["readiness_status"] == "default_ready"
    assert event.metadata["assignment_public_id"] == assignment.public_id
    refute inspect(event.metadata) =~ "raw_prompt"

    assert {:ok, sealed_summary} =
             AgenticWorkflows.default_readiness_summary(runtime_scope, workflow, version)

    assert sealed_summary["readiness_status"] == "default_ready"
    assert sealed_summary["readiness_seal"]["status"] == "sealed"
  end

  test "blocks sealing when live eval hashes are stale" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _stale_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default",
        graph_hash: String.duplicate("b", 64)
      )

    assert {:ok, summary} =
             AgenticWorkflows.default_readiness_summary(runtime_scope, workflow, version)

    assert summary["readiness_status"] == "default_blocked"
    assert summary["preflight_status"] == "blocked"
    assert summary["blocked_reason"] == "stale_live_eval"
    assert summary["readiness_seal"]["status"] == "missing"

    assert {:error, {:default_not_ready, blocked}} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    assert blocked["blocked_reason"] == "stale_live_eval"
  end

  test "readiness seal is version and hash scoped" do
    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      default_ready_fixture()

    assert {:ok, sealed} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    assert sealed["readiness_status"] == "default_ready"

    next_version =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow,
        compiled_workflow_json:
          runtime_safe_compiled_workflow_fixture(%{
            "source_manifest" => %{
              "graph_hash" => String.duplicate("1", 64),
              "sidecar_hash" => String.duplicate("2", 64),
              "compiled_hash" => String.duplicate("3", 64)
            }
          })
      )

    _assignment =
      assignment_fixture(runtime_scope, next_version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, next_version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    assert {:ok, next_summary} =
             AgenticWorkflows.default_readiness_summary(runtime_scope, workflow, next_version)

    assert next_summary["preflight_status"] == "ready"
    assert next_summary["readiness_status"] == "default_unsealed"
    assert next_summary["readiness_seal"]["status"] == "missing"
    assert next_summary["workflow_version_public_id"] == next_version.public_id
  end

  test "active kill switch blocks default readiness preflight" do
    %{runtime_scope: runtime_scope, workflow: workflow, version: version} =
      default_ready_fixture()

    assert {:ok, _kill_switch} =
             AgenticWorkflows.set_activation_kill_switch(runtime_scope, "storefront", "staging",
               rollout_scope: "assignment_default",
               reason_code: "default_readiness_test"
             )

    assert {:ok, summary} =
             AgenticWorkflows.default_readiness_summary(runtime_scope, workflow, version)

    assert summary["readiness_status"] == "default_blocked"
    assert summary["preflight_status"] == "blocked"
    assert summary["blocked_reason"] == "killed"
    assert summary["kill_switch"]["active"] == true
  end

  defp default_ready_fixture do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    %{
      runtime_scope: runtime_scope,
      workflow: workflow,
      version: version,
      assignment: assignment,
      live_eval: live_eval
    }
  end
end
