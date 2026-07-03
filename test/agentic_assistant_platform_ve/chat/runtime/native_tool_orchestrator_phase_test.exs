defmodule AgenticAssistantPlatformVe.Chat.Runtime.NativeToolOrchestratorPhaseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

  test "OpenRouter native workflow completes simple turns from planner only" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_turn_plan"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      {:ok,
       %Response{
         content: planner_content("answer_now", "Hola, estoy listo para ayudarte."),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts()
             )

    assert result.assistant_message.content_redacted == "Hola, estoy listo para ayudarte."
    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["planner"]
  end

  test "OpenRouter tool stop text becomes internal conclusion before planner clarification" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :structured_outputs) == true

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "regalo util",
             catalog_intent: "product_recommendation"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      refute Map.has_key?(request.metadata, "response_format")
      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      refute Keyword.get(opts, :structured_outputs)
      refute Keyword.get(opts, :allow_tools_with_response_format)

      {:ok,
       %Response{
         content: "No hay una herramienta util sin saber para quien es el regalo.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_turn_plan"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "No hay una herramienta util"
      refute workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "Claro, para recomendarte mejor dime para quien es el regalo.",
             planner_stage_echo: "evidence_review"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un regalo util",
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts()
             )

    assert result.assistant_message.content_redacted ==
             "Claro, para recomendarte mejor dime para quien es el regalo."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner"
           ]

    assert [audit] = ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])

    assert audit.conclusion_redacted ==
             "No hay una herramienta util sin saber para quien es el regalo."
  end

  test "OpenRouter terminal planner sees tool round limit when the cap is reached" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "producto economico",
             catalog_intent: "product_recommendation"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :tool_choice) == "auto"

      {:ok,
       %Response{
         content: "La evidencia disponible es limitada; conviene responder con esa limitacion.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"
      assert workflow_state.content =~ "<tool_rounds_used>1</tool_rounds_used>"

      assert workflow_state.content =~
               "<terminal_decision_reason>tool_round_limit_reached</terminal_decision_reason>"

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "No tengo suficiente evidencia para recomendarte bien. ¿Que tipo de producto buscas?",
             planner_stage_echo: "terminal_decision"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco algo economico",
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts(max_native_tool_rounds: 1)
             )

    assert result.assistant_message.content_redacted ==
             "No tengo suficiente evidencia para recomendarte bien. ¿Que tipo de producto buscas?"
  end

  test "OpenRouter tool failure preserves planner success and links the failed phase to planner state" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "regalo util",
             catalog_intent: "product_recommendation"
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
         usage: Usage.new(%{input_tokens: 16, output_tokens: 1})
       }}
    end)

    assert {:error, %{attempts: attempts}} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un regalo util",
               workflow_contract: "planned_tool_answer",
               llm_opts: native_llm_opts()
             )

    assert Enum.map(attempts, & &1.status) == ["succeeded", "failed"]

    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator"
           ]

    failed_tool_attempt = List.last(attempts)
    assert failed_tool_attempt.metadata["contract_failure"] == "missing_message_content"
    assert failed_tool_attempt.metadata["workflow_state_resume_available"] == true
    assert failed_tool_attempt.metadata["workflow_state_resume_phase_index"] == 1
    assert byte_size(failed_tool_attempt.metadata["workflow_state_resume_hash"]) == 64
  end

  test "OpenRouter tool calls execute before planner follow-up and strict final answer" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_native_hammer",
                 name: "Martillo nativo",
                 description: "Martillo reforzado para uso domestico",
                 sku: "SKU-NATIVE-HAMMER",
                 currency: "USD",
                 price_min: "11.00",
                 price_max: "11.00"
               ),
               enqueue_chunk_index?: false
             )

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, fn _connection,
                                                                              products,
                                                                              _opts ->
      assert [%{external_id: "prod_native_hammer"}] = products
      {:ok, []}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "martillo reforzado",
             catalog_intent: "product_recommendation"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      refute Map.has_key?(request.metadata, "response_format")
      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      refute Keyword.get(opts, :structured_outputs)

      {:ok,
       %Response{
         content: "Listo para responder.",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_search_catalog_1",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" =>
                 Jason.encode!(%{
                   "query" => "martillo reforzado",
                   "limit" => 3,
                   "ranking_strategy" => "relevance",
                   "required_evidence" => ["product_match", "price"]
                 })
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      evidence_review =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "evidence_review_context"))

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert evidence_review.content =~ "Martillo nativo"

      assert evidence_review.content =~
               "<server_retrieval_status>candidates_found</server_retrieval_status>"

      assert workflow_state.content =~ "search_catalog"

      {:ok,
       %Response{
         content:
           planner_content("final_answer", "",
             normalized_query: "martillo reforzado",
             catalog_intent: "product_recommendation",
             planner_stage_echo: "evidence_review"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "<resumen_de_herramientas>"
      assert grounding_context.content =~ "<tool>search_catalog</tool>"
      assert grounding_context.content =~ "Martillo nativo"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo el martillo recuperado del catalogo.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{"external_id" => "prod_native_hammer", "sku" => "SKU-NATIVE-HAMMER"}
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito un martillo",
               workflow_contract: "planned_tool_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: native_llm_opts(use_embeddings: false)
             )

    assert result.assistant_message.content_redacted ==
             "Te recomiendo el martillo recuperado del catalogo."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert "search_catalog" in Enum.at(result.attempts, 1).metadata["native_tool_names"]
    assert Enum.at(result.attempts, 1).metadata["native_tool_status"] == "sufficient"
    assert Enum.at(result.attempts, 2).metadata["turn_action"] == "final_answer"
    assert Enum.at(result.attempts, 3).metadata["structured_outputs_sent"] == true

    assert [audit] = ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])
    assert audit.evidence_status == "sufficient"
    assert "search_catalog" in audit.tool_names
  end

  test "OpenRouter native workflow supports two tool rounds before strict final answer" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_native_drill",
                 name: "Taladro compacto",
                 description: "Taladro compacto para concreto y madera",
                 sku: "SKU-NATIVE-DRILL",
                 currency: "USD",
                 price_min: "39.00",
                 price_max: "39.00"
               ),
               enqueue_chunk_index?: false
             )

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :live_facts, 2, fn _connection,
                                                                                 products,
                                                                                 _opts ->
      assert Enum.any?(products, &(&1.external_id == "prod_native_drill"))
      {:ok, []}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "taladro compacto",
             catalog_intent: "product_recommendation"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2
      assert Keyword.get(opts, :tool_choice) == "auto"

      {:ok,
       %Response{
         content: "Primer lote de evidencia listo.",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_search_catalog_round_1",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" =>
                 Jason.encode!(%{
                   "query" => "taladro compacto",
                   "limit" => 3,
                   "ranking_strategy" => "relevance",
                   "required_evidence" => ["product_match"]
                 })
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 3

      evidence_review =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "evidence_review_context"))

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert evidence_review.content =~ "Taladro compacto"
      assert evidence_review.content =~ "<query_history>"
      assert workflow_state.content =~ "search_catalog"
      assert workflow_state.content =~ "<tool_rounds_used>1</tool_rounds_used>"
      refute workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             normalized_query: "taladro compacto con evidencia ampliada",
             catalog_intent: "product_recommendation",
             planner_stage_echo: "evidence_review",
             evidence_judgement: "needs_refinement",
             query_revision: %{
               "reason" => "add_missing_constraint",
               "revised_query" => "taladro compacto con evidencia ampliada"
             },
             evidence_fit_reason: "La primera busqueda necesita evidencia de precio."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 4

      {:ok,
       %Response{
         content: "Segundo lote de evidencia listo.",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_search_catalog_round_2",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" =>
                 Jason.encode!(%{
                   "query" => "taladro compacto",
                   "limit" => 3,
                   "ranking_strategy" => "relevance",
                   "required_evidence" => ["product_match", "price"]
                 })
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 21, output_tokens: 4})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"
      assert Keyword.get(opts, :phase_call_index) == 5

      terminal_context =
        Enum.find(
          request.messages,
          &(&1.metadata["context_layer"] == "terminal_decision_context")
        )

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert terminal_context.content =~ "Taladro compacto"
      assert terminal_context.content =~ "<terminal_decision_policy>"
      assert workflow_state.content =~ "<tool_rounds_used>2</tool_rounds_used>"
      assert workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"

      {:ok,
       %Response{
         content:
           planner_content("final_answer", "",
             normalized_query: "taladro compacto",
             catalog_intent: "product_recommendation",
             planner_stage_echo: "terminal_decision"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 6
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "<resumen_de_herramientas>"
      assert grounding_context.content =~ "<tool>search_catalog</tool>"
      assert grounding_context.content =~ "Taladro compacto"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "El taladro compacto es la opcion recuperada con evidencia.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{"external_id" => "prod_native_drill", "sku" => "SKU-NATIVE-DRILL"}
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito un taladro",
               workflow_contract: "planned_tool_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: native_llm_opts(max_native_tool_rounds: 2, use_embeddings: false)
             )

    assert result.assistant_message.content_redacted ==
             "El taladro compacto es la opcion recuperada con evidencia."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert Enum.map(result.attempts, & &1.metadata["phase_call_index"]) == [1, 2, 3, 4, 5, 6]
    assert Enum.at(result.attempts, 1).metadata["native_tool_round"] == 1
    assert Enum.at(result.attempts, 3).metadata["native_tool_round"] == 2
    assert List.last(result.attempts).metadata["structured_outputs_sent"] == true
    assert List.last(result.attempts).status == "succeeded"

    tool_attempt_ids = [
      Enum.at(result.attempts, 1).id,
      Enum.at(result.attempts, 3).id
    ]

    assert [first_audit, second_audit] = ToolLoopAudits.list_for_attempts(scope, tool_attempt_ids)
    assert Enum.map([first_audit, second_audit], & &1.native_tool_round) == [1, 2]
    assert Enum.all?([first_audit, second_audit], &("search_catalog" in &1.tool_names))
  end

  defp native_llm_opts(extra \\ []) do
    [
      provider: :openrouter,
      provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
      model: "openai/gpt-oss-120b",
      native_tool_orchestration: true,
      max_native_tool_rounds: 3,
      skip_budget: true,
      provider_pacing: false
    ]
    |> Keyword.merge(extra)
  end

  defp planner_content(turn_action, answer_text, opts \\ []) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => Keyword.get(opts, :catalog_intent, "none"),
      "normalized_query" => Keyword.get(opts, :normalized_query, ""),
      "answer_text" => answer_text,
      "tool_objective" =>
        Keyword.get(opts, :tool_objective, default_tool_objective(turn_action, opts)),
      "evidence_gap" => Keyword.get(opts, :evidence_gap, default_evidence_gap(turn_action)),
      "planner_stage_echo" => Keyword.get(opts, :planner_stage_echo, "initial_plan"),
      "tool_activity_text" => Keyword.get(opts, :tool_activity_text, ""),
      "evidence_judgement" => Keyword.get(opts, :evidence_judgement, "not_applicable"),
      "query_revision" =>
        Keyword.get(opts, :query_revision, %{"reason" => "none", "revised_query" => ""}),
      "evidence_fit_reason" => Keyword.get(opts, :evidence_fit_reason, "")
    })
  end

  defp default_tool_objective("tool_assessment", opts),
    do: Keyword.get(opts, :normalized_query, "")

  defp default_tool_objective(_turn_action, _opts), do: ""

  defp default_evidence_gap("tool_assessment"), do: "catalog_needed"
  defp default_evidence_gap(_turn_action), do: "none"
end
