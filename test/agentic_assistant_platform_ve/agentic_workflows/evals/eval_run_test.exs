defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRunTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun

  test "changeset accepts safe tenant eval run summaries" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)

    changeset =
      EvalRun.create_changeset(
        %EvalRun{},
        %{
          owner_scope_type: "tenant",
          tenant_id: runtime_scope.tenant_id,
          assistant_id: runtime_scope.assistant_id,
          agentic_workflow_id: workflow.id,
          agentic_workflow_version_id: version.id,
          assistant_surface: "storefront",
          environment: "development",
          rollout_scope: "default",
          suite_ref: "workflow_eval.planned_tool_answer.required_v1",
          suite_version: "required_v1",
          runner: "deterministic_shadow",
          runner_version: "phase_66",
          status: "completed",
          conclusion: "passed",
          required_case_count: 1,
          optional_case_count: 0,
          passed_case_count: 1,
          failed_case_count: 0,
          blocked_case_count: 0,
          skipped_case_count: 0,
          graph_hash: version.graph_hash,
          sidecar_hash: version.sidecar_hash,
          compiled_hash: version.compiled_hash,
          report_json: %{
            "suite_ref" => "workflow_eval.planned_tool_answer.required_v1",
            "conclusion" => "passed"
          },
          metadata: %{"source" => "phase_66_schema_test"}
        }
      )

    assert changeset.valid?
    assert get_change(changeset, :public_id) =~ ~r/^wfe_/
    assert ArtifactSafety.safe?(get_change(changeset, :report_json))
  end

  test "changeset accepts safe live provider readiness eval summaries" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)

    changeset =
      EvalRun.create_changeset(
        %EvalRun{},
        %{
          owner_scope_type: "tenant",
          tenant_id: runtime_scope.tenant_id,
          assistant_id: runtime_scope.assistant_id,
          agentic_workflow_id: workflow.id,
          agentic_workflow_version_id: version.id,
          assistant_surface: "storefront",
          environment: "staging",
          rollout_scope: "assignment_canary",
          suite_ref: "workflow_eval.planned_tool_answer.live_provider_readiness_v1",
          suite_version: "live_provider_readiness_v1",
          runner: "live_provider_readiness",
          runner_version: "phase_68",
          status: "completed",
          conclusion: "passed",
          required_case_count: 1,
          optional_case_count: 0,
          passed_case_count: 1,
          failed_case_count: 0,
          blocked_case_count: 0,
          skipped_case_count: 0,
          graph_hash: version.graph_hash,
          sidecar_hash: version.sidecar_hash,
          compiled_hash: version.compiled_hash,
          report_json: %{
            "suite_ref" => "workflow_eval.planned_tool_answer.live_provider_readiness_v1",
            "runner" => "live_provider_readiness",
            "conclusion" => "passed"
          },
          metadata: %{
            "source" => "phase_68_live_provider_readiness",
            "live_provider_required" => true
          }
        }
      )

    assert changeset.valid?
    assert ArtifactSafety.safe?(get_change(changeset, :metadata))
  end

  test "changeset rejects mixed owner scope and unsafe reports" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    changeset =
      EvalRun.create_changeset(
        %EvalRun{},
        %{
          owner_scope_type: "tenant",
          tenant_id: tenant.id,
          organization_id: organization.id,
          assistant_id: 1,
          agentic_workflow_id: 1,
          agentic_workflow_version_id: 1,
          assistant_surface: "storefront",
          environment: "development",
          rollout_scope: "default",
          suite_ref: "workflow_eval.planned_tool_answer.required_v1",
          suite_version: "required_v1",
          runner: "deterministic_shadow",
          runner_version: "phase_66",
          status: "completed",
          conclusion: "passed",
          required_case_count: 1,
          optional_case_count: 0,
          passed_case_count: 1,
          failed_case_count: 0,
          blocked_case_count: 0,
          skipped_case_count: 0,
          report_json: %{"provider_response" => "raw provider body"},
          metadata: %{}
        }
      )

    refute changeset.valid?
    assert %{organization_id: [_message], report_json: [_report_message]} = errors_on(changeset)
  end
end
