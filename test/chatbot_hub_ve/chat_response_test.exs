defmodule ChatbotHubVe.ChatResponseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox
  import ChatbotHubVe.EcommerceFixtures

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "respond_to_user_message/4 stores user and assistant messages through the provider boundary" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.tenant_scope == scope
      assert request.session_public_id == session.public_id
      assert Enum.map(request.messages, & &1.role) == ["system", "user"]
      assert request.metadata["reasoning"].effort == "low"
      assert request.metadata["reasoning_effort"] == "low"

      {:ok,
       %Response{
         content: "Claro, puedo ayudarte a revisar opciones sin inventar stock ni precios.",
         provider: "mock",
         model: request.model,
         latency_ms: 8,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 12}),
         metadata: %{deterministic: true}
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco zapatos negros",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert result.user_message.role == "user"
    assert result.assistant_message.role == "assistant"
    assert result.assistant_message.sequence == result.user_message.sequence + 1
    assert result.assistant_message.content_redacted =~ "Claro"
    assert result.assistant_message.metadata["provider"] == "mock"
    assert result.assistant_message.metadata["model"] == "fake:test"

    assert [user_message, assistant_message] = Chat.list_recent_messages(scope, result.session)
    assert user_message.id == result.user_message.id
    assert assistant_message.id == result.assistant_message.id

    assert [attempt] = Attempts.list_for_session(scope, result.session)
    assert attempt.status == "succeeded"
    assert attempt.assistant_message_id == result.assistant_message.id
    assert attempt.input_tokens == 20
    assert attempt.output_tokens == 12
  end

  test "respond_to_user_message/4 strips visible markdown decoration from assistant output" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      {:ok,
       %Response{
         content: "**Cinta metrica compacta** sirve para medir espacios. [P1] Confirma stock.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 12})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco una cinta metrica",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert result.assistant_message.content_redacted ==
             "Cinta metrica compacta sirve para medir espacios. Confirma stock."
  end

  test "completed answers update deterministic session memory and feed it to the next prompt" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn _request, _opts ->
      {:ok,
       %Response{
         content: "No tenemos ese producto exacto en catalogo ahora.",
         provider: "mock",
         model: "fake:test",
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, _result} =
             Chat.respond_to_user_message(scope, session.public_id, "Tengo una pocesa negra",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert {:ok, memory} = Chat.get_or_create_session_memory(scope, session)
    assert memory.normalized_intent =~ "poceta negra"
    assert [%{"query" => query}] = memory.negative_catalog_findings
    assert query =~ "poceta negra"

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      system_text = Enum.map_join(request.messages, "\n", & &1.content)
      assert system_text =~ "Memoria compacta validada"
      assert system_text =~ "poceta negra"

      {:ok,
       %Response{
         content: "Ya revisamos eso; no tenemos el producto exacto.",
         provider: "mock",
         model: "fake:test",
         usage: Usage.new(%{input_tokens: 24, output_tokens: 8})
       }}
    end)

    assert {:ok, _result} =
             Chat.respond_to_user_message(scope, session.public_id, "Y alguna alternativa?",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )
  end

  test "stores only selected ordered public cards from the final recommendation contract" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _document}} =
             ChatbotHubVe.Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_lavaplatos",
                 name: "Lavaplatos liquido",
                 description: "Producto no ideal mencionado junto a lavamanos"
               )
             )

    assert {:ok, {:inserted, _document}} =
             ChatbotHubVe.Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_manguera",
                 name: "Manguera flexible lavamanos",
                 description: "Conexion flexible reforzada para lavamanos"
               )
             )

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      citations = get_in(request.metadata, ["grounding", "citations"])
      selected = Enum.find(citations, &(&1["title"] == "Manguera flexible lavamanos"))
      assert selected["key"] in ["P1", "P2"]

      {:ok,
       %Response{
         content: "La manguera flexible lavamanos ayuda a mejorar la conexion.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 12}),
         metadata: %{
           "recommendation_presentation" => %{
             "mode" => "recommended",
             "selected_citation_keys" => [selected["key"]]
           }
         }
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco algo para lavamanos",
               llm_opts: [
                 provider: :mock,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    grounding = result.assistant_message.metadata["grounding"]
    assert grounding["presentation"] == %{"mode" => "recommended"}
    assert [%{"title" => "Manguera flexible lavamanos"}] = grounding["citations"]
    refute inspect(grounding) =~ "\"P2\""
  end

  test "retryable failures retry the same compact request and do not create an assistant when exhausted" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, 2, fn request, _opts ->
      assert request.session_public_id == session.public_id
      {:error, Error.timeout("temporary")}
    end)

    assert {:error,
            %{user_message: user_message, attempts: attempts, reason: %Error{type: :timeout}}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               llm_opts: [
                 provider: :mock,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 max_attempts: 2
               ]
             )

    assert user_message.role == "user"
    assert Enum.map(attempts, & &1.status) == ["retrying", "failed"]
    assert Enum.map(attempts, & &1.attempt_number) == [1, 2]
    assert attempts |> Enum.map(& &1.input_hash) |> Enum.uniq() |> length() == 1
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end

  test "non-retryable provider failures are recorded once" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn _request, _opts ->
      {:error, Error.invalid_request("bad")}
    end)

    assert {:error, %{attempts: [attempt], reason: %Error{type: :invalid_request}}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert attempt.status == "failed"
    assert attempt.attempt_number == 1
    assert Enum.map(Chat.list_recent_messages(scope, session), & &1.role) == ["user"]
  end

  test "agentic responses execute one safe read-only tool round before storing the final answer" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    product_setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             ChatbotHubVe.Catalog.upsert_product(
               scope,
               product_setting,
               ecommerce_product(
                 external_id: "prod_hammer",
                 name: "Martillo carpintero",
                 description: "Martillo de uso general"
               )
             )

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert Enum.map(request.messages, & &1.role) == ["system", "system", "user"]

      {:ok,
       %Response{
         content: "",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 15, output_tokens: 4}),
         tool_calls: [
           %{
             "id" => "call_search",
             "type" => "function",
             "function" => %{
               "name" => "search_products",
               "arguments" => ~s({"query":"martillo"})
             }
           }
         ]
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert Enum.map(request.messages, & &1.role) == [
               "system",
               "system",
               "user",
               "assistant",
               "tool"
             ]

      {:ok,
       %Response{
         content: "El martillo carpintero sirve para uso general.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 25, output_tokens: 12})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un martillo",
               llm_opts: [
                 provider: :mock,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 tools_enabled: true,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "martillo carpintero"
    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded"]
    assert hd(result.attempts).metadata["tool_names"] == ["search_products"]
  end

  test "agentic responses reject a second tool round at the default bound" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      {:ok,
       %Response{
         content: "",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 15, output_tokens: 4}),
         tool_calls: [
           %{
             "id" => "call_search_1",
             "type" => "function",
             "function" => %{
               "name" => "search_products",
               "arguments" => ~s({"query":"martillo"})
             }
           }
         ]
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      {:ok,
       %Response{
         content: "",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 5}),
         tool_calls: [
           %{
             "id" => "call_search_2",
             "type" => "function",
             "function" => %{
               "name" => "search_products",
               "arguments" => ~s({"query":"martillo carpintero"})
             }
           }
         ]
       }}
    end)

    assert {:error, %{attempts: attempts, reason: %Error{type: :invalid_request}}} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un martillo",
               llm_opts: [
                 provider: :mock,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 tools_enabled: true,
                 use_embeddings: false
               ]
             )

    assert Enum.map(attempts, & &1.status) == ["succeeded", "failed"]
    assert List.last(attempts).error_type == "invalid_request"
  end

  test "planned answers run a bounded planner before the strict final answer" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["reasoning_effort"] == "low"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_kind" => "grounded",
             "needs_tool" => false,
             "tool_goal" => "none",
             "needs_clarification" => false,
             "recommended_final_effort" => "medium",
             "normalized_query" => "comparar opciones recuperadas"
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.metadata["reasoning_effort"] == "medium"

      assert Enum.any?(
               request.messages,
               &String.contains?(&1.content, "busqueda_normalizada=comparar opciones recuperadas")
             )

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Puedo ayudarte a comparar las opciones recuperadas.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Compara estas opciones",
               workflow_contract: "planned_answer",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert result.assistant_message.content_redacted =~ "comparar"
    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded"]
    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["planner", "answer"]
  end

  test "planned answers fall back only after a runtime route failure" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.model == "openai/gpt-oss-120b"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_kind" => "grounded",
             "needs_tool" => false,
             "tool_goal" => "none",
             "needs_clarification" => false,
             "recommended_final_effort" => "low",
             "normalized_query" => "recomendacion"
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-120b"
      {:error, Error.timeout("primary timed out")}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-20b"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta desde la ruta de respaldo.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito una recomendacion",
               workflow_contract: "planned_answer",
               llm_opts: [
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 route_ids: [
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/openai/gpt-oss-20b"
                 ],
                 skip_budget: true
               ]
             )

    assert result.assistant_message.content_redacted == "Respuesta desde la ruta de respaldo."
    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.model) == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b"
           ]
  end

  test "direct answers use the ordered route list for runtime fallback" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-120b"
      {:error, Error.timeout("primary timed out")}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert request.model == "openai/gpt-oss-20b"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Respuesta directa desde respaldo.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Necesito una respuesta",
               workflow_contract: "direct_answer",
               llm_opts: [
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 route_ids: [
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/openai/gpt-oss-20b"
                 ],
                 skip_budget: true
               ]
             )

    assert result.assistant_message.content_redacted == "Respuesta directa desde respaldo."
    assert Enum.map(result.attempts, & &1.status) == ["failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.model) == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b"
           ]
  end

  test "planned tool answers separate planner, tool, and final answer phases" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    product_setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             ChatbotHubVe.Catalog.upsert_product(
               scope,
               product_setting,
               ecommerce_product(
                 external_id: "prod_hammer_phase21",
                 name: "Martillo fase 21",
                 description: "Martillo de uso general"
               )
             )

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_kind" => "grounded",
             "needs_tool" => true,
             "tool_goal" => "search_products",
             "needs_clarification" => false,
             "recommended_final_effort" => "medium",
             "normalized_query" => "martillo uso general"
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 8})
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "tool"

      assert Enum.any?(
               request.messages,
               &String.contains?(&1.content, "busqueda_normalizada=martillo uso general")
             )

      {:ok,
       %Response{
         content: "",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 4}),
         tool_calls: [
           %{
             "id" => "call_phase21_search",
             "type" => "function",
             "function" => %{
               "name" => "search_products",
               "arguments" => ~s({"query":"martillo","limit":1})
             }
           }
         ]
       }}
    end)

    expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      assert Enum.map(request.messages, & &1.role) |> Enum.take(-2) == ["assistant", "tool"]

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "El martillo fase 21 sirve para uso general.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un martillo",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: ChatbotHubVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~ "martillo fase 21"

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool",
             "answer"
           ]
  end
end
