defmodule ChatbotHubVe.Chat.Runtime.NativeToolOrchestratorPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.ToolLoopAudits
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "OpenRouter native workflow completes simple turns from planner only" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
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
               workflow_contract: "planned_answer",
               llm_opts: native_llm_opts()
             )

    assert result.assistant_message.content_redacted == "Hola, estoy listo para ayudarte."
    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["planner"]
  end

  test "OpenRouter tool stop text becomes internal conclusion before planner clarification" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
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

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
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

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner_after_tools"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_turn_plan"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      tool_state = Enum.find(request.messages, &(&1.metadata["context_layer"] == "tool_state"))
      assert tool_state.content =~ "No hay una herramienta util"

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "Claro, para recomendarte mejor dime para quien es el regalo."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un regalo util",
               workflow_contract: "planned_answer",
               llm_opts: native_llm_opts()
             )

    assert result.assistant_message.content_redacted ==
             "Claro, para recomendarte mejor dime para quien es el regalo."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner_after_tools"
           ]

    assert [audit] = ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])

    assert audit.conclusion_redacted ==
             "No hay una herramienta util sin saber para quien es el regalo."
  end

  test "OpenRouter tool calls execute before planner-after-tools and strict final answer" do
    scope = scope_fixture()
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

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn _connection, products, _opts ->
      assert [%{external_id: "prod_native_hammer"}] = products
      {:ok, []}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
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

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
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

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner_after_tools"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      tool_state = Enum.find(request.messages, &(&1.metadata["context_layer"] == "tool_state"))
      assert tool_state.content =~ "Martillo nativo"
      assert tool_state.content =~ "search_catalog"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "Tengo evidencia para recomendar el martillo.",
             normalized_query: "martillo reforzado",
             catalog_intent: "product_recommendation"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "<tool_chain_summary>"
      assert grounding_context.content =~ "\"search_catalog\""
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
               workflow_contract: "planned_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: native_llm_opts(use_embeddings: false)
             )

    assert result.assistant_message.content_redacted ==
             "Te recomiendo el martillo recuperado del catalogo."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner_after_tools",
             "answer"
           ]

    assert "search_catalog" in Enum.at(result.attempts, 1).metadata["native_tool_names"]
    assert Enum.at(result.attempts, 1).metadata["native_tool_status"] == "sufficient"
    assert Enum.at(result.attempts, 2).metadata["turn_action"] == "answer_now"
    assert Enum.at(result.attempts, 3).metadata["structured_outputs_sent"] == true

    assert [audit] = ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])
    assert audit.evidence_status == "sufficient"
    assert "search_catalog" in audit.tool_names
  end

  defp native_llm_opts(extra \\ []) do
    [
      provider: :openrouter,
      provider_module: ChatbotHubVe.LLM.MockProvider,
      model: "openai/gpt-oss-120b",
      native_tool_orchestration: true,
      max_native_tool_rounds: 3,
      skip_budget: true,
      provider_pacing: false
    ]
    |> Keyword.merge(extra)
  end

  defp planner_content(turn_action, answer_text, opts \\ []) do
    completion_mode =
      case turn_action do
        "answer_now" -> "answer_now"
        "needs_clarification" -> "needs_clarification"
        _other -> "needs_evidence"
      end

    Jason.encode!(%{
      "turn_action" => turn_action,
      "completion_mode" => completion_mode,
      "catalog_intent" => Keyword.get(opts, :catalog_intent, "none"),
      "normalized_query" => Keyword.get(opts, :normalized_query, ""),
      "needs_tools" => turn_action == "tool_assessment",
      "tool_plan" => [],
      "needs_clarification" => turn_action == "needs_clarification",
      "clarification_question" =>
        if(turn_action == "needs_clarification", do: answer_text, else: ""),
      "simple_answer_text" => if(turn_action == "answer_now", do: answer_text, else: ""),
      "answer_text" => answer_text,
      "price_filter" => %{
        "operator" => "none",
        "amount" => "",
        "amount_max" => "",
        "currency" => "",
        "currency_source" => "none"
      },
      "ranking_strategy" => Keyword.get(opts, :ranking_strategy, "relevance"),
      "required_evidence" => Keyword.get(opts, :required_evidence, []),
      "recommended_final_effort" => Keyword.get(opts, :recommended_final_effort, "medium"),
      "answer_kind" => Keyword.get(opts, :answer_kind, "grounded")
    })
  end
end
