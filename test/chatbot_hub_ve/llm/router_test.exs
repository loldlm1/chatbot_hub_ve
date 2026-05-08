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

  defp request_fixture do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
    })
  end
end
