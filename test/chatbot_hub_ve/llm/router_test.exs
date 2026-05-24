defmodule ChatbotHubVe.LLM.RouterTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response

  test "routes to the configured fake provider by default" do
    request = request_fixture()

    assert {:ok, route} = LLM.prepare(request)
    assert route.provider_name == "fake"
    assert route.model == "fake:test"

    assert {:ok, %Response{} = response} = LLM.complete(request)
    assert response.provider == "fake"
    assert response.model == "fake:test"
  end

  test "returns typed configuration errors for unknown providers" do
    request = request_fixture()

    assert {:error, %Error{type: :configuration_error, retryable: false}} =
             LLM.prepare(request, provider: :missing)
  end

  test "uses the first configured OpenRouter model when OpenRouter is selected" do
    request = request_fixture()

    assert {:ok, route} = LLM.prepare(request, provider: :openrouter)
    assert route.provider_name == "openrouter"
    assert route.model == "openai/gpt-oss-120b"
    assert route.request.max_output_tokens == 4_096
  end

  test "rejects disallowed OpenRouter models before network calls" do
    request = %{request_fixture() | model: "auto"}

    assert {:error, %Error{type: :configuration_error}} =
             LLM.prepare(request, provider: :openrouter)
  end

  test "uses the first configured Cerebras model when Cerebras is selected" do
    request = request_fixture()

    assert {:ok, route} = LLM.prepare(request, provider: :cerebras)
    assert route.provider_name == "cerebras"
    assert route.model == "gpt-oss-120b"
    assert route.request.max_output_tokens == 2_000
  end

  test "rejects disallowed Cerebras models before network calls" do
    request = %{request_fixture() | model: "auto"}

    assert {:error, %Error{type: :configuration_error}} =
             LLM.prepare(request, provider: :cerebras)
  end

  defp request_fixture do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
    })
  end
end
