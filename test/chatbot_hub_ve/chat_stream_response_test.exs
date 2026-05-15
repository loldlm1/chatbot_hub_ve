defmodule ChatbotHubVe.ChatStreamResponseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  test "respond_to_user_message_stream/4 stores final assistant message after completion" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    expect(ChatbotHubVe.LLM.MockProvider, :stream, fn request, _opts ->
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
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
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

    expect(ChatbotHubVe.LLM.MockProvider, :stream, fn _request, _opts ->
      {:ok,
       [StreamEvent.started(), StreamEvent.delta("Parcial"), StreamEvent.failed(Error.timeout())]}
    end)

    assert {:ok, %{stream: stream}} =
             Chat.respond_to_user_message_stream(scope, session.public_id, "Hola",
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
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

    expect(ChatbotHubVe.LLM.MockProvider, :stream, fn request, _opts ->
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
               llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
             )

    assert [%StreamEvent{type: :started}] = Enum.take(stream, 1)

    assert [%{role: "user"}] = Chat.list_recent_messages(scope, session)
    assert [attempt] = Attempts.list_for_session(scope, session)
    assert attempt.status == "failed"
    assert attempt.error_type == "stream_aborted"
  end
end
