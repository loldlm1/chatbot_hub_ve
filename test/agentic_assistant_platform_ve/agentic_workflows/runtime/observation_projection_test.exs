defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.ObservationProjectionTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Tenants

  test "builds a safe observed summary from tenant canary runtime records" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    record_canary_turn(scope, assignment, version, "one")
    record_canary_turn(scope, assignment, version, "two")

    assert {:ok, summary} =
             AgenticWorkflows.canary_observation_summary(runtime_scope, workflow, version,
               min_canary_turns: 2
             )

    assert summary["runtime_default"] == "static_default"
    assert summary["runtime_source"] == "assignment_canary"
    assert summary["assignment_public_id"] == assignment.public_id
    assert summary["deterministic_gate"]["status"] == "passed"
    assert summary["live_provider_eval"]["status"] == "passed"
    assert summary["live_provider_eval"]["eval_run_public_id"] == live_eval.public_id
    assert summary["counts"]["canary_turn_count"] == 2
    assert summary["counts"]["workflow_step_count"] == 2
    assert summary["observation"]["status"] == "assignment_observed"
    assert summary["rollback_review"]["recommendation"] == "ready"
    assert ArtifactSafety.safe?(summary)
    refute inspect(summary) =~ "raw_prompt"
  end

  test "projects unsafe runtime metadata as counts and rollback trigger codes only" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    record_canary_turn(scope, assignment, version, "unsafe", %{
      "raw_prompt" => "private prompt with aapv_wgt_secret"
    })

    assert {:ok, summary} =
             AgenticWorkflows.canary_observation_summary(runtime_scope, workflow, version,
               min_canary_turns: 1
             )

    assert summary["counts"]["unsafe_runtime_metadata_count"] == 1
    assert summary["observation"]["status"] == "assignment_blocked"
    assert summary["rollback_review"]["recommendation"] == "rollback_recommended"
    assert "unsafe_runtime_metadata" in summary["rollback_review"]["trigger_codes"]
    assert ArtifactSafety.safe?(summary)
    refute inspect(summary) =~ "private prompt"
    refute inspect(summary) =~ "aapv_wgt_secret"
  end

  test "builds a safe default observation summary from assignment_default records" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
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

    record_assignment_turn(scope, assignment, version, "default-one", "assignment_default")
    record_assignment_turn(scope, assignment, version, "default-two", "assignment_default")

    assert {:ok, summary} =
             AgenticWorkflows.default_observation_summary(runtime_scope, workflow, version,
               min_default_turns: 2
             )

    assert summary["runtime_default"] == "assignment_default"
    assert summary["runtime_source"] == "assignment_default"
    assert summary["assignment_public_id"] == assignment.public_id
    assert summary["live_provider_eval"]["eval_run_public_id"] == live_eval.public_id
    assert summary["counts"]["default_turn_count"] == 2
    assert summary["counts"]["canary_turn_count"] == 0
    assert summary["observation"]["default_turn_count"] == 2
    assert summary["observation"]["min_default_turns"] == 2
    assert summary["observation"]["status"] == "assignment_observed"
    assert summary["rollback_review"]["recommendation"] == "ready"
    assert ArtifactSafety.safe?(summary)
    refute inspect(summary) =~ "raw_prompt"
  end

  test "keeps recovered failed LLM attempts visible without triggering provider rollback" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    record_assignment_turn(scope, assignment, version, "default-one", "assignment_default")

    for suffix <- ~w(retry-one retry-two retry-three) do
      record_assignment_attempt(
        scope,
        assignment,
        version,
        suffix,
        "assignment_default",
        "failed"
      )
    end

    assert {:ok, summary} =
             AgenticWorkflows.default_observation_summary(runtime_scope, workflow, version,
               min_default_turns: 1
             )

    assert summary["counts"]["failed_llm_attempt_count"] == 3
    assert summary["counts"]["provider_error_count"] == 0
    assert summary["rollback_review"]["recommendation"] == "ready"
    refute "provider_error_threshold_exceeded" in summary["rollback_review"]["trigger_codes"]
  end

  test "triggers provider rollback from terminal failed workflow steps" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    for suffix <- ~w(failed-one failed-two failed-three) do
      record_assignment_turn(
        scope,
        assignment,
        version,
        suffix,
        "assignment_default",
        %{},
        "failed"
      )
    end

    assert {:ok, summary} =
             AgenticWorkflows.default_observation_summary(runtime_scope, workflow, version,
               min_default_turns: 3
             )

    assert summary["counts"]["provider_error_count"] == 3
    assert summary["rollback_review"]["recommendation"] == "rollback_recommended"
    assert "provider_error_threshold_exceeded" in summary["rollback_review"]["trigger_codes"]
  end

  test "rejects unsupported organization observation scope during phase 68" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization)
    version = runtime_safe_workflow_version_fixture(organization, workflow)

    assert {:error, :unsupported_scope} =
             AgenticWorkflows.canary_observation_summary(runtime_scope, workflow, version)
  end

  defp record_canary_turn(scope, assignment, version, suffix, extra_metadata \\ %{}) do
    record_assignment_turn(
      scope,
      assignment,
      version,
      suffix,
      "assignment_canary",
      extra_metadata
    )
  end

  defp record_assignment_turn(
         scope,
         assignment,
         version,
         suffix,
         rollout_scope,
         extra_metadata \\ %{},
         status \\ "succeeded"
       ) do
    session = chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Observation #{suffix}",
        client_turn_id: "phase68_observation_#{suffix}",
        enqueue?: false
      )

    metadata =
      %{
        "workflow_runtime_source" => "assignment",
        "workflow_public_id" => assignment.workflow.public_id,
        "workflow_version_public_id" => version.public_id,
        "assignment_public_id" => assignment.public_id,
        "environment" => "staging",
        "rollout_scope" => rollout_scope,
        "adoption_decision" => "selected"
      }
      |> Map.merge(Map.new(extra_metadata))

    %WorkflowStep{}
    |> WorkflowStep.create_changeset(%{
      scope_type: "tenant",
      tenant_id: scope.tenant_id,
      chat_turn_id: turn.id,
      step_index: 1,
      stage: "planner",
      status: status,
      metadata: metadata
    })
    |> Repo.insert!()
  end

  defp record_assignment_attempt(scope, assignment, version, suffix, rollout_scope, status) do
    session = chat_session_fixture(scope)

    metadata = assignment_metadata(assignment, version, rollout_scope)

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        provider: "openrouter",
        model: "test-model",
        status: status,
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "phase70-observation-attempt-#{suffix}"),
        input_message_count: 1,
        metadata: metadata
      })

    attempt
  end

  defp assignment_metadata(assignment, version, rollout_scope) do
    %{
      "workflow_runtime_source" => "assignment",
      "workflow_public_id" => assignment.workflow.public_id,
      "workflow_version_public_id" => version.public_id,
      "assignment_public_id" => assignment.public_id,
      "environment" => "staging",
      "rollout_scope" => rollout_scope,
      "adoption_decision" => "selected"
    }
  end
end
