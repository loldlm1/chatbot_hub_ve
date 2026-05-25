defmodule ChatbotHubVe.Chat.Runtime.FinalAnswerPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "planned answers retry blank final answer contracts after normalization" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "recomendacion",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "relevance",
             "required_evidence" => [],
             "recommended_final_effort" => "medium",
             "answer_kind" => "grounded"
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      refute Keyword.get(opts, :structured_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :structured_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "blank_structured_answer_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta de reintento con evidencia suficiente.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 21, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito una recomendacion",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "No tengo evidencia suficiente del catalogo conectado"

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "answer",
             "answer"
           ]

    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "blank_answer_text"
    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "blank_structured_answer_retry"
    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0
  end

  test "planned answers retry OpenRouter fallback-model final answer contract failures on the primary model" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "ropa formal",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "relevance",
             "required_evidence" => [],
             "recommended_final_effort" => "medium",
             "answer_kind" => "grounded"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
      refute Keyword.get(opts, :openrouter_primary_model_contract_retry)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "plans" => [
               %{
                 "step_type" => "search",
                 "index_name" => "catalog",
                 "query" => "ropa formal",
                 "limit" => 5
               }
             ]
           }),
         provider: "openrouter",
         model: "openai/gpt-oss-20b",
         usage: Usage.new(%{input_tokens: 20, output_tokens: 4})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-120b"
      assert Keyword.get(opts, :models) == ["openai/gpt-oss-120b"]
      assert Keyword.get(opts, :openrouter_primary_model_contract_retry)
      assert Keyword.get(opts, :retry_policy) == "openrouter_primary_model_contract_retry"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo revisar las opciones disponibles de ropa formal.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 21, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito ropa formal",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 models: ["openai/gpt-oss-120b", "openai/gpt-oss-20b"],
                 skip_budget: true,
                 provider_pacing: false,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "No tengo evidencia suficiente del catalogo conectado"

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]
    assert Enum.at(result.attempts, 1).model == "openai/gpt-oss-20b"
    assert Enum.at(result.attempts, 1).metadata["contract_failure"] == "missing_required_fields"
    assert Enum.at(result.attempts, 2).model == "openai/gpt-oss-120b"

    assert Enum.at(result.attempts, 2).metadata["retry_policy"] ==
             "openrouter_primary_model_contract_retry"

    assert Enum.at(result.attempts, 2).metadata["llm_response_retry_remaining"] == 0
  end

  test "planned OpenRouter final answers can request one bounded tool round before structured output" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_martillo_final_tool",
                 name: "Martillo final tool",
                 description: "Martillo reforzado para carpinteria y uso domestico",
                 sku: "SKU-MARTILLO-FINAL",
                 currency: "USD",
                 price_min: "18.50",
                 price_max: "18.50"
               ),
               enqueue_chunk_index?: false
             )

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, 2, fn _connection, products, _opts ->
      assert [%{external_id: "prod_martillo_final_tool"}] = products
      {:ok, []}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "martillo reforzado",
             "needs_tools" => false,
             "tool_plan" => [],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "relevance",
             "required_evidence" => [],
             "recommended_final_effort" => "medium",
             "answer_kind" => "grounded"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      refute request.metadata["tool_round"]
      assert Keyword.get(opts, :tools_enabled)
      assert Keyword.get(opts, :allow_tools_with_response_format)

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         tool_calls: [
           %{
             "id" => "call_search_products_1",
             "type" => "function",
             "function" => %{
               "name" => "search_products",
               "arguments" => Jason.encode!(%{"query" => "martillo reforzado", "limit" => 1})
             }
           }
         ],
         usage: Usage.new(%{input_tokens: 20, output_tokens: 3})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.metadata["tool_round"] == 1
      assert request.metadata["prompt_budget_mode"] == "minimal_tool_follow_up"
      assert Keyword.get(opts, :retry_policy) == "final_answer_tool_result"
      assert Keyword.get(opts, :tools_enabled)
      assert Keyword.get(opts, :allow_tools_with_response_format)

      assert Enum.map(request.messages, & &1.role) == ["system", "user", "assistant", "tool"]

      tool_message = Enum.find(request.messages, &(&1.role == "tool"))
      assert tool_message.content =~ "<catalog_evidence>"
      assert tool_message.content =~ "Martillo final tool"
      assert tool_message.content =~ "\"evidence_status\":\"sufficient\""

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo el producto recuperado.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{"external_id" => "prod_martillo_final_tool", "sku" => "SKU-MARTILLO-FINAL"}
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito un martillo",
               workflow_contract: "planned_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 use_embeddings: false,
                 skip_budget: true,
                 provider_pacing: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "Martillo final tool"
    assert result.assistant_message.content_redacted =~ "USD 18.50"
    assert result.assistant_message.content_redacted =~ "disponible segun evidencia conectada"

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded", "succeeded"]

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "answer",
             "answer"
           ]

    assert Enum.at(result.attempts, 1).metadata["final_answer_tool_loop"] == "native_tool_call"
    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "final_answer_tool_result"
    assert Enum.at(result.attempts, 2).metadata["tool_round"] == 1
  end

  test "planned OpenRouter final answers can request tools through a strict JSON envelope" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_taladro_structured_tool",
                 name: "Taladro structured tool",
                 description: "Taladro compacto para instalar repisas",
                 sku: "SKU-TALADRO-STRUCTURED",
                 currency: "USD",
                 price_min: "42.00",
                 price_max: "42.00"
               ),
               enqueue_chunk_index?: false
             )

    expect(ChatbotHubVe.Ecommerce.MockProvider, :live_facts, 2, fn _connection, products, _opts ->
      assert [%{external_id: "prod_taladro_structured_tool"}] = products
      {:ok, []}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "completion_mode" => "needs_evidence",
             "catalog_intent" => "product_recommendation",
             "normalized_query" => "taladro compacto",
             "needs_tools" => true,
             "tool_plan" => [
               %{"tool" => "search_products", "query" => "taladro compacto", "limit" => 1}
             ],
             "needs_clarification" => false,
             "clarification_question" => "",
             "simple_answer_text" => "",
             "price_filter" => %{
               "operator" => "none",
               "amount" => "",
               "amount_max" => "",
               "currency" => "",
               "currency_source" => "none"
             },
             "ranking_strategy" => "relevance",
             "required_evidence" => [],
             "recommended_final_effort" => "medium",
             "answer_kind" => "grounded"
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Keyword.get(opts, :tools_enabled)

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Necesito consultar el catalogo conectado.",
             "card_mode" => "none",
             "selected_products" => [],
             "status" => "needs_tool",
             "tool_request" => %{
               "tool" => "search_products",
               "arguments" => %{"query" => "taladro compacto", "limit" => 1}
             }
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["tool_round"] == 1
      assert request.metadata["prompt_budget_mode"] == "minimal_tool_follow_up"
      assert Keyword.get(opts, :retry_policy) == "final_answer_tool_result"

      tool_message = Enum.find(request.messages, &(&1.role == "tool"))
      assert tool_message.content =~ "Taladro structured tool"
      assert tool_message.content =~ "\"evidence_status\":\"sufficient\""

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Te recomiendo el taladro recuperado.",
             "card_mode" => "recommended",
             "selected_products" => [
               %{
                 "external_id" => "prod_taladro_structured_tool",
                 "sku" => "SKU-TALADRO-STRUCTURED"
               }
             ]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito un taladro",
               workflow_contract: "planned_answer",
               rag_opts: [use_embeddings: false],
               llm_opts: [
                 provider: :openrouter,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 model: "openai/gpt-oss-120b",
                 use_embeddings: false,
                 skip_budget: true,
                 provider_pacing: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "Taladro structured tool"
    assert result.assistant_message.content_redacted =~ "USD 42.00"
    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded", "succeeded"]

    assert Enum.at(result.attempts, 1).metadata["final_answer_tool_loop"] ==
             "structured_tool_request"

    assert Enum.at(result.attempts, 2).metadata["retry_policy"] == "final_answer_tool_result"
  end
end
