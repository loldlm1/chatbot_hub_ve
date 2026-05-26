defmodule ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.OrchestrationDecision
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.OpenRouter.RequestBuilder
  alias ChatbotHubVe.LLM.Request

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

    assert body["max_tokens"] == 4_096
    refute Map.has_key?(body, "max_completion_tokens")
    assert body["reasoning"] == %{effort: "low", exclude: false}
    assert body["provider"].data_collection == "deny"
    assert body["provider"].require_parameters
    assert body["provider"].sort == %{by: "price", partition: "model"}
    assert body["provider"].preferred_min_throughput == %{p90: 50}
    refute Map.has_key?(body["provider"], :strategy)
    refute Map.has_key?(body["provider"], "strategy")
    refute Map.has_key?(body["provider"], :max_price)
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
    assert [%{"function" => %{"name" => "search_catalog"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    refute inspect(body["tools"]) =~ "checkout"
  end

  test "uses request-level reasoning policy when present" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Compara estos productos")],
        metadata: %{"reasoning" => %{effort: "medium"}}
      })

    assert {:ok, body} = RequestBuilder.build(request)
    assert body["reasoning"] == %{effort: "medium", exclude: false}
  end

  test "applies route-level phase reasoning effort overrides" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Planifica la respuesta")],
        metadata: %{
          "workflow_phase" => "planner",
          "reasoning" => %{effort: "medium", exclude: false}
        }
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               reasoning_effort_overrides: %{"planner" => "low"}
             )

    assert body["reasoning"] == %{effort: "low", exclude: false}
  end

  test "uses explicit OpenRouter token budget without serializing unsupported aliases" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        max_output_tokens: 900,
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} = RequestBuilder.build(request, max_completion_tokens: 700)
    assert body["max_tokens"] == 700
    refute Map.has_key?(body, "max_completion_tokens")

    assert {:ok, body} = RequestBuilder.build(request, max_tokens: 1_200)
    assert body["max_tokens"] == 1_200
    refute Map.has_key?(body, "max_completion_tokens")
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
    refute Map.has_key?(body, "structured_outputs")

    assert body["response_format"]["json_schema"]["schema"]["required"] == [
             "answer_text",
             "card_mode",
             "selected_products"
           ]

    refute inspect(body["response_format"]) =~ "maxItems"
  end

  test "can admit tools with strict response format without forcing parallel tool calls" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Busca productos actuales")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               tools_enabled: true,
               allow_tools_with_response_format: true
             )

    assert body["response_format"]["json_schema"]["strict"] == true
    assert [%{"function" => %{"name" => "search_catalog"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    refute Map.has_key?(body, "parallel_tool_calls")

    assert {:ok, body} =
             RequestBuilder.build(request,
               tools_enabled: true,
               allow_tools_with_response_format: true,
               parallel_tool_calls: false
             )

    assert body["parallel_tool_calls"] == false
  end

  test "serializes documented OpenRouter strict native tool request shape" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Busca productos actuales")],
        metadata: %{"response_format" => OrchestrationDecision.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               tools_enabled: true,
               tool_choice: "auto",
               allow_tools_with_response_format: true,
               structured_outputs: true,
               provider_policy: %{require_parameters: true},
               reasoning: %{effort: "medium", exclude: false}
             )

    assert body["response_format"]["json_schema"]["name"] == "native_orchestration_stop"
    assert body["response_format"]["json_schema"]["strict"] == true
    assert body["structured_outputs"] == true
    assert [%{"function" => %{"name" => "search_catalog"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    assert body["provider"][:require_parameters] == true
    assert body["reasoning"] == %{effort: "medium", exclude: false}
    refute Map.has_key?(body, "parallel_tool_calls")
  end

  test "serializes Phase 42 tool-only orchestrator request shape" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Busca productos actuales")],
        metadata: %{"workflow_phase" => "tool_orchestrator"}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               tools_enabled: true,
               tool_choice: "auto",
               provider_policy: %{require_parameters: true},
               reasoning: %{effort: "medium", exclude: false}
             )

    assert [%{"function" => %{"name" => "search_catalog"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    refute Map.has_key?(body, "response_format")
    refute Map.has_key?(body, "structured_outputs")
    assert body["provider"][:require_parameters] == true
    assert body["reasoning"] == %{effort: "medium", exclude: false}
  end

  test "serializes documented OpenRouter strict final request shape" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Responde desde evidencia")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               structured_outputs: true,
               tool_choice: "none",
               allow_tool_choice_without_tools: true
             )

    assert body["response_format"]["json_schema"]["strict"] == true
    assert body["structured_outputs"] == true
    assert body["tool_choice"] == "none"
    refute Map.has_key?(body, "tools")
  end
end
