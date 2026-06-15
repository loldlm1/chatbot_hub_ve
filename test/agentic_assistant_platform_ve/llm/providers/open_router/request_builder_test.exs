defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RequestBuilderTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RequestBuilder
  alias AgenticAssistantPlatformVe.LLM.Request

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
    assert body["reasoning"] == %{effort: "low", exclude: true}
    assert body["provider"].data_collection == "deny"
    assert body["provider"].require_parameters
    refute Map.has_key?(body["provider"], :sort)
    refute Map.has_key?(body["provider"], :preferred_min_throughput)
    refute Map.has_key?(body["provider"], :order)
    refute Map.has_key?(body["provider"], :only)
    refute Map.has_key?(body["provider"], :profile)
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

  test "allows internal validation callers to bypass static catalog validation" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "new-provider/new-model",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               models: ["new-provider/new-model"],
               skip_model_catalog_validation: true
             )

    assert body["models"] == ["new-provider/new-model"]
  end

  test "rejects routes outside the validated OpenRouter catalog" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:error, %Error{type: :configuration_error, metadata: metadata}} =
             RequestBuilder.build(request, models: ["openai/gpt-oss-20b:free"])

    assert metadata["model"] == "openai/gpt-oss-20b:free"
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
    refute Map.has_key?(body, "plugins")
  end

  test "uses request-level reasoning policy when present" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Compara estos productos")],
        metadata: %{"reasoning" => %{effort: "medium"}}
      })

    assert {:ok, body} = RequestBuilder.build(request)
    assert body["reasoning"] == %{effort: "medium", exclude: true}
  end

  test "applies route-level phase reasoning effort overrides" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Planifica la respuesta")],
        metadata: %{
          "workflow_phase" => "planner",
          "reasoning" => %{effort: "medium"}
        }
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               reasoning_effort_overrides: %{"planner" => "low"}
             )

    assert body["reasoning"] == %{effort: "low", exclude: true}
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

  test "strips internal provider ranking metadata before sending to OpenRouter" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Hola")]
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               provider_policy: %{
                 require_parameters: true,
                 profile: "weighted",
                 degraded_from_profile: "weighted",
                 order: ["deepinfra"],
                 only: ["deepinfra"],
                 score_explanations: %{"deepinfra" => %{"weighted_score" => "100"}}
               }
             )

    assert body["provider"] == %{
             require_parameters: true,
             order: ["deepinfra"],
             only: ["deepinfra"]
           }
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
    assert body["plugins"] == [%{"id" => "response-healing"}]

    assert body["response_format"]["json_schema"]["schema"]["required"] == [
             "answer_text",
             "card_mode",
             "selected_products"
           ]

    selected_product_schema =
      get_in(body, [
        "response_format",
        "json_schema",
        "schema",
        "properties",
        "selected_products",
        "items"
      ])

    assert selected_product_schema["required"] == ["external_id", "sku"]

    assert get_in(selected_product_schema, ["properties", "external_id", "type"]) == [
             "string",
             "null"
           ]

    assert get_in(selected_product_schema, ["properties", "sku", "type"]) == [
             "string",
             "null"
           ]

    refute inspect(body["response_format"]) =~ "maxItems"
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
               reasoning: %{effort: "medium", exclude: true}
             )

    assert [%{"function" => %{"name" => "search_catalog"}} | _] = body["tools"]
    assert body["tool_choice"] == "auto"
    refute Map.has_key?(body, "response_format")
    refute Map.has_key?(body, "structured_outputs")
    refute Map.has_key?(body, "plugins")
    assert body["provider"][:require_parameters] == true
    assert body["reasoning"] == %{effort: "medium", exclude: true}
  end

  test "serializes response healing once for strict non-streaming requests" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Responde en JSON")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               plugins: [%{"id" => "response-healing"}, %{id: "other-plugin"}]
             )

    assert body["plugins"] == [%{"id" => "response-healing"}, %{"id" => "other-plugin"}]
  end

  test "omits response healing for streaming strict requests" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Responde en JSON")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request,
               stream: true,
               plugins: [%{"id" => "response-healing"}, %{id: "other-plugin"}]
             )

    assert body["stream"] == true
    assert body["plugins"] == [%{"id" => "other-plugin"}]
  end

  test "serializes explicit response healing opt-out for strict non-streaming requests" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        messages: [Message.new!(:user, "Responde en JSON")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, body} =
             RequestBuilder.build(request, openrouter_response_healing: false)

    assert body["plugins"] == [%{"id" => "response-healing", "enabled" => false}]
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
    assert body["plugins"] == [%{"id" => "response-healing"}]
    refute Map.has_key?(body, "tools")
  end
end
