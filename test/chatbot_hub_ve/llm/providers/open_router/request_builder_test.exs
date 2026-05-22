defmodule ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilder
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.Chat.RecommendationPresentation

  test "builds privacy-safe OpenRouter JSON with model fallbacks" do
    scope = scope_fixture()

    request =
      Request.new!(scope, %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
        metadata: %{
          "grounding" => %{"trace_public_id" => "rag_trace_123"},
          "token" => "must not appear"
        }
      })

    assert {:ok, body} = RequestBuilder.build(request)

    assert body["models"] == [
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b",
             "google/gemma-4-26b-a4b-it"
           ]

    assert body["messages"] == [
             %{"role" => "system", "content" => "Sistema"},
             %{"role" => "user", "content" => "Hola"}
           ]

    assert body["max_completion_tokens"] == 500
    assert body["reasoning"] == %{effort: "low", exclude: true}
    assert body["provider"].data_collection == "deny"
    assert body["provider"].require_parameters
    assert body["provider"].sort == "price"
    assert body["provider"].max_price == %{prompt: 0.15, completion: 0.75}
    assert body["metadata"]["session_public_id"] == "chat_sess_public"
    assert body["metadata"]["tenant_public_id"] == scope.tenant_public_id
    assert body["metadata"]["retrieval_trace_public_id"] == "rag_trace_123"
    refute inspect(body) =~ "must not appear"
  end

  test "rejects unplanned models" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:error, %Error{type: :configuration_error}} =
             RequestBuilder.build(request, models: ["auto"])
  end

  test "rejects compatibility-only routes that do not satisfy the strict runtime contract" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:error, %Error{type: :configuration_error, metadata: metadata}} =
             RequestBuilder.build(request, models: ["openai/gpt-oss-20b:free"])

    assert metadata["missing_capabilities"] == ["structured_outputs", "response_format"]
  end

  test "adds read-only tools only when enabled" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} = RequestBuilder.build(request, tools_enabled: true)
    assert [%{"function" => %{"name" => "search_products"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    refute inspect(body["tools"]) =~ "checkout"
  end

  test "uses request-level reasoning policy when present" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Compara estos productos")],
        metadata: %{"reasoning" => %{effort: "medium", exclude: true}}
      })

    assert {:ok, body} = RequestBuilder.build(request)
    assert body["reasoning"] == %{effort: "medium", exclude: true}
  end

  test "omits reasoning when explicitly disabled for compatibility smokes" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{"reasoning" => %{effort: "medium", exclude: true}}
      })

    assert {:ok, body} = RequestBuilder.build(request, reasoning: false)
    refute Map.has_key?(body, "reasoning")
  end

  test "does not serialize the internal provider routing option as provider policy" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} = RequestBuilder.build(request, provider: :openrouter)
    assert is_map(body["provider"])
    assert body["provider"].data_collection == "deny"
  end

  test "uses explicit provider_policy for compatibility smokes" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    provider_policy = %{
      allow_fallbacks: true,
      require_parameters: false,
      sort: "price",
      max_price: %{prompt: 0.0, completion: 0.0}
    }

    assert {:ok, body} = RequestBuilder.build(request, provider_policy: provider_policy)
    assert body["provider"] == provider_policy
  end

  test "serializes strict response format and omits tools for structured outputs" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} = RequestBuilder.build(request, tools_enabled: true)
    assert body["response_format"]["type"] == "json_schema"
    assert body["response_format"]["json_schema"]["strict"] == true
    refute Map.has_key?(body, "tools")
    refute Map.has_key?(body, "tool_choice")

    assert body["response_format"]["json_schema"]["schema"]["required"] == [
             "answer_text",
             "card_mode",
             "selected_products"
           ]
  end
end
