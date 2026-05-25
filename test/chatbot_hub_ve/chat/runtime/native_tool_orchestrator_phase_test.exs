defmodule ChatbotHubVe.Chat.Runtime.NativeToolOrchestratorPhaseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "OpenRouter native tool orchestration completes simple turns without final answer LLM call" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      refute Map.has_key?(request.metadata, "response_format")
      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      refute Keyword.has_key?(opts, :parallel_tool_calls)

      {:ok,
       %Response{
         content: "Hola, estoy listo para ayudarte.",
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

  test "OpenRouter native tool orchestration executes search_catalog before strict final answer" do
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
      assert Keyword.get(opts, :tools_enabled) == true
      assert Keyword.get(opts, :tool_choice) == "auto"
      refute Keyword.has_key?(opts, :parallel_tool_calls)

      {:ok,
       %Response{
         content: "",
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
         content: "Evidencia lista.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 22, output_tokens: 3})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.metadata["response_format"]["json_schema"]["name"] == "assistant_answer"
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tool_choice) == "none"
      assert Keyword.get(opts, :allow_tool_choice_without_tools) == true
      assert Keyword.get(opts, :tools_enabled) == false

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

    assert result.assistant_message.content_redacted =~ "Martillo nativo"

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "tool_orchestrator",
             "tool_orchestrator",
             "answer"
           ]

    assert Enum.at(result.attempts, 0).metadata["native_tool_names"] == ["search_catalog"]
    assert Enum.at(result.attempts, 1).metadata["native_tool_status"] == "completed"
    assert Enum.at(result.attempts, 2).metadata["structured_outputs_sent"] == true
    assert Enum.at(result.attempts, 2).metadata["tool_choice_value"] == "none"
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
end
