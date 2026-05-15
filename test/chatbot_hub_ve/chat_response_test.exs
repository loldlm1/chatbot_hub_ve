defmodule ChatbotHubVe.ChatResponseTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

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
end
