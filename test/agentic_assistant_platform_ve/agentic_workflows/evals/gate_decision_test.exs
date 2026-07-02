defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecisionTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision

  test "changeset accepts safe gate decisions" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)
    eval_run = eval_run_fixture(runtime_scope, workflow, version)

    changeset =
      GateDecision.create_changeset(
        %GateDecision{},
        %{
          owner_scope_type: "tenant",
          tenant_id: runtime_scope.tenant_id,
          assistant_id: runtime_scope.assistant_id,
          agentic_workflow_id: workflow.id,
          agentic_workflow_version_id: version.id,
          agentic_workflow_eval_run_id: eval_run.id,
          assistant_surface: "storefront",
          environment: "development",
          rollout_scope: "default",
          gate_policy_ref: "workflow_eval.required_activation_gate.phase_66_v1",
          gate_mode: "default_scope",
          status: "evaluated",
          decision: "passed",
          reason_codes: ["required_eval_passed"],
          stale: false,
          metadata: %{"suite_ref" => "workflow_eval.planned_tool_answer.required_v1"}
        }
      )

    assert changeset.valid?
    assert get_change(changeset, :public_id) =~ ~r/^wfg_/
    assert %DateTime{} = get_change(changeset, :decided_at)
    assert ArtifactSafety.safe?(get_change(changeset, :metadata))
  end

  test "changeset rejects invalid decisions and unsafe metadata" do
    changeset =
      GateDecision.create_changeset(
        %GateDecision{},
        %{
          owner_scope_type: "organization",
          organization_id: 1,
          assistant_id: 1,
          agentic_workflow_id: 1,
          agentic_workflow_version_id: 1,
          assistant_surface: "organization_catalog",
          environment: "development",
          rollout_scope: "default",
          gate_policy_ref: "workflow_eval.required_activation_gate.phase_66_v1",
          gate_mode: "default_scope",
          status: "evaluated",
          decision: "maybe",
          reason_codes: ["unsafe reason"],
          stale: false,
          metadata: %{"token" => "aapv_int_private_token"}
        }
      )

    refute changeset.valid?

    assert %{
             decision: [_decision_message],
             reason_codes: [_reason_message],
             metadata: [_metadata_message]
           } = errors_on(changeset)
  end
end
