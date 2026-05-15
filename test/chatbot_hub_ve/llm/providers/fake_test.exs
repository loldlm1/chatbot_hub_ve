defmodule ChatbotHubVe.LLM.Providers.FakeTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.Fake
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response

  test "returns deterministic Spanish e-commerce support content without live-fact claims" do
    request = request_fixture()

    assert {:ok, %Response{} = response} = Fake.complete(request, [])
    assert response.provider == "fake"
    assert response.model == "fake:test"
    assert response.content =~ "Gracias por escribir"
    assert response.content =~ "no voy a inventar"
    assert response.content =~ "stock"

    assert response.metadata == %{
             "deterministic" => true,
             "recommendation_presentation" => %{
               "mode" => "none",
               "selected_citation_keys" => []
             }
           }

    assert response.usage.input_tokens > 0
    assert response.usage.output_tokens > 0
  end

  test "can simulate typed provider failures" do
    request = request_fixture()

    assert {:error, %Error{type: :timeout, retryable: true}} =
             Fake.complete(request, simulate_error: :timeout)

    request = %{request | metadata: %{"simulate_error" => "invalid_request"}}

    assert {:error, %Error{type: :invalid_request, retryable: false}} = Fake.complete(request, [])
  end

  test "bounds fake content by max output token estimate" do
    request = request_fixture(max_output_tokens: 4)

    assert {:ok, response} = Fake.complete(request, [])
    assert String.length(response.content) <= 16
  end

  defp request_fixture(attrs \\ []) do
    scope = scope_fixture()

    Request.new!(scope, %{
      session_public_id: "chat_sess_123",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
      model: "fake:test",
      max_output_tokens: Keyword.get(attrs, :max_output_tokens, 240),
      metadata: Keyword.get(attrs, :metadata, %{})
    })
  end
end
