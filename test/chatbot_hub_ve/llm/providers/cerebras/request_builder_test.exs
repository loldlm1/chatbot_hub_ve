defmodule ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilder
  alias ChatbotHubVe.LLM.Request

  test "builds strict OpenAI-compatible Cerebras JSON" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "gpt-oss-120b",
        messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} = RequestBuilder.build(request, tools_enabled: true)

    assert body["model"] == "gpt-oss-120b"
    refute Map.has_key?(body, "models")
    refute Map.has_key?(body, "provider")
    assert body["stream"] == false
    assert body["reasoning_effort"] == "low"
    assert body["reasoning_format"] == "hidden"
    assert body["response_format"]["type"] == "json_schema"
    refute inspect(body["response_format"]) =~ "maxItems"
    refute inspect(body["response_format"]) =~ "maxLength"
    refute inspect(body["response_format"]) =~ "minLength"
    refute Map.has_key?(body, "tools")
    refute Map.has_key?(body, "tool_choice")
    refute Map.has_key?(body, "parallel_tool_calls")
  end

  test "sends tools only when strict response_format is not present" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "gpt-oss-120b",
        messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
      })

    assert {:ok, body} = RequestBuilder.build(request, tools_enabled: true)

    refute Map.has_key?(body, "response_format")
    assert [%{"function" => %{"name" => "search_products"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    assert body["parallel_tool_calls"] == false
  end

  test "omits reasoning when explicitly disabled" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} = RequestBuilder.build(request, reasoning: false)
    refute Map.has_key?(body, "reasoning_effort")
    assert body["reasoning_format"] == "hidden"
  end

  test "rejects models that do not satisfy the strict runtime contract" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-20b:free",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:error, %Error{type: :configuration_error, metadata: metadata}} =
             RequestBuilder.build(request)

    assert metadata["missing_capabilities"] == ["structured_outputs", "response_format"]
  end
end
