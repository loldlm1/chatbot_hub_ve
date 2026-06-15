defmodule AgenticAssistantPlatformVe.LLM.RouterTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response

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

  test "allows internal validation callers to prepare uncataloged OpenRouter models" do
    request = %{request_fixture() | model: "new-provider/new-model"}

    assert {:ok, route} =
             LLM.prepare(request,
               provider: :openrouter,
               skip_model_catalog_validation: true
             )

    assert route.provider_name == "openrouter"
    assert route.model == "new-provider/new-model"
  end

  defp request_fixture do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
    })
  end
end
