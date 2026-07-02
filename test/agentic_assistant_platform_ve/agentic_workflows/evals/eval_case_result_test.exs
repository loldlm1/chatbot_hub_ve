defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalCaseResultTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalCaseResult

  test "changeset accepts safe per-case results" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)
    eval_run = eval_run_fixture(runtime_scope, workflow, version)

    changeset =
      EvalCaseResult.create_changeset(
        %EvalCaseResult{},
        valid_eval_case_result_attrs(agentic_workflow_eval_run_id: eval_run.id)
      )

    assert changeset.valid?
  end

  test "changeset rejects unsafe result artifacts and invalid failure labels" do
    changeset =
      EvalCaseResult.create_changeset(
        %EvalCaseResult{},
        valid_eval_case_result_attrs(
          agentic_workflow_eval_run_id: 1,
          failure_labels: ["raw prompt leaked"],
          safe_result_json: %{"tool_args" => %{"query" => "private"}}
        )
      )

    refute changeset.valid?

    assert %{failure_labels: [_label_message], safe_result_json: [_artifact_message]} =
             errors_on(changeset)
  end

  test "database constraint prevents duplicate case ids per run" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)
    eval_run = eval_run_fixture(runtime_scope, workflow, version)

    assert {:ok, _case_result} =
             eval_run
             |> then(
               &AgenticWorkflows.create_eval_case_result(
                 runtime_scope,
                 &1,
                 valid_eval_case_result_attrs(case_id: "fast_answer")
               )
             )

    assert {:error, changeset} =
             eval_run
             |> then(
               &AgenticWorkflows.create_eval_case_result(
                 runtime_scope,
                 &1,
                 valid_eval_case_result_attrs(case_id: "fast_answer")
               )
             )

    assert %{agentic_workflow_eval_run_id: [_message]} = errors_on(changeset)
  end
end
