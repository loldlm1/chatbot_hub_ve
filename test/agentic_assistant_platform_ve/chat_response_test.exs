defmodule AgenticAssistantPlatformVe.ChatResponseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox
  import AgenticAssistantPlatformVe.EcommerceFixtures

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation

  @app :agentic_assistant_platform_ve
  @runtime_config_key :agentic_workflow_runtime_adoption

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

  test "respond_to_user_message/4 stores user and assistant messages through the provider boundary" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.tenant_scope == scope
      assert request.session_public_id == session.public_id
      assert List.first(request.messages).role == "system"
      assert List.last(request.messages).role == "user"
      assert request.metadata["reasoning"].effort == "low"
      assert request.metadata["reasoning"].exclude == true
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
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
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
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    assert result.assistant_message.content_redacted ==
             "Cinta metrica compacta sirve para medir espacios. Confirma stock."
  end

  test "respond_to_user_message/4 preserves safe list markers from assistant output" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      {:ok,
       %Response{
         content:
           "Puedes hacerlo asi:\n1. Mide la pared.\n2. Marca la linea.\n- Verifica el nivel.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 12})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Como uso el nivel?",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    assert result.assistant_message.content_redacted =~ "1. Mide la pared."
    assert result.assistant_message.content_redacted =~ "- Verifica el nivel."
  end

  test "respond_to_user_message/4 preserves dangling assistant openers" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      {:ok,
       %Response{
         content: "Ademas del nivel, te sera util contar con:",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 12})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Que mas necesito?",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    assert result.assistant_message.content_redacted ==
             "Ademas del nivel, te sera util contar con:"
  end

  test "prompt budget mode uses context assembler without provider compaction" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for _index <- 1..15 do
      user_text = String.duplicate("usuario contexto ", 88)
      assistant_text = String.duplicate("asistente contexto ", 78)

      assert {:ok, _result} = Chat.append_user_message(scope, session, user_text)
      assert {:ok, _result} = Chat.append_assistant_message(scope, session, assistant_text)
    end

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["prompt_budget_mode"] == "8k"
      assert request.metadata["workflow_phase"] == "answer"
      refute Enum.any?(request.messages, &(&1.metadata["context_layer"] == "summary"))

      {:ok,
       %Response{
         content: "Continuo con el contexto disponible y puedo seguir ayudando.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Ahora recuerda lo anterior y dame una recomendacion",
               prompt_budget_mode: "8k",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    attempts = Attempts.list_for_session(scope, result.session)
    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == ["answer"]
  end

  test "threshold context assembly avoids provider compaction and preserves existing summary" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    [evaluation_case] = AssistantEvaluation.compaction_cases(prompt_budget_modes: ["8k"])

    for seed_message <- evaluation_case.seed_messages do
      result =
        case seed_message.role do
          "user" -> Chat.append_user_message(scope, session, seed_message.content)
          "assistant" -> Chat.append_assistant_message(scope, session, seed_message.content)
        end

      assert {:ok, _result} = result
    end

    source_end_sequence = length(evaluation_case.seed_messages)

    assert {:ok, _summary} =
             create_agent_memory_summary(
               scope,
               session,
               "Resumen fake fresco que debe seguir disponible para contexto live.",
               source_end_sequence,
               20
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      system_text = Enum.map_join(request.messages, "\n", & &1.content)
      assert system_text =~ "Resumen fake fresco"

      {:ok,
       %Response{
         content: "Sigo con el contexto validado del proveedor live.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Continua con el contexto live",
               prompt_budget_mode: "8k",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    memory_session = AgentMemory.get_session_by_chat_session(scope, result.session)
    assert summary = current_agent_memory_summary(scope, memory_session)
    assert summary.content_redacted =~ "fake fresco"

    attempts = Attempts.list_for_session(scope, result.session)
    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == ["answer"]
  end

  test "post-summary active context avoids repeated threshold compaction" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    [evaluation_case] = AssistantEvaluation.context_smoke_cases(prompt_budget_mode: "8k")

    for seed_message <- evaluation_case.seed_messages do
      result =
        case seed_message.role do
          "user" -> Chat.append_user_message(scope, session, seed_message.content)
          "assistant" -> Chat.append_assistant_message(scope, session, seed_message.content)
        end

      assert {:ok, _result} = result
    end

    assert {:ok, _summary} =
             create_agent_memory_summary(
               scope,
               session,
               "Resumen compatible del contexto antiguo de reparacion del hogar.",
               25,
               32
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"

      assert Enum.any?(
               request.messages,
               &(String.contains?(&1.content, "Resumen compatible") and &1.role == "system")
             )

      assert Enum.any?(
               request.messages,
               &(String.contains?(&1.content, "Volviendo a la poceta") and &1.role == "user")
             )

      {:ok,
       %Response{
         content: "Sigo usando el resumen previo sin compactar otra vez.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 24, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Volviendo a la poceta del bano, que habiamos descartado?",
               prompt_budget_mode: "8k",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    attempts = Attempts.list_for_session(scope, result.session)
    assert Enum.map(attempts, & &1.metadata["workflow_phase"]) == ["answer"]
  end

  test "required budget overflow degrades to latest context and continues the turn" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for _index <- 1..15 do
      assert {:ok, _result} =
               Chat.append_user_message(scope, session, String.duplicate("contexto usuario ", 88))

      assert {:ok, _result} =
               Chat.append_assistant_message(
                 scope,
                 session,
                 String.duplicate("contexto asistente ", 78)
               )
    end

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "answer"
      refute Enum.any?(request.messages, &(&1.metadata["context_layer"] == "summary"))

      {:ok,
       %Response{
         content: "Continuo con el contexto compactado sin repetir preguntas.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 180, output_tokens: 24})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Continua con el contexto",
               prompt_budget_mode: "8k",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    assert result.assistant_message.content_redacted =~ "contexto compactado"

    assert [%{metadata: %{"workflow_phase" => "answer"}} = answer_attempt] =
             Attempts.list_for_session(scope, session)

    assert answer_attempt.status == "succeeded"
  end

  test "stores only selected ordered public cards from the final recommendation contract" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _document}} =
             AgenticAssistantPlatformVe.Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_lavaplatos",
                 name: "Lavaplatos liquido",
                 description: "Producto no ideal mencionado junto a lavamanos"
               )
             )

    assert {:ok, {:inserted, _document}} =
             AgenticAssistantPlatformVe.Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(
                 external_id: "prod_manguera",
                 name: "Manguera flexible lavamanos",
                 description: "Conexion flexible reforzada para lavamanos"
               )
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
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
             "selected_products" => [
               %{"external_id" => selected["external_id"], "sku" => selected["sku"]}
             ]
           }
         }
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco algo para lavamanos",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, 2, fn request, _opts ->
      assert request.session_public_id == session.public_id
      {:error, Error.timeout("temporary")}
    end)

    assert {:error,
            %{user_message: user_message, attempts: attempts, reason: %Error{type: :timeout}}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn _request, _opts ->
      {:error, Error.invalid_request("bad")}
    end)

    assert {:error, %{attempts: [attempt], reason: %Error{type: :invalid_request}}} =
             Chat.respond_to_user_message(scope, session.public_id, "Hola",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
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
             AgenticAssistantPlatformVe.Catalog.upsert_product(
               scope,
               product_setting,
               ecommerce_product(
                 external_id: "prod_hammer",
                 name: "Martillo carpintero",
                 description: "Martillo de uso general"
               )
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert Enum.map(request.messages, & &1.role) == [
               "system",
               "system",
               "system",
               "system",
               "user"
             ]

      assert Enum.map(request.messages, & &1.metadata["context_layer"]) == [
               "final_answer_contract",
               "assistant_voice",
               "runtime_capabilities",
               "grounding_context",
               "recent_transcript"
             ]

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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert Enum.map(request.messages, & &1.role) == [
               "system",
               "system",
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
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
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

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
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
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 tools_enabled: true,
                 use_embeddings: false
               ]
             )

    assert Enum.map(attempts, & &1.status) == ["succeeded", "failed"]
    assert List.last(attempts).error_type == "invalid_request"
  end

  test "planned answers run a bounded planner before the strict final answer" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["reasoning_effort"] == "medium"
      assert request.metadata["reasoning"].exclude == true

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_comparison",
             "comparar opciones recuperadas"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.metadata["reasoning_effort"] == "medium"
      assert request.metadata["reasoning"].exclude == true

      assert Enum.any?(
               request.messages,
               &String.contains?(
                 &1.content,
                 "<normalized_query>comparar opciones recuperadas</normalized_query>"
               )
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
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert result.assistant_message.content_redacted =~
             "Puedo ayudarte a comparar las opciones recuperadas."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "succeeded"]

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer"
           ]
  end

  test "planned_tool_answer OpenRouter native path records planner tool planner final chain metadata" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 1
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_recommendation",
             "regalo util para oficina"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2
      assert Keyword.get(opts, :tools_enabled) == true
      refute Keyword.get(opts, :structured_outputs)

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "<phase>tool_orchestrator</phase>"
      assert workflow_state.content =~ "<tool_objective>regalo util para oficina</tool_objective>"
      assert workflow_state.content =~ "<evidence_gap>catalog_needed</evidence_gap>"

      {:ok,
       %Response{
         content: "No hay evidencia suficiente; el planner debe decidir si pide un dato.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 3

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "No hay evidencia suficiente"
      assert workflow_state.content =~ "<tool_rounds_used>1</tool_rounds_used>"
      refute workflow_state.content =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_recommendation",
             "regalo util para oficina"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 18, output_tokens: 7})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert Keyword.get(opts, :phase_call_index) == 4
      assert Keyword.get(opts, :structured_outputs) == true
      assert Keyword.get(opts, :tools_enabled) == false

      grounding_context =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "grounding_context"))

      assert grounding_context.content =~ "<resumen_de_herramientas>"
      assert grounding_context.content =~ "<conclusion_del_bucle_de_herramientas>"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "Con la evidencia disponible no puedo recomendar un producto concreto todavia.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(scope, session.public_id, "Busco un regalo util",
               workflow_contract: "planned_tool_answer",
               llm_opts: native_openrouter_llm_opts()
             )

    assert result.assistant_message.content_redacted =~
             "no puedo recomendar un producto concreto"

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert Enum.map(result.attempts, & &1.metadata["phase_call_index"]) == [1, 2, 3, 4]
    assert Enum.at(result.attempts, 1).metadata["native_tool_round"] == 1
    assert List.last(result.attempts).metadata["structured_outputs_sent"] == true
  end

  test "planned_tool_answer OpenRouter native widget path persists workflow state snapshots" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Busco un regalo util",
               client_turn_id: "native_workflow_state_snapshots_123",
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
             "product_recommendation",
             "regalo util para oficina"
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :phase_call_index) == 2

      {:ok,
       %Response{
         content: "No hay evidencia suficiente; el planner debe decidir si pide un dato.",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 8})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert Keyword.get(opts, :phase_call_index) == 3

      {:ok,
       %Response{
         content:
           planner_content(
             "final_answer",
             "product_recommendation",
             "regalo util para oficina"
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
             "answer_text" =>
               "Con la evidencia disponible no puedo recomendar un producto concreto todavia.",
             "card_mode" => "none",
             "selected_products" => []
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, completed_turn} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: native_openrouter_llm_opts()
             )

    assert completed_turn.status == "completed"

    assert [_user_message, assistant_message] = Chat.list_recent_messages(scope, session)

    assert assistant_message.content_redacted =~
             "no puedo recomendar un producto concreto"

    snapshots = WorkflowStateSnapshots.list_for_turn(scope, completed_turn)

    assert Enum.map(snapshots, & &1.phase) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert Enum.map(snapshots, & &1.phase_index) == [1, 2, 3, 4]
    assert Enum.all?(snapshots, & &1.chat_turn_workflow_step_id)
    assert Enum.all?(snapshots, & &1.llm_attempt_id)
    assert Enum.all?(snapshots, &(byte_size(&1.state_hash) == 64))

    assert Enum.map(snapshots, & &1.metadata["phase_index"]) == [1, 2, 3, 4]

    assert Enum.map(snapshots, & &1.metadata["state_hash"]) ==
             Enum.map(snapshots, & &1.state_hash)

    planner_snapshot = hd(snapshots)
    tool_snapshot = Enum.at(snapshots, 1)
    final_snapshot = List.last(snapshots)

    assert planner_snapshot.snapshot["workflow_contract"] == "planned_tool_answer"
    assert planner_snapshot.snapshot["last_planner_decision"]["turn_action"] == "tool_assessment"

    assert planner_snapshot.snapshot["last_planner_decision"]["tool_objective"] ==
             "regalo util para oficina"

    assert planner_snapshot.snapshot["last_planner_decision"]["evidence_gap"] ==
             "catalog_needed"

    assert [%{"round_index" => 1, "tool_loop_conclusion" => conclusion}] =
             tool_snapshot.snapshot["tool_progress"]

    assert conclusion =~ "No hay evidencia suficiente"
    assert final_snapshot.snapshot["terminal"]["answer_source"] == "final_provider"
    assert final_snapshot.snapshot["terminal"]["card_mode"] == "none"
    assert final_snapshot.snapshot["terminal"]["selected_product_count"] == 0

    attempts = Attempts.list_for_session(scope, session)

    assert Enum.map(attempts, & &1.metadata["workflow_state_phase_index"]) == [1, 2, 3, 4]

    assert Enum.map(attempts, & &1.metadata["workflow_state_hash"]) ==
             Enum.map(snapshots, & &1.state_hash)

    assert Enum.map(attempts, & &1.metadata["workflow_state_snapshot_phase"]) ==
             Enum.map(snapshots, & &1.phase)

    assert Enum.all?(attempts, &is_integer(&1.metadata["workflow_state_snapshot_id"]))
  end

  test "planned workflow lets the planner complete simple greetings without final answer requests" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content("answer_now", "none", "", "Hola, dime que necesitas y te ayudo."),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 8})
       }}
    end)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "planned_greeting_fast_path_123"
             )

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

    assert [_user_message, assistant_message] = Chat.list_recent_messages(scope, session)
    assert assistant_message.content_redacted =~ "Hola"
    assert assistant_message.metadata["provider"] == "mock"
    assert assistant_message.metadata["model"] == "fake:test"

    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "succeeded"
    assert attempt.metadata["workflow_phase"] == "planner"

    assert [planner_step, answer_step] = Chat.list_workflow_steps(scope, completed_turn)
    assert planner_step.stage == "planner"
    assert planner_step.status == "succeeded"
    refute Map.has_key?(planner_step.metadata, "planner_source")
    refute Map.has_key?(planner_step.metadata, "reason")
    assert answer_step.stage == "answer"
    assert answer_step.metadata["answer_source"] == "planner_simple_answer"
  end

  test "planned workflow asks for currency clarification from planner before RAG when price is ambiguous" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "product_recommendation",
             "opciones buenas con presupuesto indicado",
             "Cuando dices ese monto, te refieres a USD o a bolivares?"
           ),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Muestrame opciones buenas por menos de 15",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["planner"]
    assert result.grounding_context == nil
    assert result.retrieval_trace == nil
    assert result.assistant_message.content_redacted =~ "USD"
    assert result.assistant_message.content_redacted =~ "bolivares"
    assert result.assistant_message.metadata["provider"] == "mock"
  end

  test "planned workflow carries planner price filters into the final answer without legacy server tools" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_recommendation",
             "opciones por menos de 15 USD ordenadas por precio"
           ),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"

      planner_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "planner_state"))

      assert planner_state.content =~ "opciones por menos de 15 USD"

      workflow_state =
        Enum.find(request.messages, &(&1.metadata["context_layer"] == "workflow_state"))

      assert workflow_state.content =~ "<phase>final_answer</phase>"
      assert workflow_state.content =~ "opciones por menos de 15 USD"

      refute Enum.any?(
               request.messages,
               &String.contains?(&1.content, "<evidencia_del_catalogo>")
             )

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No tengo evidencia suficiente para confirmar opciones por debajo de 15 USD.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Busca opciones por menos de 15 USD y ordenalas por precio.",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer"
           ]

    assert result.assistant_message.content_redacted =~ "evidencia suficiente"
  end

  test "planned workflow lets the planner ask for missing compatibility details before RAG" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content(
             "needs_clarification",
             "product_recommendation",
             "repuesto compatible",
             "Para confirmarlo con evidencia necesito el modelo exacto, marca y, si lo tienes, SKU o medidas del repuesto."
           ),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Necesito un repuesto compatible con un modelo que no mencione todavia.",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == ["planner"]
    assert result.grounding_context == nil
    assert result.retrieval_trace == nil
    assert result.assistant_message.content_redacted =~ "modelo exacto"
    assert result.assistant_message.content_redacted =~ "SKU"
    assert result.assistant_message.metadata["provider"] == "mock"
  end

  test "planned workflow ignores non-price partial price filter noise from planner" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           planner_content(
             "tool_assessment",
             "product_recommendation",
             "regalo para evento familiar"
           ),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" =>
               "No tengo evidencia suficiente para recomendar algo concreto con el catalogo conectado.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, result} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Puedes sugerirme algo para un evento familiar?",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert Enum.map(result.attempts, & &1.metadata["workflow_phase"]) == [
             "planner",
             "final_answer"
           ]

    assert result.assistant_message.content_redacted =~ "evidencia suficiente"
  end

  test "planned workflow fails visibly after invalid planner contract" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, 2, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "turn_action" => "tool_assessment",
             "catalog_intent" => "product_recommendation",
             "answer_text" => ""
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:error, %{attempts: [attempt, retry_attempt], reason: %Error{} = error}} =
             Chat.respond_to_user_message(
               scope,
               session.public_id,
               "Puedes recomendarme algo con buen precio?",
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 use_embeddings: false
               ]
             )

    assert error.type == :invalid_response
    assert error.metadata["contract_failure"] == "invalid_shape"
    assert attempt.status == "failed"
    assert attempt.error_type == "invalid_response"
    assert attempt.metadata["contract_failure"] == "invalid_shape"
    assert attempt.metadata["response_retry_decision"] == "route_retry"
    assert retry_attempt.status == "failed"
    assert retry_attempt.error_type == "invalid_response"
    assert retry_attempt.metadata["contract_failure"] == "invalid_shape"
    assert retry_attempt.metadata["retry_policy"] == "structured_contract_retry"

    assert [%{role: "user"}] = Chat.list_recent_messages(scope, session)
  end

  test "widget planned turn fails and records audit metadata after invalid planner contract" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)
    invalid_planner_output = "El plan no es JSON para user@example.com"

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Puedes recomendarme algo?",
               client_turn_id: "planner_contract_failure_widget_123"
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, 2, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content: invalid_planner_output,
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:error, %{turn: failed_turn, reason: %Error{} = error}} =
             Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 workflow_contract: "planned_tool_answer",
                 use_embeddings: false
               ]
             )

    assert error.type == :invalid_response
    assert error.metadata["contract_failure"] == "invalid_json"
    assert error.metadata["planner_output_length"] == String.length(invalid_planner_output)
    assert failed_turn.status == "failed"
    assert failed_turn.public_status == "failed"
    assert failed_turn.error_type == "invalid_response"

    assert [%{role: "user"}] = Chat.list_recent_messages(scope, session)

    assert [attempt, retry_attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "failed"
    assert attempt.error_type == "invalid_response"
    assert attempt.metadata["contract_failure"] == "invalid_json"
    assert attempt.metadata["response_retry_decision"] == "route_retry"
    assert attempt.metadata["planner_output_excerpt_redacted"] =~ "[EMAIL]"
    refute attempt.metadata["planner_output_excerpt_redacted"] =~ "user@example.com"
    assert retry_attempt.status == "failed"
    assert retry_attempt.error_type == "invalid_response"
    assert retry_attempt.metadata["contract_failure"] == "invalid_json"
    assert retry_attempt.metadata["retry_policy"] == "structured_contract_retry"
    assert retry_attempt.metadata["planner_output_excerpt_redacted"] =~ "[EMAIL]"
    refute retry_attempt.metadata["planner_output_excerpt_redacted"] =~ "user@example.com"

    assert [planner_step] = Chat.list_workflow_steps(scope, failed_turn)
    assert planner_step.stage == "planner"
    assert planner_step.status == "failed"
    assert planner_step.metadata["contract_failure"] == "invalid_json"
    assert planner_step.metadata["planner_output_length"] == String.length(invalid_planner_output)
  end

  test "widget turn evaluation overrides use supplied workflow attrs" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Compara estas opciones",
               client_turn_id: "widget_turn_eval_override_123",
               enqueue?: false
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_comparison", "comparar opciones"),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 5})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "Puedo comparar las opciones recuperadas.",
             "card_mode" => "none",
             "selected_citation_keys" => []
           }),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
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

    assert ["planner", "final_answer"] =
             scope
             |> Attempts.list_for_session(session)
             |> Enum.map(& &1.metadata["workflow_phase"])
  end

  test "planned answers fall back only after a runtime route failure" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.model == "openai/gpt-oss-120b"

      {:ok,
       %Response{
         content: planner_content("final_answer", "product_recommendation", "recomendacion"),
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 10, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
      assert request.model == "openai/gpt-oss-120b"
      {:error, Error.timeout("primary timed out")}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"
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
               workflow_contract: "planned_tool_answer",
               llm_opts: [
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 route_ids: [
                   "openrouter/openai/gpt-oss-120b",
                   "openrouter/openai/gpt-oss-20b"
                 ],
                 use_embeddings: false,
                 skip_budget: true
               ]
             )

    assert result.assistant_message.content_redacted =~
             "Respuesta desde la ruta de respaldo."

    assert Enum.map(result.attempts, & &1.status) == ["succeeded", "failed", "succeeded"]

    assert Enum.map(result.attempts, & &1.model) == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b"
           ]
  end

  defp planner_content(turn_action, catalog_intent, normalized_query, answer_text \\ "") do
    Jason.encode!(%{
      "turn_action" => turn_action,
      "catalog_intent" => catalog_intent,
      "normalized_query" => normalized_query,
      "answer_text" => answer_text,
      "tool_objective" => default_tool_objective(turn_action, normalized_query),
      "evidence_gap" => default_evidence_gap(turn_action)
    })
  end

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

  defp current_agent_memory_summary(scope, memory_session) do
    scope
    |> AgentMemory.list_session_summaries(memory_session, status: "current", limit: 1)
    |> List.first()
  end

  defp default_tool_objective("tool_assessment", normalized_query), do: normalized_query
  defp default_tool_objective(_turn_action, _normalized_query), do: ""

  defp default_evidence_gap("tool_assessment"), do: "catalog_needed"
  defp default_evidence_gap(_turn_action), do: "none"

  defp native_openrouter_llm_opts(extra \\ []) do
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

  defp enable_assignment_runtime!(scope) do
    {:ok, runtime_scope} = RuntimeScope.from_tenant_scope(scope)
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment_fixture(runtime_scope, version, "storefront",
      environment: "staging",
      rollout_scope: "assignment_live"
    )

    live_provider_eval_fixture(runtime_scope, workflow, version,
      environment: "staging",
      rollout_scope: "assignment_live"
    )

    Application.put_env(@app, @runtime_config_key,
      enabled: true,
      strategy: "percentage",
      percentage: 100,
      environment: "staging",
      rollout_scope: "assignment_live"
    )

    runtime_scope
  end

  defp restore_runtime_adoption_config(_context) do
    original = Application.get_env(@app, @runtime_config_key)

    on_exit(fn ->
      if is_nil(original) do
        Application.delete_env(@app, @runtime_config_key)
      else
        Application.put_env(@app, @runtime_config_key, original)
      end
    end)

    :ok
  end
end
