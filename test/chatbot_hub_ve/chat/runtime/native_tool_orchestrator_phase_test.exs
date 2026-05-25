defmodule ChatbotHubVe.Chat.Runtime.NativeToolOrchestratorPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.ToolLoopAudits
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "OpenRouter native tool orchestration completes simple turns without final answer LLM call" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"

      assert request.metadata["response_format"]["json_schema"]["name"] ==
               "native_orchestration_stop"

      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      assert Keyword.get(opts, :allow_tools_with_response_format) == true
      assert Keyword.get(opts, :structured_outputs) == true
      refute Keyword.has_key?(opts, :parallel_tool_calls)

      {:ok,
       %Response{
         content: orchestration_content("answer_now", "Hola, estoy listo para ayudarte."),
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
    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["tool_orchestrator"]
  end

  test "OpenRouter native tool orchestration continues to final answer for no-tool non-direct stops" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :tools_enabled) == true

      {:ok,
       %Response{
         content:
           orchestration_content("needs_final_answer", "",
             evidence_status: "unknown",
             recommendation_intent: "clarify",
             semantic_fit: "weak",
             missing_information: ["recipient"],
             final_answer_guidance: "Pide el dato minimo util antes de recomendar."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "<tool_loop_assessment>"
      assert grounding_context.content =~ "Pide el dato minimo util"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Claro, para recomendar mejor dime para quien es el regalo.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un regalo util",
               workflow_contract: "planned_answer",
               llm_opts: native_llm_opts()
             )

    assert result.assistant_message.content_redacted ==
             "Claro, para recomendar mejor dime para quien es el regalo."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "tool_orchestrator",
             "answer"
           ]

    assert Enum.at(result.attempts, 0).metadata["native_tool_status"] == "completed"
  end

  test "OpenRouter native tool orchestration executes search_catalog before strict final answer even when content says ready" do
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

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"

      assert request.metadata["response_format"]["json_schema"]["name"] ==
               "native_orchestration_stop"

      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      assert Keyword.get(opts, :allow_tools_with_response_format) == true
      assert Keyword.get(opts, :structured_outputs) == true
      refute Keyword.has_key?(opts, :parallel_tool_calls)

      {:ok,
       %Response{
         content:
           orchestration_content("needs_final_answer", "",
             evidence_status: "unknown",
             recommendation_intent: "recommend",
             final_answer_guidance: "Continuar a respuesta final."
           ),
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
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert request.metadata["tool_round"] == 1
      assert Keyword.get(opts, :retry_policy) == "native_tool_loop"

      assert Enum.map(request.messages, & &1.role) == [
               "system",
               "user",
               "assistant",
               "tool"
             ]

      tool_message = Enum.find(request.messages, &(&1.role == "tool"))
      assert tool_message.content =~ "<catalog_evidence>"
      assert tool_message.content =~ "Martillo nativo"

      {:ok,
       %Response{
         content:
           orchestration_content("tool_assessment", "",
             evidence_status: "sufficient",
             recommendation_intent: "recommend",
             semantic_fit: "strong",
             final_answer_guidance: "Evidencia lista.",
             should_answer_with_products: true
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 3})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false
      refute Keyword.has_key?(opts, :tool_choice)
      refute Keyword.has_key?(opts, :allow_tool_choice_without_tools)

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context
      assert grounding_context.content =~ "<tool_chain_summary>"
      assert grounding_context.content =~ "\"tools_called\":["
      assert grounding_context.content =~ "\"search_catalog\""
      assert grounding_context.content =~ "<tool_loop_assessment>"
      assert grounding_context.content =~ "<tool_loop_conclusion>"
      assert grounding_context.content =~ "Evidencia lista"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo el producto recuperado.",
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

    assert result.assistant_message.content_redacted == "Te recomiendo el producto recuperado."

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "tool_orchestrator",
             "tool_orchestrator",
             "answer"
           ]

    assert Enum.at(result.attempts, 0).metadata["native_tool_names"] == ["search_catalog"]
    assert Enum.at(result.attempts, 1).metadata["native_tool_status"] == "completed"
    assert Enum.at(result.attempts, 1).metadata["tool_loop_conclusion_present"] == true
    assert Enum.at(result.attempts, 1).metadata["tool_chain_evidence_status"] == "sufficient"
    assert Enum.at(result.attempts, 2).metadata["structured_outputs_sent"] == true
    refute Map.has_key?(Enum.at(result.attempts, 2).metadata, "tool_choice_value")

    assert [audit] =
             ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])

    assert audit.evidence_status == "sufficient"
    assert "search_catalog" in audit.tool_names
    assert audit.conclusion_redacted == "Evidencia lista."
  end

  test "OpenRouter native tool orchestration preserves broad recommendation intent in search_catalog query" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_gift_pack",
                 name: "Kit regalo util",
                 description: "Opcion economica y practica para regalar",
                 sku: "SKU-GIFT-PACK",
                 currency: "USD",
                 price_min: "8.00",
                 price_max: "8.00"
               ),
               enqueue_chunk_index?: false
             )

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn _connection, products, _opts ->
      assert [%{external_id: "prod_gift_pack"}] = products
      {:ok, []}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"

      arguments = %{
        "query" => "regalo util economico",
        "limit" => 3,
        "ranking_strategy" => "best_value",
        "required_evidence" => ["product_match", "price"]
      }

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_search_catalog_broad",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" => Jason.encode!(arguments)
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert request.metadata["tool_round"] == 1
      assert Keyword.get(opts, :retry_policy) == "native_tool_loop"

      tool_message = Enum.find(request.messages, &(&1.role == "tool"))
      assert tool_message.content =~ "<catalog_evidence>"
      assert tool_message.content =~ "Kit regalo util"

      {:ok,
       %Response{
         content:
           orchestration_content("tool_assessment", "",
             evidence_status: "sufficient",
             recommendation_intent: "recommend",
             semantic_fit: "strong",
             final_answer_guidance: "La evidencia coincide con regalo util y economico.",
             should_answer_with_products: true
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "regalo util economico"
      assert grounding_context.content =~ "regalo util y economico"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "Te recomiendo el producto recuperado como opcion util y economica.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{"external_id" => "prod_gift_pack", "sku" => "SKU-GIFT-PACK"}
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Busco algo util y economico para regalar",
               workflow_contract: "planned_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: native_llm_opts(use_embeddings: false)
             )

    assert result.assistant_message.content_redacted ==
             "Te recomiendo el producto recuperado como opcion util y economica."

    assert [audit] =
             ToolLoopAudits.list_for_attempts(scope, [Enum.at(result.attempts, 1).id])

    assert audit.conclusion_redacted == "La evidencia coincide con regalo util y economico."
    assert "regalo util economico" in audit.summary_redacted["queries"]
  end

  test "OpenRouter native tool orchestration retries no-tool catalog stops with forced search_catalog" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_retry_gift",
                 name: "Regalo practico",
                 description: "Producto util y economico disponible",
                 sku: "SKU-RETRY-GIFT",
                 currency: "USD",
                 price_min: "9.00",
                 price_max: "9.00"
               ),
               enqueue_chunk_index?: false
             )

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, fn _connection, products, _opts ->
      assert [%{external_id: "prod_retry_gift"}] = products
      {:ok, []}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :tool_choice) == "auto"

      {:ok,
       %Response{
         content:
           orchestration_content("tool_assessment", "Ok, buscare en el catalogo.",
             evidence_status: "insufficient",
             recommendation_intent: "recommend",
             final_answer_guidance: "Buscar catalogo para regalo util y economico.",
             should_answer_with_products: true
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :structured_contract_retry) == true
      assert Keyword.get(opts, :retry_policy) == "native_tool_required_retry"

      assert Keyword.get(opts, :tool_choice) == %{
               "type" => "function",
               "function" => %{"name" => "search_catalog"}
             }

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_forced_search_catalog",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" =>
                 Jason.encode!(%{
                   "query" => "regalo util economico disponible",
                   "limit" => 3,
                   "ranking_strategy" => "best_value",
                   "required_evidence" => ["product_match", "price", "availability"]
                 })
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert request.metadata["tool_round"] == 1
      assert Keyword.get(opts, :retry_policy) == "native_tool_loop"
      assert Keyword.get(opts, :tool_choice) == "auto"

      tool_message = Enum.find(request.messages, &(&1.role == "tool"))
      assert tool_message.content =~ "Regalo practico"

      {:ok,
       %Response{
         content:
           orchestration_content("tool_assessment", "",
             evidence_status: "sufficient",
             recommendation_intent: "recommend",
             semantic_fit: "strong",
             final_answer_guidance: "La evidencia lista sostiene una recomendacion.",
             should_answer_with_products: true
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 5})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :structured_outputs) == true

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo este producto disponible como opcion util.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{"external_id" => "prod_retry_gift", "sku" => "SKU-RETRY-GIFT"}
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Busco un regalo util y economico disponible",
               workflow_contract: "planned_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: native_llm_opts(use_embeddings: false)
             )

    assert result.assistant_message.content_redacted ==
             "Te recomiendo este producto disponible como opcion util."

    assert Enum.map(result.attempts, & &1.status) == [
             "failed",
             "succeeded",
             "succeeded",
             "succeeded"
           ]

    assert Enum.at(result.attempts, 0).metadata["contract_failure"] == "missing_native_tool_call"
    assert Enum.at(result.attempts, 1).metadata["retry_policy"] == "native_tool_required_retry"
    assert Enum.at(result.attempts, 1).metadata["native_tool_names"] == ["search_catalog"]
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

  defp orchestration_content(turn_action, answer_text, opts \\ []) do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "answer_text" => answer_text,
      "evidence_status" => Keyword.get(opts, :evidence_status, "unknown"),
      "recommendation_intent" => Keyword.get(opts, :recommendation_intent, "answer_simple"),
      "semantic_fit" => Keyword.get(opts, :semantic_fit, "unknown"),
      "missing_information" => Keyword.get(opts, :missing_information, []),
      "final_answer_guidance" => Keyword.get(opts, :final_answer_guidance, ""),
      "should_answer_with_products" => Keyword.get(opts, :should_answer_with_products, false)
    })
  end
end
