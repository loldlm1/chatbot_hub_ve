defmodule AgenticAssistantPlatformVe.Chat.AssignmentBackedRuntimeIntegrationTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Tenants

  @config_key :agentic_workflow_runtime_adoption

  setup :verify_on_exit!

  setup do
    old_config = Application.get_env(:agentic_assistant_platform_ve, @config_key)

    on_exit(fn ->
      if is_nil(old_config) do
        Application.delete_env(:agentic_assistant_platform_ve, @config_key)
      else
        Application.put_env(:agentic_assistant_platform_ve, @config_key, old_config)
      end
    end)

    :ok
  end

  test "eligible storefront widget turn runs through the assignment-backed planned workflow" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    enable_runtime_adoption(runtime_scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "phase67_assignment_runtime_selected",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["workflow_runtime_source"] == "assignment"
      assert request.metadata["workflow_key"] == "planned_tool_answer"
      assert request.metadata["workflow_public_id"] == workflow.public_id
      assert request.metadata["workflow_version_public_id"] == version.public_id
      assert request.metadata["assignment_public_id"] == assignment.public_id
      assert request.metadata["environment"] == "staging"
      assert request.metadata["rollout_scope"] == "assignment_live"
      assert request.metadata["adoption_decision"] == "selected"
      assert request.metadata["live_eval_run_public_id"] == live_eval.public_id
      assert request.metadata["gate_decision_public_id"] =~ "wfg_"
      refute inspect(request.metadata) =~ "raw_prompt"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "", "Hola, dime que necesitas y te ayudo."),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 workflow_contract: "planned_tool_answer",
                 use_embeddings: false
               ]
             )

    assert completed_turn.status == "completed"

    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "succeeded"
    assert attempt.metadata["workflow_runtime_source"] == "assignment"
    assert attempt.metadata["workflow_version_public_id"] == version.public_id
    assert attempt.metadata["assignment_public_id"] == assignment.public_id
    assert attempt.metadata["adoption_decision"] == "selected"
    assert attempt.metadata["live_eval_run_public_id"] == live_eval.public_id
    refute inspect(attempt.metadata) =~ "raw_prompt"

    assert [planner_step, answer_step] = Chat.list_workflow_steps(scope, completed_turn)
    assert planner_step.metadata["workflow_runtime_source"] == "assignment"
    assert planner_step.metadata["workflow_version_public_id"] == version.public_id
    assert planner_step.metadata["assignment_public_id"] == assignment.public_id
    assert planner_step.metadata["live_eval_run_public_id"] == live_eval.public_id
    assert answer_step.metadata["workflow_runtime_source"] == "assignment"
    assert answer_step.metadata["assignment_public_id"] == assignment.public_id
    assert answer_step.metadata["live_eval_run_public_id"] == live_eval.public_id
    refute inspect(planner_step.metadata) =~ "raw_prompt"

    [event] =
      Audit.list_events(
        tenant_id: scope.tenant_id,
        action: "runtime.agentic_workflow.adoption"
      )

    assert event.metadata["adoption_decision"] == "selected"
    assert event.metadata["assignment_public_id"] == assignment.public_id
    assert event.metadata["workflow_version_public_id"] == version.public_id
    refute Map.has_key?(event.metadata, "agentic_workflow_id")
    refute Map.has_key?(event.metadata, "agentic_workflow_version_id")
  end

  test "default-enabled storefront message runs through assignment_default" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)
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

    assert {:ok, _summary} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    enable_default_runtime_adoption(runtime_scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["workflow_runtime_source"] == "assignment"
      assert request.metadata["workflow_key"] == "planned_tool_answer"
      assert request.metadata["workflow_version_public_id"] == version.public_id
      assert request.metadata["assignment_public_id"] == assignment.public_id
      assert request.metadata["environment"] == "staging"
      assert request.metadata["rollout_scope"] == "assignment_default"
      assert request.metadata["default_strategy"] == "allowlist"
      assert request.metadata["default_selection"] == "selected"
      assert request.metadata["live_eval_run_public_id"] == live_eval.public_id
      refute inspect(request.metadata) =~ "raw_prompt"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "", "Hola, dime que necesitas y te ayudo."),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 workflow_contract: "planned_tool_answer",
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "Hola"

    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "succeeded"
    assert attempt.metadata["workflow_runtime_source"] == "assignment"
    assert attempt.metadata["rollout_scope"] == "assignment_default"
    assert attempt.metadata["default_strategy"] == "allowlist"
    assert attempt.metadata["default_selection"] == "selected"
    assert attempt.metadata["assignment_public_id"] == assignment.public_id
    assert attempt.metadata["live_eval_run_public_id"] == live_eval.public_id
  end

  test "default-enabled non-allowlisted tenant remains on static runtime before retirement" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    allowlisted_scope = tenant_runtime_scope_fixture()
    session = chat_session_fixture(scope)

    enable_default_runtime_adoption(allowlisted_scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      refute Map.has_key?(request.metadata, "workflow_runtime_source")
      refute Map.has_key?(request.metadata, "assignment_public_id")
      refute Map.has_key?(request.metadata, "rollout_scope")

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "", "Hola, dime que necesitas y te ayudo."),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 workflow_contract: "planned_tool_answer",
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "Hola"
    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "succeeded"
    refute Map.has_key?(attempt.metadata, "workflow_runtime_source")
    refute Map.has_key?(attempt.metadata, "assignment_public_id")
    refute Map.has_key?(attempt.metadata, "rollout_scope")
    assert runtime_scope.tenant_public_id != allowlisted_scope.tenant_public_id
  end

  test "selected default traffic fails closed before provider calls when assignment is missing" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)

    enable_default_runtime_adoption(runtime_scope)

    assert {:error, %{attempts: [], reason: %Error{} = error}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :provider_unavailable
    assert error.metadata["runtime_failure"] == "missing_assignment"

    runtime_metadata = error.metadata["agentic_workflow_runtime"]
    assert runtime_metadata["workflow_runtime_source"] == "assignment"
    assert runtime_metadata["rollout_scope"] == "assignment_default"
    assert runtime_metadata["blocked_reason"] == "missing_assignment"
    assert runtime_metadata["default_strategy"] == "allowlist"
    assert runtime_metadata["default_selection"] == "selected"

    assert Attempts.list_for_session(scope, session) == []
  end

  test "selected default traffic fails closed before provider calls when readiness is missing" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    enable_default_runtime_adoption(runtime_scope)

    assert {:error, %{attempts: [], reason: %Error{} = error}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :provider_unavailable
    assert error.metadata["runtime_failure"] == "missing_default_readiness"

    runtime_metadata = error.metadata["agentic_workflow_runtime"]
    assert runtime_metadata["rollout_scope"] == "assignment_default"
    assert runtime_metadata["blocked_reason"] == "missing_default_readiness"
    assert runtime_metadata["default_selection"] == "selected"
    assert Attempts.list_for_session(scope, session) == []
  end

  test "selected default traffic fails closed before provider calls when assignment is disabled" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    assert {:ok, _summary} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    assert {:ok, _disabled_assignment} =
             AgenticWorkflows.disable_active_assignment(runtime_scope, "storefront", "staging",
               rollout_scope: "assignment_default"
             )

    enable_default_runtime_adoption(runtime_scope)

    assert {:error, %{attempts: [], reason: %Error{} = error}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :provider_unavailable
    assert error.metadata["runtime_failure"] == "missing_assignment"

    runtime_metadata = error.metadata["agentic_workflow_runtime"]
    assert runtime_metadata["rollout_scope"] == "assignment_default"
    assert runtime_metadata["blocked_reason"] == "missing_assignment"
    assert runtime_metadata["default_selection"] == "selected"
    assert Attempts.list_for_session(scope, session) == []
  end

  test "selected default traffic fails closed before provider calls when live eval is stale" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _stale_live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default",
        graph_hash: String.duplicate("a", 64)
      )

    enable_default_runtime_adoption(runtime_scope)

    assert {:error, %{attempts: [], reason: %Error{} = error}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :provider_unavailable
    assert error.metadata["runtime_failure"] == "stale_live_eval"

    runtime_metadata = error.metadata["agentic_workflow_runtime"]
    assert runtime_metadata["rollout_scope"] == "assignment_default"
    assert runtime_metadata["blocked_reason"] == "stale_live_eval"
    assert runtime_metadata["default_selection"] == "selected"
    assert Attempts.list_for_session(scope, session) == []
  end

  test "explicit assignment-backed message traffic fails closed when assignment is missing" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    session = chat_session_fixture(scope)

    enable_runtime_adoption(runtime_scope)

    assert {:error, %{attempts: [], reason: %Error{} = error}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :provider_unavailable
    assert error.metadata["runtime_failure"] == "missing_assignment"

    runtime_metadata = error.metadata["agentic_workflow_runtime"]
    assert runtime_metadata["workflow_runtime_source"] == "assignment"
    assert runtime_metadata["blocked_reason"] == "missing_assignment"
    refute Map.has_key?(runtime_metadata, "tenant_id")
    refute Map.has_key?(runtime_metadata, "assistant_id")

    assert Attempts.list_for_session(scope, session) == []

    [event] =
      Audit.list_events(
        tenant_id: scope.tenant_id,
        action: "runtime.agentic_workflow.adoption"
      )

    assert event.metadata["adoption_decision"] == "blocked"
    assert event.metadata["blocked_reason"] == "missing_assignment"
  end

  defp enable_runtime_adoption(runtime_scope) do
    Application.put_env(:agentic_assistant_platform_ve, @config_key,
      enabled: true,
      environment: "staging",
      rollout_scope: "assignment_live",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    )
  end

  defp enable_default_runtime_adoption(runtime_scope) do
    Application.put_env(:agentic_assistant_platform_ve, @config_key,
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      environment: "staging",
      rollout_scope: "assignment_default",
      tenant_public_ids: [runtime_scope.tenant_public_id],
      min_live_eval_required: true
    )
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
