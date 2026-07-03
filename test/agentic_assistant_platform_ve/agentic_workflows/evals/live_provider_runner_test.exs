defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.LiveProviderRunnerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun

  @live_suite_ref "workflow_eval.planned_tool_answer.live_provider_readiness_v1"

  test "requires explicit live provider enablement" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:error, :live_provider_not_enabled} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               @live_suite_ref,
               assistant_surface: "storefront",
               environment: "staging",
               rollout_scope: "assignment_canary",
               case_runner: successful_case_runner()
             )
  end

  test "runs live provider readiness suite through injected safe case runner" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, %EvalRun{} = eval_run} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               @live_suite_ref,
               assistant_surface: "storefront",
               environment: "staging",
               rollout_scope: "assignment_canary",
               allow_live_provider?: true,
               case_runner: successful_case_runner(),
               max_cases: 2
             )

    assert eval_run.status == "completed"
    assert eval_run.conclusion == "passed"
    assert eval_run.suite_ref == @live_suite_ref
    assert eval_run.suite_version == "live_provider_readiness_v1"
    assert eval_run.runner == "live_provider_readiness"
    assert eval_run.runner_version == "phase_68"
    assert eval_run.required_case_count == 2
    assert eval_run.passed_case_count == 2
    assert eval_run.failed_case_count == 0
    assert eval_run.blocked_case_count == 0
    assert eval_run.environment == "staging"
    assert eval_run.rollout_scope == "assignment_canary"
    assert eval_run.report_hash =~ ~r/^[a-f0-9]{64}$/
    assert eval_run.report_json["suite"]["ref"] == @live_suite_ref
    assert eval_run.report_json["runner"]["name"] == "live_provider_readiness"
    assert eval_run.metadata["live_provider_required"] == true
    assert length(eval_run.case_results) == 2
    assert Enum.all?(eval_run.case_results, &(&1.status == "passed"))
    assert ArtifactSafety.safe?(eval_run.report_json)
    refute inspect(eval_run.report_json) =~ "raw_prompt"
    refute inspect(eval_run.report_json) =~ "provider_response"
    refute inspect(eval_run.report_json) =~ "tool_result"
    refute inspect(eval_run.case_results) =~ "raw_prompt"
    refute inspect(eval_run.case_results) =~ "provider_response"
  end

  test "blocks unsafe live provider case metadata before persistence" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    unsafe_runner = fn _task, _opts ->
      {:ok,
       %{
         status: "passed",
         terminal_status: "respond",
         safe_result_json: %{"provider_response" => "raw provider body"}
       }}
    end

    assert {:error, :unsafe_live_eval_case_result} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               @live_suite_ref,
               assistant_surface: "storefront",
               environment: "staging",
               rollout_scope: "assignment_canary",
               allow_live_provider?: true,
               case_runner: unsafe_runner
             )
  end

  test "refuses organization and non-staging targets" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(organization, workflow)

    assert {:error, :unsupported_owner_scope} =
             AgenticWorkflows.run_eval_suite(
               runtime_scope,
               workflow,
               version,
               @live_suite_ref,
               allow_live_provider?: true,
               case_runner: successful_case_runner()
             )

    tenant_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(tenant_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(tenant_scope, workflow)

    assert {:error, :unsupported_environment} =
             AgenticWorkflows.run_eval_suite(
               tenant_scope,
               workflow,
               version,
               @live_suite_ref,
               assistant_surface: "storefront",
               environment: "production",
               rollout_scope: "assignment_canary",
               allow_live_provider?: true,
               case_runner: successful_case_runner()
             )
  end

  defp successful_case_runner do
    fn task, _opts ->
      {:ok,
       %{
         status: "passed",
         reason_code: "live_provider_case_passed",
         terminal_status: task.expected_terminal_status,
         selected_node_count: 1,
         selected_edge_count: 1,
         trace_event_count: 2,
         budget_summary: %{
           "input_tokens" => 12,
           "output_tokens" => 8,
           "total_tokens" => 20,
           "latency_ms" => 100
         },
         safe_result_json: %{
           "provider" => "mock",
           "model" => "test-model"
         }
       }}
    end
  end
end
