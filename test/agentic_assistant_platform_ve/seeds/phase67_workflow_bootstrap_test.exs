defmodule AgenticAssistantPlatformVe.Seeds.Phase67WorkflowBootstrapTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Seeds

  test "creates a valid workflow version, eval evidence, and gate without activating by default" do
    tenant = tenant_fixture()

    assert {:ok, %{phase67_workflow_bootstrap: first}} =
             Seeds.phase67_workflow_bootstrap(tenant_public_id: tenant.public_id)

    assert first.seed_contract == "phase67_planned_tool_answer_workflow_bootstrap"
    assert first.tenant_public_id == tenant.public_id
    assert first.workflow_key == "planned_tool_answer"
    assert first.workflow_status == "created"
    assert first.workflow_version_status == "created"
    assert first.eval_run_status == "created"
    assert first.gate_decision_status == "created"
    assert first.gate_decision == "passed"
    assert first.assignment_status == "not_activated"
    assert is_nil(first.assignment_public_id)
    assert first.environment == "staging"
    assert first.rollout_scope == "assignment_live"
    assert first.graph_hash =~ ~r/^[a-f0-9]{64}$/
    assert first.compiled_hash =~ ~r/^[a-f0-9]{64}$/
    refute inspect(first) =~ "raw_token"

    assert Repo.aggregate(Workflow, :count) == 1
    assert Repo.aggregate(WorkflowVersion, :count) == 1
    assert Repo.aggregate(EvalRun, :count) == 1
    assert Repo.aggregate(GateDecision, :count) == 1
    assert Repo.aggregate(Assignment, :count) == 0

    gate_decision = Repo.get_by!(GateDecision, public_id: first.gate_decision_public_id)
    assert gate_decision.assistant_surface == "storefront"
    assert gate_decision.environment == "staging"
    assert gate_decision.rollout_scope == "assignment_live"

    assert {:ok, %{phase67_workflow_bootstrap: second}} =
             Seeds.phase67_workflow_bootstrap(tenant_public_id: tenant.public_id)

    assert second.workflow_public_id == first.workflow_public_id
    assert second.workflow_version_public_id == first.workflow_version_public_id
    assert second.eval_run_public_id == first.eval_run_public_id
    assert second.gate_decision_public_id == first.gate_decision_public_id
    assert second.workflow_status == "existing"
    assert second.workflow_version_status == "existing"
    assert second.eval_run_status == "existing"
    assert second.gate_decision_status == "existing"
    assert second.assignment_status == "not_activated"

    assert Repo.aggregate(Workflow, :count) == 1
    assert Repo.aggregate(WorkflowVersion, :count) == 1
    assert Repo.aggregate(EvalRun, :count) == 1
    assert Repo.aggregate(GateDecision, :count) == 1
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "activates only when explicitly requested and reuses the active assignment" do
    tenant = tenant_fixture()

    assert {:ok, %{phase67_workflow_bootstrap: first}} =
             Seeds.phase67_workflow_bootstrap(tenant_public_id: tenant.public_id, activate: true)

    assert first.assignment_status == "activated"
    assert String.starts_with?(first.assignment_public_id, "wfa_")
    assert Repo.aggregate(Assignment, :count) == 1

    assert {:ok, %{phase67_workflow_bootstrap: second}} =
             Seeds.phase67_workflow_bootstrap(tenant_public_id: tenant.public_id, activate: true)

    assert second.assignment_status == "existing"
    assert second.assignment_public_id == first.assignment_public_id
    assert second.workflow_version_public_id == first.workflow_version_public_id
    assert Repo.aggregate(Assignment, :count) == 1
  end

  test "supports the Phase 69 assignment_default rollout scope" do
    tenant = tenant_fixture()

    assert {:ok, %{phase67_workflow_bootstrap: summary}} =
             Seeds.phase67_workflow_bootstrap(
               tenant_public_id: tenant.public_id,
               rollout_scope: "assignment_default",
               activate: true
             )

    assert summary.environment == "staging"
    assert summary.rollout_scope == "assignment_default"
    assert summary.assignment_status == "activated"
    assert String.starts_with?(summary.assignment_public_id, "wfa_")

    gate_decision = Repo.get_by!(GateDecision, public_id: summary.gate_decision_public_id)
    assert gate_decision.rollout_scope == "assignment_default"
  end

  test "verify-only fails closed when the template has not been bootstrapped" do
    tenant = tenant_fixture()

    assert Seeds.phase67_workflow_bootstrap(
             tenant_public_id: tenant.public_id,
             verify_only: true
           ) == {:error, :workflow_not_found}

    assert Repo.aggregate(Workflow, :count) == 0
    assert Repo.aggregate(WorkflowVersion, :count) == 0
    assert Repo.aggregate(EvalRun, :count) == 0
    assert Repo.aggregate(GateDecision, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "activation is blocked by the scoped kill switch" do
    tenant = tenant_fixture()
    assert {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)

    assert {:ok, %{phase67_workflow_bootstrap: _summary}} =
             Seeds.phase67_workflow_bootstrap(tenant_public_id: tenant.public_id)

    assert {:ok, _kill_switch} =
             AgenticWorkflows.set_activation_kill_switch(runtime_scope, "storefront", "staging",
               rollout_scope: "assignment_live",
               reason_code: "phase67_test_block"
             )

    assert {:error, {:activation_gate_failed, projection}} =
             Seeds.phase67_workflow_bootstrap(
               tenant_public_id: tenant.public_id,
               activate: true
             )

    assert projection["decision"] == "blocked_by_kill_switch"
    assert Repo.aggregate(Assignment, :count) == 0
  end

  test "rejects missing and unknown tenant public IDs" do
    assert Seeds.phase67_workflow_bootstrap([]) == {:error, :tenant_public_id_required}

    assert Seeds.phase67_workflow_bootstrap(tenant_public_id: "ten_missing") ==
             {:error, :tenant_not_found}
  end

  test "refuses production environment" do
    tenant = tenant_fixture()

    assert Seeds.phase67_workflow_bootstrap(
             tenant_public_id: tenant.public_id,
             environment: "production",
             activate: true
           ) == {:error, :unsupported_environment}

    assert Repo.aggregate(Workflow, :count) == 0
    assert Repo.aggregate(WorkflowVersion, :count) == 0
    assert Repo.aggregate(EvalRun, :count) == 0
    assert Repo.aggregate(GateDecision, :count) == 0
    assert Repo.aggregate(Assignment, :count) == 0
  end
end
