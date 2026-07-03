defmodule AgenticAssistantPlatformVe.Seeds.Phase68LiveEvalTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.Seeds

  test "verifies a bootstrapped canary assignment without running live attempts by default" do
    tenant = tenant_fixture()
    bootstrap_phase67_canary!(tenant)

    assert {:ok, %{phase68_live_eval: summary}} =
             Seeds.phase68_live_eval(tenant_public_id: tenant.public_id)

    assert summary.seed_contract == "phase68_live_provider_readiness_eval"
    assert summary.tenant_public_id == tenant.public_id
    assert summary.workflow_key == "planned_tool_answer"
    assert summary.assignment_public_id =~ "wfa_"
    assert summary.live_eval_status == "missing"
    assert is_nil(summary.live_eval_public_id)
    assert summary.live_eval_runner == "live_provider_readiness"
    assert summary.environment == "staging"
    assert summary.rollout_scope == "assignment_canary"
    refute inspect(summary) =~ "raw_prompt"
    refute inspect(summary) =~ "token_digest"
    assert Repo.aggregate(EvalRun, :count) == 1
  end

  test "runs live readiness eval only when explicitly requested" do
    tenant = tenant_fixture()
    bootstrap_phase67_canary!(tenant)

    assert {:ok, %{phase68_live_eval: first}} =
             Seeds.phase68_live_eval(
               tenant_public_id: tenant.public_id,
               run: true,
               max_cases: 1,
               case_runner: successful_case_runner()
             )

    assert first.live_eval_status == "created"
    assert first.live_eval_public_id =~ "wfe_"
    assert first.live_eval_conclusion == "passed"

    assert {:ok, %{phase68_live_eval: second}} =
             Seeds.phase68_live_eval(tenant_public_id: tenant.public_id)

    assert second.live_eval_status == "existing"
    assert second.live_eval_public_id == first.live_eval_public_id
    assert Repo.aggregate(EvalRun, :count) == 2
  end

  test "fails closed when assignment or environment is unsupported" do
    tenant = tenant_fixture()

    assert Seeds.phase68_live_eval(tenant_public_id: tenant.public_id) ==
             {:error, :workflow_not_found}

    bootstrap_phase67_canary!(tenant, activate: false)

    assert Seeds.phase68_live_eval(tenant_public_id: tenant.public_id) ==
             {:error, :assignment_not_found}

    assert Seeds.phase68_live_eval(
             tenant_public_id: tenant.public_id,
             environment: "production"
           ) == {:error, :unsupported_environment}
  end

  defp bootstrap_phase67_canary!(tenant, opts \\ []) do
    {:ok, %{phase67_workflow_bootstrap: summary}} =
      Seeds.phase67_workflow_bootstrap(
        tenant_public_id: tenant.public_id,
        rollout_scope: "assignment_canary",
        activate: Keyword.get(opts, :activate, true)
      )

    summary
  end

  defp successful_case_runner do
    fn task, _opts ->
      {:ok,
       %{
         status: "passed",
         terminal_status: task.expected_terminal_status,
         safe_result_json: %{
           "provider" => "mock",
           "model" => "test-model"
         }
       }}
    end
  end
end
