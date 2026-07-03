defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RunnerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun

  test "context lists required eval suites for active valid versions" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    suites = AgenticWorkflows.eval_suites_for_version(runtime_scope, workflow, version)

    assert deterministic =
             Enum.find(suites, &(&1["ref"] == "workflow_eval.planned_tool_answer.required_v1"))

    assert deterministic["runner"] == "deterministic_shadow"

    assert live =
             Enum.find(
               suites,
               &(&1["ref"] == "workflow_eval.planned_tool_answer.live_provider_readiness_v1")
             )

    assert live["runner"] == "live_provider_readiness"
  end

  test "runs deterministic suite and persists safe eval report plus case results" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, %EvalRun{} = eval_run} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               "workflow_eval.planned_tool_answer.required_v1"
             )

    assert eval_run.status == "completed"
    assert eval_run.conclusion == "passed"
    assert eval_run.required_case_count == 6
    assert eval_run.passed_case_count == 6
    assert eval_run.failed_case_count == 0
    assert eval_run.report_hash =~ ~r/^[a-f0-9]{64}$/
    assert eval_run.report_json["conclusion"] == "passed"
    assert length(eval_run.case_results) == 6
    assert Enum.all?(eval_run.case_results, &(&1.status == "passed"))
    assert ArtifactSafety.safe?(eval_run.report_json)
    refute inspect(eval_run.report_json) =~ "raw_prompt"
    refute inspect(eval_run.report_json) =~ "tool_args"

    assert AgenticWorkflows.latest_eval_run(runtime_scope, workflow, version).id == eval_run.id
  end

  test "runner supports organization owner scope" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(organization, workflow)

    assert {:ok, eval_run} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               "workflow_eval.planned_tool_answer.required_v1",
               allowed_tenant_count: 3
             )

    assert eval_run.owner_scope_type == "organization"
    assert eval_run.organization_id == organization.id
    assert eval_run.assistant_surface == "organization_catalog"
    assert eval_run.conclusion == "passed"
  end

  test "unknown suites and cross-owner calls fail closed" do
    runtime_scope = tenant_runtime_scope_fixture()
    other_runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:error, :unknown_eval_suite_ref} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               "workflow_eval.unknown"
             )

    assert {:error, :not_found} =
             AgenticWorkflows.run_eval_suite(
               other_runtime_scope,
               workflow,
               version,
               "workflow_eval.planned_tool_answer.required_v1"
             )
  end
end
