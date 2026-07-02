defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.ReportTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Report
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry

  test "builds safe workflow eval reports" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    {:ok, suite} = SuiteRegistry.fetch("workflow_eval.planned_tool_answer.required_v1")

    case_attrs = [
      valid_eval_case_result_attrs(case_id: "fast_answer", status: "passed")
    ]

    assert {:ok, report} =
             Report.build(%{
               suite: suite,
               workflow: workflow,
               version: version,
               owner_attrs: %{
                 owner_scope_type: "tenant",
                 tenant_id: runtime_scope.tenant_id,
                 organization_id: nil
               },
               assistant_id: runtime_scope.assistant_id,
               assistant_surface: "storefront",
               environment: "development",
               rollout_scope: "default",
               case_results: case_attrs,
               counts: %{
                 required_case_count: 1,
                 optional_case_count: 0,
                 passed_case_count: 1,
                 failed_case_count: 0,
                 blocked_case_count: 0,
                 skipped_case_count: 0
               },
               generated_at: DateTime.utc_now(:second)
             })

    assert report["kind"] == "agentic_workflow_eval_report"
    assert report["conclusion"] == "passed"
    assert report["suite"]["ref"] == "workflow_eval.planned_tool_answer.required_v1"
    assert report["cases"] |> List.first() |> Map.fetch!("case_id") == "fast_answer"
    assert Report.hash(report) =~ ~r/^[a-f0-9]{64}$/
    assert ArtifactSafety.safe?(report)
    refute inspect(report) =~ "raw_prompt"
    refute inspect(report) =~ "provider_response"
    refute inspect(report) =~ "tool_result"
  end
end
