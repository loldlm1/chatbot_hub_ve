defmodule AgenticAssistantPlatformVe.ChatStreamResponseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.LLM.Usage

  setup :verify_on_exit!
  setup :restore_runtime_adoption_config

  test "respond_to_user_message_stream/4 stores final assistant message after completion" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :stream, fn request, _opts ->
      assert request.tenant_scope == scope
      assert request.session_public_id == session.public_id

      response = %Response{
        content: "Claro, te ayudo con productos disponibles sin inventar datos.",
        provider: "mock",
        model: request.model,
        usage: Usage.new(%{input_tokens: 20, output_tokens: 12}),
        metadata: %{"streamed" => true}
      }

      {:ok, [StreamEvent.started(), StreamEvent.delta("Claro"), StreamEvent.completed(response)]}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Busco zapatos",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    events = Enum.to_list(stream)
    assert Enum.map(events, & &1.type) == [:started, :delta, :completed]

    assert [user_message, assistant_message] = Chat.list_recent_messages(scope, session)
    assert user_message.role == "user"
    assert assistant_message.role == "assistant"
    assert assistant_message.content_redacted =~ "Claro"

    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "succeeded"
    assert attempt.assistant_message_id == assistant_message.id
  end

  test "provider stream failures do not store partial assistant messages" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :stream, fn _request, _opts ->
      {:ok,
       [StreamEvent.started(), StreamEvent.delta("Parcial"), StreamEvent.failed(Error.timeout())]}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Hola",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    events = Enum.to_list(stream)
    assert Enum.map(events, & &1.type) == [:started, :delta, :failed]

    assert [%{role: "user"}] = Chat.list_recent_messages(scope, session)
    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "failed"
    assert attempt.error_type == "timeout"
  end

  test "interrupted stream consumers close the started attempt" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :stream, fn request, _opts ->
      response = %Response{
        content: "Respuesta final que no sera consumida.",
        provider: "mock",
        model: request.model,
        usage: Usage.new(%{input_tokens: 20, output_tokens: 12})
      }

      {:ok,
       [StreamEvent.started(), StreamEvent.delta("Parcial"), StreamEvent.completed(response)]}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Hola",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider
               ]
             )

    assert [%StreamEvent{type: :started}] = Enum.take(stream, 1)

    assert [%{role: "user"}] = Chat.list_recent_messages(scope, session)
    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "failed"
    assert attempt.error_type == "stream_aborted"
  end

  test "agentic buffered streams emit safe tool progress before completion" do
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
      {:ok,
       %Response{
         content: "El martillo carpintero sirve para uso general.",
         provider: "mock",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 10})
       }}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Busco un martillo",
               llm_opts: [
                 provider: :mock,
                 provider_module: AgenticAssistantPlatformVe.LLM.MockProvider,
                 tools_enabled: true,
                 use_embeddings: false
               ]
             )

    events = Enum.to_list(stream)
    assert Enum.map(events, & &1.type) == [:started, :tool_call_delta, :completed]

    assert %{
             "tool_calls" => [%{"function" => %{"name" => "search_products"}}]
           } = Enum.at(events, 1).metadata
  end

  test "planned buffered streams include planner-authored tool activity text" do
    scope = scope_fixture()
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)
    product_setting = connection_setting_fixture(scope)

    assert {:ok, {:inserted, _product}} =
             AgenticAssistantPlatformVe.Catalog.upsert_product(
               scope,
               product_setting,
               ecommerce_product(
                 external_id: "prod_native_hammer",
                 name: "Martillo nativo",
                 description: "Martillo de uso general"
               )
             )

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "initial_plan"
      assert Keyword.get(opts, :structured_outputs) == true

      {:ok,
       %Response{
         content:
           planner_content("tool_assessment", "",
             catalog_intent: "product_recommendation",
             normalized_query: "martillo",
             tool_activity_text: "Estoy revisando opciones del catalogo."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 12, output_tokens: 6})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, opts ->
      assert request.metadata["workflow_phase"] == "tool_orchestrator"
      assert Keyword.get(opts, :tool_activity_text) == "Estoy revisando opciones del catalogo."

      {:ok,
       %Response{
         content: "",
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 14, output_tokens: 5}),
         tool_calls: [
           %{
             "id" => "call_search_catalog",
             "type" => "function",
             "function" => %{
               "name" => "search_catalog",
               "arguments" => ~s({"query":"martillo","limit":3})
             }
           }
         ]
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "planner"
      assert request.metadata["planner_stage"] == "terminal_decision"

      {:ok,
       %Response{
         content:
           planner_content("final_answer", "",
             catalog_intent: "product_recommendation",
             normalized_query: "martillo",
             planner_stage_echo: "terminal_decision",
             evidence_judgement: "answer_ready",
             evidence_fit_reason: "La evidencia recuperada coincide con martillo."
           ),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 16, output_tokens: 4})
       }}
    end)

    expect(AgenticAssistantPlatformVe.LLM.MockProvider, :complete, fn request, _opts ->
      assert request.metadata["workflow_phase"] == "final_answer"

      {:ok,
       %Response{
         content:
           Jason.encode!(%{
             "answer_text" => "El martillo nativo es una opcion recuperada.",
             "card_mode" => "recommended",
             "selected_products" => [%{"external_id" => "prod_native_hammer"}]
           }),
         provider: "openrouter",
         model: request.model,
         usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
       }}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Busco un martillo",
               workflow_contract: "planned_tool_answer",
               rag_opts: [use_embeddings: false, live_facts: false],
               llm_opts: native_llm_opts(max_native_tool_rounds: 1, use_embeddings: false)
             )

    events = Enum.to_list(stream)
    assert Enum.map(events, & &1.type) == [:started, :tool_call_delta, :completed]

    assert %{"tool_activity_text" => "Estoy revisando opciones del catalogo."} =
             Enum.at(events, 1).metadata

    assert Enum.any?(
             Enum.at(events, 1).metadata["tool_calls"],
             &match?(%{"function" => %{"name" => "search_catalog"}}, &1)
           )

    [planner_attempt | _rest] = Attempts.list_for_session(scope, session)
    assert planner_attempt.metadata["planner_stage"] == "initial_plan"

    assert planner_attempt.metadata["tool_activity_text"] ==
             "Estoy revisando opciones del catalogo."
  end

  defp native_llm_opts(extra) do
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

  defp planner_content(turn_action, answer_text, opts) do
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
      "evidence_fit_reason" => Keyword.get(opts, :evidence_fit_reason, ""),
      "memory_patch" => %{}
    })
  end

  defp default_tool_objective("tool_assessment", opts),
    do: Keyword.get(opts, :normalized_query, "")

  defp default_tool_objective(_turn_action, _opts), do: ""

  defp default_evidence_gap("tool_assessment"), do: "catalog_needed"
  defp default_evidence_gap(_turn_action), do: "none"
end
