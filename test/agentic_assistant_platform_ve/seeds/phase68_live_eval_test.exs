defmodule AgenticAssistantPlatformVe.Seeds.Phase68LiveEvalTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.Seeds

  setup :verify_on_exit!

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

  test "falls back to the default live case runner when case_runner is nil" do
    tenant = tenant_fixture()
    bootstrap_phase67_canary!(tenant)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_runtime_source"] == "assignment"
      assert request.metadata["rollout_scope"] == "assignment_canary"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "", "Hola, dime que necesitas y te ayudo."),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    assert {:ok, %{phase68_live_eval: summary}} =
             Seeds.phase68_live_eval(
               tenant_public_id: tenant.public_id,
               run: true,
               max_cases: 1,
               case_runner: nil,
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 workflow_contract: "planned_tool_answer",
                 use_embeddings: false
               ]
             )

    assert summary.live_eval_status == "created"
    assert summary.live_eval_public_id =~ "wfe_"
    assert summary.live_eval_conclusion == "passed"

    eval_run =
      summary.live_eval_public_id
      |> then(&Repo.get_by!(EvalRun, public_id: &1))
      |> Repo.preload(:case_results)

    assert [%{status: "passed", reason_code: "live_provider_turn_completed"}] =
             eval_run.case_results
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

  defp planner_content(turn_action, catalog_intent, normalized_query, answer_text) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => catalog_intent,
      "normalized_query" => normalized_query,
      "answer_text" => answer_text,
      "tool_objective" => "",
      "evidence_gap" => "none"
    })
  end
end
