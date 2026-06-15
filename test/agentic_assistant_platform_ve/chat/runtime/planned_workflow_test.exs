defmodule AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflowTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  import Mox

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup :verify_on_exit!

  test "organization runtime turn completes planned workflow with organization-owned attempts" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
    {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)
    tenant_scope = AgenticAssistantPlatformVe.Tenants.scope_for_tenant(tenant)

    session = chat_session_fixture(runtime_scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_runtime_turn(
               runtime_scope,
               session.public_id,
               "Necesito una recomendacion de zapatos",
               client_turn_id: "planned_org_runtime_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.tenant_scope == nil
      assert request.runtime_scope.scope_type == "organization"
      assert request.runtime_scope.organization_public_id == organization.public_id
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "zapatos"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.tenant_scope == nil
      assert request.runtime_scope.scope_type == "organization"
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "Puedo ayudarte a comparar opciones de las tiendas conectadas de la organizacion.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_runtime_turn(runtime_scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"
    assert completed_turn.public_status == "completed"

    attempts = Attempts.list_for_session(runtime_scope, session)
    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == ["planner", "final_answer"]
    assert Enum.all?(attempts, &(&1.scope_type == "organization"))
    assert Enum.all?(attempts, &is_nil(&1.tenant_id))
    assert Enum.all?(attempts, &(&1.organization_id == organization.id))
    assert Enum.all?(attempts, &(&1.assistant_id == assistant.id))

    assert Attempts.list_for_session(tenant_scope, session) == []

    assert Enum.map(
             WorkflowStateSnapshots.list_for_turn(runtime_scope, completed_turn),
             & &1.phase
           ) ==
             ["planner", "final_answer"]

    assert [_user_message, assistant_message] = Chat.list_recent_messages(runtime_scope, session)

    assert assistant_message.content_redacted ==
             "Puedo ayudarte a comparar opciones de las tiendas conectadas de la organizacion."
  end

  test "planner fast-path memory guard failure fails widget turn without final answer fallback" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, _result} =
             Chat.append_user_message(scope, session, "Necesito reparar una fuga en la poceta")

    assert {:ok, _result} =
             Chat.append_assistant_message(
               scope,
               session,
               "Lista anterior: silicon sanitario para poceta y llave de paso para la fuga."
             )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Cual de esas conviene mas?",
               client_turn_id: "planned_memory_guard_fast_path_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "other",
             "",
             answer_text: "Para recomendar utiles escolares, dime el grado del estudiante."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    assert {:error, %{turn: failed_turn, reason: reason}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert reason.type == :invalid_response
    assert reason.metadata["contract_failure"] == "planner_memory_guard_topic_drift"
    assert reason.metadata["failure_category"] == "planner_memory_guard"

    assert failed_turn.status == "failed"
    assert failed_turn.public_status == "failed"
    assert failed_turn.error_type == "invalid_response"
    assert failed_turn.error_message == "Planner-only answer is not supported by memory context"

    assert [planner_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.status == "succeeded"
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert planner_attempt.metadata["planner_stage"] == "initial_plan"

    assert [%{phase: "planner"}] = WorkflowStateSnapshots.list_for_turn(scope, failed_turn)
  end

  test "invalid commerce action recovers through final answer after planner capability boundary" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    route_ids = ["openrouter/openai/gpt-oss-120b", "openrouter/openai/gpt-oss-20b"]

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Agregalo al carrito",
               client_turn_id: "planned_invalid_commerce_action_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :phase_call_index) == 1
      refute Keyword.get(opts, :structured_contract_retry)

      {:error,
       AgenticAssistantPlatformVe.LLM.Error.timeout("Provider timed out", %{
         "transport_reason" => "recv_timeout"
       })}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert request.model == "openai/gpt-oss-20b"
      assert Keyword.get(opts, :retry_policy) == "ordered_route_fallback"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "",
             answer_text: "Este producto cuesta USD 10 y esta disponible."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert request.model == "openai/gpt-oss-20b"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "structured_contract_retry"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "",
             answer_text: "Puedes comprarlo ahora y la politica de la tienda permite reservarlo."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No puedo agregar productos al carrito ni dejar pagos listos desde este chat. Puedo ayudarte a revisar alternativas del catalogo.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts:
                 native_llm_opts(
                   route_ids: route_ids,
                   model: "openai/gpt-oss-120b",
                   llm_response_retry_budget: 1,
                   use_embeddings: false
                 )
             )

    assert completed_turn.status == "completed"
    assert completed_turn.public_status == "completed"

    attempts = Attempts.list_for_session(scope, session)

    assert length(attempts) == 4

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "planner",
             "planner",
             "final_answer"
           ]

    assert Enum.map(attempts, & &1.status) == ["failed", "failed", "succeeded", "succeeded"]

    assert Enum.map(attempts, & &1.model) == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b",
             "openai/gpt-oss-20b",
             "openai/gpt-oss-120b"
           ]

    assert Enum.at(attempts, 0).error_type == "timeout"
    assert Enum.at(attempts, 0).metadata["response_retry_decision"] == "ordered_route_fallback"
    assert Enum.at(attempts, 0).metadata["ordered_route_exhausted"] == true

    price_failure = Enum.at(attempts, 1)
    assert price_failure.metadata["contract_failure"] == "unsupported_grounding_claims"
    assert price_failure.metadata["unsupported_claim_categories"] == ["availability", "price"]
    assert price_failure.metadata["response_retry_decision"] == "route_retry"
    assert price_failure.metadata["retry_policy"] == "ordered_route_fallback"

    recovered_planner = Enum.at(attempts, 2)
    assert recovered_planner.metadata["turn_action"] == "capability_gap"
    assert recovered_planner.metadata["capability_gap_category"] == "mutable_commerce"
    assert recovered_planner.metadata["capability_gap_recovered"] == true

    assert recovered_planner.metadata["capability_gap_recovery_reason"] ==
             "planner_fast_path_current_runtime_boundary"

    assert recovered_planner.metadata["fast_path_boundary_categories"] == [
             "purchasability",
             "store_policy"
           ]

    assert recovered_planner.metadata["fast_path_boundary_claim_kinds"] == [
             "purchase_action_invitation",
             "store_policy_claim"
           ]

    final_attempt = Enum.at(attempts, 3)
    assert final_attempt.metadata["workflow_phase"] == "final_answer"

    all_metadata = inspect(Enum.map(attempts, & &1.metadata))
    refute all_metadata =~ "Agregalo"
    refute all_metadata =~ "comprarlo"
    refute all_metadata =~ "reservarlo"

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, completed_turn), & &1.phase) == [
             "planner",
             "final_answer"
           ]
  end

  test "cap path completes through terminal_decision without another tool round" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Busca un limpiador para poceta",
               client_turn_id: "planned_cap_gap_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "limpiador para poceta manchas negras"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content: "La evidencia recuperada no alcanza; el planner debe decidir sin mas rondas.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 3

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"

      assert workflow_state.content =~ "<action>final_answer</action>"
      assert workflow_state.content =~ "<action>needs_clarification</action>"
      assert workflow_state.content =~ "<action>answer_now</action>"
      assert workflow_state.content =~ "<action>capability_gap</action>"

      assert workflow_state.content =~ "<planner_stage>terminal_decision</planner_stage>"

      assert workflow_state.content =~
               "<terminal_decision_reason>tool_round_limit_reached</terminal_decision_reason>"

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_discovery",
             "limpiador para poceta manchas negras",
             planner_stage_echo: "terminal_decision",
             evidence_judgement: "insufficient",
             evidence_fit_reason: "No quedan rondas de herramienta legales."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 4

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No tengo evidencia suficiente para confirmar un producto exacto de poceta.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 8})
       }}
    end)

    assert :ok = TurnEvents.subscribe(turn)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(max_native_tool_rounds: 1, llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"
    assert completed_turn.public_status == "completed"

    progress_phases = collect_workflow_progress_phases()
    assert "understanding" in progress_phases
    assert "planning" in progress_phases
    assert "checking_catalog" in progress_phases
    assert "validating_evidence" in progress_phases
    assert "preparing_answer" in progress_phases

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert Enum.count(attempts, &(&1.metadata["workflow_phase"] == "tool_orchestrator")) == 1
    assert Enum.at(attempts, 2).metadata["planner_stage"] == "terminal_decision"

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, completed_turn), & &1.phase) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]
  end

  test "capability gap routes directly to final-answer LLM without tool orchestration" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Agregalo al carrito",
               client_turn_id: "planned_capability_gap_route_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "capability_gap",
             "other",
             "agregalo al carrito",
             capability_gap_category: "mutable_commerce"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 13, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      runtime_capabilities =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "runtime_capabilities"))

      assert workflow_state
      assert runtime_capabilities
      assert workflow_state.content =~ "<turn_action>capability_gap</turn_action>"

      assert workflow_state.content =~
               "<capability_gap_category>mutable_commerce</capability_gap_category>"

      assert runtime_capabilities.content =~ "add_to_cart"
      refute Enum.any?(request.messages, &(&1.metadata["context_layer"] == "tool_orchestrator"))

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No puedo completar esa accion en este runtime. Puedo ayudarte a revisar opciones del catalogo o a continuar con una consulta read-only.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert :ok = TurnEvents.subscribe(turn)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"

    progress_phases = collect_workflow_progress_phases()
    assert "planning" in progress_phases
    assert "capability_review" in progress_phases
    assert "preparing_answer" in progress_phases

    assert [planner_attempt, final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert planner_attempt.metadata["turn_action"] == "capability_gap"
    assert planner_attempt.metadata["capability_gap_category"] == "mutable_commerce"
    assert final_attempt.metadata["workflow_phase"] == "final_answer"

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, completed_turn), & &1.phase) == [
             "planner",
             "final_answer"
           ]
  end

  test "compacted stale commerce summary stays below current capabilities and latest turn" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: old_message}} =
             Chat.append_user_message(scope, session, "Agrega la poceta anterior al carrito")

    assert {:ok, _summary} =
             create_agent_memory_summary(
               scope,
               session,
               "El cliente pidio agregar una poceta anterior al carrito y revisar checkout.",
               old_message.sequence,
               24
             )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "De esas opciones, solo recomiendame una poceta; no compres nada",
               client_turn_id: "planned_stale_compacted_cart_summary_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      runtime_capabilities =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "runtime_capabilities"))

      summary_layer =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "current_state"))

      latest_user_message = List.last(request.messages)

      assert runtime_capabilities
      assert runtime_capabilities.content =~ "<runtime_capability_manifest>"
      assert runtime_capabilities.content =~ "runtime_capability_manifest_policy"
      assert runtime_capabilities.content =~ "add_to_cart"
      assert runtime_capabilities.content =~ "currently_unavailable"
      assert runtime_capabilities.metadata["authority"] == "authoritative_current_runtime"

      assert summary_layer
      assert summary_layer.content =~ "carrito"
      assert summary_layer.content =~ "Referencia de fondo solamente"
      assert summary_layer.content =~ "manifest de capacidades actual"
      assert summary_layer.metadata["authority"] == "reference_only"

      assert latest_user_message.metadata["context_layer"] == "latest_user_message"
      assert latest_user_message.content =~ "no compres nada"

      {:ok,
       %Response{
         content:
           planner_content(
             "capability_gap",
             "other",
             "recomendar poceta",
             capability_gap_category: "mutable_commerce"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "Puedo ayudarte a elegir una poceta del catalogo con la informacion disponible.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"

    assert [planner_attempt, final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert final_attempt.metadata["workflow_phase"] == "final_answer"
  end

  test "same evidence-review query routes to terminal_decision instead of a second tool round" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Busca un limpiador para poceta",
               client_turn_id: "planned_duplicate_retry_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "limpiador poceta"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5}),
         tool_calls: [
           %{
             "id" => "call_search_catalog_1",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" => ~s({"query":"limpiador poceta","limit":3})
             }
           }
         ]
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "evidence_review"
      assert Keyword.get(opts, :phase_call_index) == 3

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "<query_history>"
      assert workflow_state.content =~ "limpiador poceta"

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "limpiador poceta",
             planner_stage_echo: "evidence_review",
             evidence_judgement: "needs_refinement",
             query_revision: %{
               "reason" => "more_specific_user_intent",
               "revised_query" => "limpiador   poceta!!!"
             },
             evidence_fit_reason: "La consulta revisada no cambia materialmente."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"
      assert Keyword.get(opts, :phase_call_index) == 4

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~
               "<terminal_decision_reason>revised_query_not_material</terminal_decision_reason>"

      assert workflow_state.content =~ "<action>final_answer</action>"
      assert workflow_state.content =~ "<action>needs_clarification</action>"
      assert workflow_state.content =~ "<action>answer_now</action>"
      assert workflow_state.content =~ "<action>capability_gap</action>"

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_discovery",
             "limpiador poceta",
             planner_stage_echo: "terminal_decision",
             evidence_judgement: "insufficient",
             evidence_fit_reason: "La revision no justifica otra busqueda."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 5

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "No tengo evidencia suficiente para confirmar un limpiador exacto.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0, use_embeddings: false)
             )

    assert completed_turn.status == "completed"

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "planner",
             "final_answer"
           ]

    assert Enum.count(attempts, &(&1.metadata["workflow_phase"] == "tool_orchestrator")) == 1
    assert Enum.at(attempts, 3).metadata["planner_stage"] == "terminal_decision"
  end

  test "failed evidence-review planner escalates to terminal_decision without another tool round" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Busca algo para filtracion de techo",
               client_turn_id: "planned_evidence_failure_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "sellador filtracion techo"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5}),
         tool_calls: [
           %{
             "id" => "call_search_catalog_roof",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" => ~s({"query":"sellador filtracion techo","limit":5})
             }
           }
         ]
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "evidence_review"
      assert Keyword.get(opts, :phase_call_index) == 3
      assert Keyword.get(opts, :phase_retry_index) == 0

      {:ok,
       %Response{
         content: Jason.encode!(%{"turn_action" => "final_answer"}),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 3})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "evidence_review"
      assert Keyword.get(opts, :phase_call_index) == 3
      assert Keyword.get(opts, :phase_retry_index) == 1

      {:error,
       AgenticAssistantPlatformVe.LLM.Error.timeout("Provider timed out", %{
         "transport_reason" => "recv_timeout"
       })}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"
      assert Keyword.get(opts, :phase_call_index) == 3

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~
               "<terminal_decision_reason>evidence_review_planner_timeout</terminal_decision_reason>"

      assert workflow_state.content =~ "<action>final_answer</action>"
      assert workflow_state.content =~ "<action>needs_clarification</action>"
      assert workflow_state.content =~ "<action>answer_now</action>"
      assert workflow_state.content =~ "<action>capability_gap</action>"

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_discovery",
             "sellador filtracion techo",
             planner_stage_echo: "terminal_decision",
             evidence_judgement: "insufficient",
             evidence_fit_reason: "La revision de evidencia fallo; decide sin otra herramienta."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 4

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "No tengo evidencia suficiente para confirmar un sellador exacto.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 1, use_embeddings: false)
             )

    assert completed_turn.status == "completed"

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "planner",
             "planner",
             "final_answer"
           ]

    assert Enum.map(attempts, & &1.status) == [
             "succeeded",
             "succeeded",
             "failed",
             "failed",
             "succeeded",
             "succeeded"
           ]

    assert Enum.count(attempts, &(&1.metadata["workflow_phase"] == "tool_orchestrator")) == 1
    assert Enum.at(attempts, 2).metadata["planner_stage"] == "evidence_review"
    assert Enum.at(attempts, 2).metadata["contract_failure"] == "invalid_shape"
    assert Enum.at(attempts, 3).metadata["planner_stage"] == "evidence_review"
    assert Enum.at(attempts, 3).error_type == "timeout"
    assert Enum.at(attempts, 4).metadata["planner_stage"] == "terminal_decision"

    assert Enum.map(attempts, & &1.attempt_number) == [1, 2, 3, 4, 5, 6]
  end

  test "terminal-decision planner failure preserves earlier evidence-review metadata" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Busca algo para filtracion de techo",
               client_turn_id: "planned_terminal_failure_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_discovery",
             "sellador filtracion techo"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5}),
         tool_calls: [
           %{
             "id" => "call_search_catalog_roof",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" => ~s({"query":"sellador filtracion techo","limit":5})
             }
           }
         ]
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "evidence_review"
      assert Keyword.get(opts, :phase_retry_index) == 0

      {:ok,
       %Response{
         content: Jason.encode!(%{"turn_action" => "final_answer"}),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 3})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "evidence_review"
      assert Keyword.get(opts, :phase_retry_index) == 1

      {:error,
       AgenticAssistantPlatformVe.LLM.Error.timeout("Provider timed out", %{
         "transport_reason" => "recv_timeout"
       })}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"

      {:error,
       AgenticAssistantPlatformVe.LLM.Error.timeout("Provider timed out", %{
         "transport_reason" => "recv_timeout"
       })}
    end)

    assert {:error, %{turn: failed_turn}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 1, use_embeddings: false)
             )

    assert failed_turn.status == "failed"

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "planner",
             "planner"
           ]

    assert Enum.map(attempts, & &1.status) == [
             "succeeded",
             "succeeded",
             "failed",
             "failed",
             "failed"
           ]

    assert Enum.at(attempts, 2).metadata["planner_stage"] == "evidence_review"
    assert Enum.at(attempts, 3).metadata["planner_stage"] == "evidence_review"
    assert Enum.at(attempts, 4).metadata["planner_stage"] == "terminal_decision"
  end

  test "cancellation after planner avoids the final answer provider call" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion",
               client_turn_id: "planned_cancel_after_planner_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      assert {:ok, _turn} = Chat.cancel_widget_turn(scope, session.public_id, turn.public_id)

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    assert {:ok, cancelled_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert cancelled_turn.status == "cancelled"
    assert cancelled_turn.public_status == "cancelled"
    assert cancelled_turn.metadata["cancellation_checkpoint"] == "after_initial_planner"

    assert [planner_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.status == "succeeded"
    assert planner_attempt.metadata["workflow_phase"] == "planner"

    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end

  test "cancellation after final provider prevents assistant message persistence" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion",
               client_turn_id: "planned_cancel_after_final_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      assert {:ok, _turn} = Chat.cancel_widget_turn(scope, session.public_id, turn.public_id)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Esta respuesta no debe persistirse.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 8})
       }}
    end)

    assert {:ok, cancelled_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert cancelled_turn.status == "cancelled"
    assert cancelled_turn.public_status == "cancelled"
    assert cancelled_turn.metadata["cancellation_checkpoint"] == "after_final_provider"

    assert [planner_attempt, final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.status == "succeeded"
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert final_attempt.status == "failed"
    assert final_attempt.error_type == "stream_aborted"
    assert final_attempt.metadata["workflow_phase"] == "final_answer"
    assert final_attempt.metadata["failure_category"] == "client_cancelled"

    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end

  test "manual retry resumes a failed final-answer phase from the planner snapshot" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion",
               client_turn_id: "planned_resume_final_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 3})
       }}
    end)

    assert {:error, %{turn: failed_turn}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert failed_turn.status == "failed"

    assert [planner_snapshot] = WorkflowStateSnapshots.list_for_turn(scope, failed_turn)
    assert planner_snapshot.phase == "planner"

    assert [planner_attempt, failed_final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.metadata["workflow_phase"] == "planner"
    assert failed_final_attempt.metadata["workflow_phase"] == "final_answer"

    assert failed_final_attempt.metadata["workflow_state_resume_snapshot_id"] ==
             planner_snapshot.id

    assert failed_final_attempt.metadata["workflow_state_resume_snapshot_phase"] == "planner"
    assert failed_final_attempt.metadata["workflow_state_resume_phase_index"] == 1

    assert {:ok, retried_turn} =
             Chat.retry_widget_turn(scope, session.public_id, failed_turn.public_id)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta recuperada sin repetir el planner.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 19, output_tokens: 7})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, retried_turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert completed_turn.status == "completed"

    assert [_user_message, assistant_message] = Chat.list_recent_messages(scope, session)
    assert assistant_message.content_redacted == "Respuesta recuperada sin repetir el planner."

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer",
             "final_answer"
           ]

    assert Enum.map(attempts, & &1.attempt_number) == [1, 2, 3]
    assert Enum.map(attempts, & &1.metadata["phase_call_index"]) == [1, 2, 2]

    assert Enum.map(WorkflowStateSnapshots.list_for_turn(scope, completed_turn), & &1.phase) == [
             "planner",
             "final_answer"
           ]
  end

  test "final-answer contract failure completes immediately without backend watchdog recovery" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion segura",
               client_turn_id: "planned_immediate_final_failure_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 3})
       }}
    end)

    assert {:error, %{turn: failed_turn, reason: reason}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(llm_response_retry_budget: 0)
             )

    assert reason.type == :invalid_response
    assert failed_turn.status == "failed"
    assert failed_turn.public_status == "failed"
    assert failed_turn.error_type == "invalid_response"
    assert failed_turn.completed_at
    refute failed_turn.metadata["timeout_layer"] == "backend_watchdog"
    refute failed_turn.metadata["failure_category"] == "backend_turn_deadline"

    assert :ok =
             perform_job(TurnDeadlineWorker, %{
               "tenant_id" => scope.tenant_id,
               "chat_turn_id" => failed_turn.id
             })

    reloaded_turn = Chat.get_turn(scope, failed_turn.id)
    assert reloaded_turn.status == "failed"
    assert reloaded_turn.error_type == "invalid_response"
    refute reloaded_turn.metadata["timeout_layer"] == "backend_watchdog"
    refute reloaded_turn.metadata["failure_category"] == "backend_turn_deadline"

    assert [planner_attempt, failed_final_attempt] = Attempts.list_for_session(scope, session)
    assert planner_attempt.status == "succeeded"
    assert failed_final_attempt.status == "failed"
    assert failed_final_attempt.metadata["workflow_phase"] == "final_answer"
  end

  defp collect_workflow_progress_phases(acc \\ []) do
    receive do
      {:chat_turn_event, _turn_id,
       %{type: :workflow_progress, metadata: %{"workflow_progress" => %{"phase_id" => phase}}}} ->
        collect_workflow_progress_phases(acc ++ [phase])

      {:chat_turn_event, _turn_id, _event} ->
        collect_workflow_progress_phases(acc)
    after
      0 -> acc
    end
  end

  defp native_llm_opts(extra) do
    [
      provider: :openrouter,
      provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
      model: "openai/gpt-oss-120b",
      native_tool_orchestration: true,
      max_native_tool_rounds: 2,
      skip_budget: true,
      provider_pacing: false
    ]
    |> Keyword.merge(extra)
  end

  defp planner_content(turn_action, catalog_intent, normalized_query, opts \\ []) do
    answer_text = Keyword.get(opts, :answer_text, "")
    query_revision = Keyword.get(opts, :query_revision, default_query_revision())

    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => catalog_intent,
      "normalized_query" => normalized_query,
      "answer_text" => answer_text,
      "tool_objective" =>
        Keyword.get(opts, :tool_objective, tool_objective(turn_action, normalized_query)),
      "evidence_gap" => Keyword.get(opts, :evidence_gap, evidence_gap(turn_action)),
      "capability_gap_category" =>
        Keyword.get(opts, :capability_gap_category, capability_gap_category(turn_action)),
      "planner_stage_echo" => Keyword.get(opts, :planner_stage_echo, ""),
      "tool_activity_text" => Keyword.get(opts, :tool_activity_text, ""),
      "evidence_judgement" => Keyword.get(opts, :evidence_judgement, "not_applicable"),
      "query_revision" => query_revision,
      "evidence_fit_reason" => Keyword.get(opts, :evidence_fit_reason, "")
    })
  end

  defp tool_objective("tool_assessment", normalized_query), do: normalized_query
  defp tool_objective(_turn_action, _normalized_query), do: ""

  defp evidence_gap("tool_assessment"), do: "catalog_needed"
  defp evidence_gap(_turn_action), do: "none"

  defp capability_gap_category("capability_gap"), do: "mutable_commerce"
  defp capability_gap_category(_turn_action), do: "none"

  defp create_agent_memory_summary(
         scope,
         session,
         content,
         source_end_sequence,
         token_estimate
       ) do
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)
    source_messages = Chat.list_recent_messages(scope, session)

    AgentMemory.create_session_summary(scope, memory_session, %{
      summary_type: "current_state",
      status: "current",
      content_redacted: content,
      summary_token_estimate: token_estimate,
      source_start_sequence: 1,
      source_end_sequence: source_end_sequence,
      source_message_ids: Enum.map(source_messages, & &1.id),
      privacy_class: "derived",
      retention_policy: "rolling_30d",
      metadata: %{"schema_name" => "agent_memory_summary", "schema_version" => "v1"}
    })
  end

  defp default_query_revision, do: %{"reason" => "none", "revised_query" => ""}
end
