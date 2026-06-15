defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouterTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StreamEvent

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "sends bearer auth and normalizes non-streaming responses", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      assert ["Bearer sk-test"] = Plug.Conn.get_req_header(conn, "authorization")
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert payload["stream"] == false
      assert payload["max_tokens"] == 4_096
      refute Map.has_key?(payload, "max_completion_tokens")
      assert payload["provider"]["data_collection"] == "deny"
      assert payload["provider"]["require_parameters"] == true
      refute Map.has_key?(payload["provider"], "preferred_min_throughput")
      refute Map.has_key?(payload["provider"], "sort")
      refute Map.has_key?(payload["provider"], "order")
      refute Map.has_key?(payload["provider"], "only")

      assert payload["models"] == [
               "openai/gpt-oss-120b",
               "openai/gpt-oss-20b",
               "google/gemma-4-26b-a4b-it"
             ]

      conn
      |> Plug.Conn.put_resp_header("x-generation-id", "gen_header_123")
      |> json(200, %{
        "id" => "gen_123",
        "model" => "openai/gpt-oss-120b",
        "provider" => "Nebius",
        "openrouter_metadata" => %{
          "endpoints" => %{
            "available" => [
              %{"model" => "openai/gpt-oss-120b", "provider" => "Nebius", "selected" => true}
            ]
          }
        },
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" => "Hola",
              "reasoning_details" => [%{"type" => "summary"}]
            }
          }
        ],
        "usage" => %{
          "prompt_tokens" => 100,
          "completion_tokens" => 20,
          "total_tokens" => 120,
          "cost" => "0.000123",
          "prompt_tokens_details" => %{
            "cached_tokens" => 12,
            "cache_write_tokens" => 5,
            "audio_tokens" => 2,
            "image_tokens" => 3
          },
          "completion_tokens_details" => %{
            "reasoning_tokens" => 7,
            "audio_tokens" => 1,
            "image_tokens" => 4
          }
        }
      })
    end)

    assert {:ok, %Response{} = response} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert response.provider == "openrouter"
    assert response.model == "openai/gpt-oss-120b"
    assert response.content == "Hola"
    assert response.usage.input_tokens == 100
    assert response.usage.output_tokens == 20
    assert response.usage.estimated_cost_micros > 0
    assert response.usage.provider_actual_cost_micros == 123
    assert response.usage.metadata["usage_source"] == "openrouter_response"
    assert response.usage.metadata["provider_usage_total_tokens"] == 120
    assert response.usage.metadata["provider_usage_cost"] == "0.000123"
    assert response.usage.metadata["provider_actual_cost_unit"] == "openrouter_credits"
    assert response.usage.metadata["reasoning_tokens"] == 7
    assert response.usage.metadata["cached_tokens"] == 12
    assert response.usage.metadata["cache_write_tokens"] == 5
    assert response.usage.metadata["prompt_audio_tokens"] == 2
    assert response.usage.metadata["completion_audio_tokens"] == 1
    assert response.usage.metadata["prompt_media_tokens"] == 3
    assert response.usage.metadata["completion_media_tokens"] == 4
    assert response.metadata["id"] == "gen_123"
    assert response.metadata["generation_id"] == "gen_header_123"
    assert response.metadata["provider_correlation"]["generation_id"] == "gen_header_123"
    assert response.metadata["message_keys"] == ["content", "reasoning_details", "role"]
    assert response.metadata["message_content_type"] == "string"
    assert response.metadata["message_content_length"] == 4
    assert response.metadata["message_reasoning_details_count"] == 1
    assert response.metadata["message_refusal_present"] == false

    assert response.metadata["openrouter"]["providers"] == [
             %{
               "provider_name" => "Nebius",
               "model_permaslug" => "openai/gpt-oss-120b",
               "status" => 200
             }
           ]
  end

  test "marks missing provider usage explicitly", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "gen_without_usage",
        "model" => "openai/gpt-oss-120b",
        "choices" => [
          %{"finish_reason" => "stop", "message" => %{"role" => "assistant", "content" => "Hola"}}
        ]
      })
    end)

    assert {:ok, %Response{} = response} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert response.usage.input_tokens == 0
    assert response.usage.output_tokens == 0
    assert response.usage.provider_actual_cost_micros == 0
    assert response.usage.metadata["usage_source"] == "missing_provider_usage"
  end

  test "maps provider errors to typed sanitized errors", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 402, %{
        "error" => %{"message" => "No credits for Bearer sk-secret-value"},
        "usage" => %{
          "prompt_tokens" => 40,
          "completion_tokens" => 5,
          "total_tokens" => 45,
          "cost" => "0.000045"
        }
      })
    end)

    assert {:error, %Error{type: :payment_required, message: message, metadata: metadata}} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert message =~ "[TOKEN]"
    assert metadata["status"] == 402
    assert metadata["usage_source"] == "openrouter_response"
    assert metadata["provider_usage_input_tokens"] == 40
    assert metadata["provider_usage_output_tokens"] == 5
    assert metadata["provider_usage_total_tokens"] == 45
    assert metadata["provider_actual_cost_micros"] == 45
  end

  test "keeps retry hints for OpenRouter 429 responses", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      conn
      |> Plug.Conn.put_resp_header("retry-after", "5")
      |> json(429, %{"error" => %{"message" => "Slow down for Bearer sk-secret-value"}})
    end)

    assert {:error, %Error{type: :rate_limited, message: message, metadata: metadata}} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert message =~ "[TOKEN]"
    assert metadata["status"] == 429
    assert metadata["provider_retry"]["retry_after_ms"] == 5_000
  end

  test "classifies strict-route admission failures separately from malformed answers", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 404, %{
        "error" => %{
          "message" => "No endpoints found that can handle the requested parameters."
        }
      })
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata}} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert metadata["status"] == 404
    assert metadata["failure_class"] == "route_admission_failed"
  end

  test "normalizes tool-call-only responses without storing raw arguments in metadata", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "gen_tool",
        "model" => "openai/gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "tool_calls",
            "message" => %{
              "role" => "assistant",
              "content" => "",
              "tool_calls" => [
                %{
                  "id" => "call_123",
                  "type" => "function",
                  "function" => %{
                    "name" => "search_products",
                    "arguments" => ~s({"query":"zapatos"})
                  }
                }
              ]
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 3, "total_tokens" => 13}
      })
    end)

    assert {:ok, %Response{} = response} =
             OpenRouter.complete(request_fixture(), openrouter_opts(bypass))

    assert response.content == ""
    assert [%{"function" => %{"name" => "search_products"}}] = response.tool_calls
    refute Map.has_key?(response.metadata, "tool_calls")
  end

  test "sends response healing plugin for strict non-streaming requests", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert payload["stream"] == false
      assert payload["response_format"]["type"] == "json_schema"
      assert payload["plugins"] == [%{"id" => "response-healing"}]

      json(conn, 200, %{
        "id" => "gen_healed",
        "model" => "openai/gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" =>
                Jason.encode!(%{
                  "answer_text" => "Respuesta JSON valida.",
                  "card_mode" => "none",
                  "selected_products" => []
                })
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 8, "total_tokens" => 18}
      })
    end)

    assert {:ok, %Response{} = response} =
             OpenRouter.complete(structured_request_fixture(), openrouter_opts(bypass))

    assert response.content =~ "Respuesta JSON valida"
  end

  test "keeps safe response-shape diagnostics for structured 2xx responses without content", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "gen_blank",
        "model" => "openai/gpt-oss-120b",
        "provider" => "Nebius",
        "openrouter_metadata" => %{
          "endpoints" => %{
            "available" => [
              %{"model" => "openai/gpt-oss-120b", "provider" => "Nebius", "selected" => true}
            ]
          }
        },
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" => "",
              "reasoning" => "hidden internally",
              "reasoning_details" => [%{"type" => "summary"}]
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 0, "total_tokens" => 10}
      })
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata}} =
             OpenRouter.complete(structured_request_fixture(), openrouter_opts(bypass))

    assert metadata["contract_failure"] == "missing_message_content"
    assert metadata["response_parse_error"] == "missing_content"
    assert metadata["finish_reason"] == "stop"
    assert metadata["message_content_type"] == "string"
    assert metadata["message_content_length"] == 0
    assert metadata["message_reasoning_type"] == "string"
    assert metadata["message_reasoning_length"] == 17
    assert metadata["message_reasoning_details_count"] == 1
    assert metadata["message_refusal_present"] == false
    assert metadata["provider_usage_input_tokens"] == 10
    assert metadata["provider_usage_output_tokens"] == 0
    assert metadata["provider_usage_total_tokens"] == 10
    assert metadata["provider_correlation"]["body_id"] == "gen_blank"

    assert [%{"provider_name" => "Nebius", "status" => 200}] =
             metadata["openrouter"]["providers"]

    refute inspect(metadata) =~ "content\" => \""
    refute inspect(metadata) =~ "raw body must not persist"
  end

  test "classifies strict length responses without content as truncation", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "gen_truncated",
        "model" => "openai/gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "length",
            "message" => %{"role" => "assistant"}
          }
        ],
        "usage" => %{"prompt_tokens" => 18, "completion_tokens" => 7, "total_tokens" => 25}
      })
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata} = error} =
             OpenRouter.complete(structured_request_fixture(), openrouter_opts(bypass))

    assert metadata["contract_failure"] == "structured_output_truncated_no_content"
    assert metadata["response_parse_error"] == "missing_content"
    assert metadata["finish_reason"] == "length"
    assert metadata["provider_usage_input_tokens"] == 18
    assert metadata["provider_usage_output_tokens"] == 7
    assert metadata["provider_usage_total_tokens"] == 25
    assert Error.failure_category(error) == "structured_output_truncated"
    refute inspect(metadata) =~ "content\" =>"
  end

  test "streams deltas and completion events", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["stream"] == true
      refute Map.has_key?(payload, "plugins")

      conn =
        conn
        |> Plug.Conn.put_resp_content_type("text/event-stream")
        |> Plug.Conn.send_chunked(200)

      {:ok, conn} =
        Plug.Conn.chunk(
          conn,
          ~s(data: {"id":"gen_1","model":"openai/gpt-oss-120b","choices":[{"delta":{"content":"Hola "}}]}\n\n)
        )

      {:ok, conn} =
        Plug.Conn.chunk(
          conn,
          ~s(data: {"id":"gen_1","model":"openai/gpt-oss-120b","choices":[{"delta":{"content":"mundo"}}],"usage":{"prompt_tokens":10,"completion_tokens":2,"total_tokens":12}}\n\n)
        )

      {:ok, conn} = Plug.Conn.chunk(conn, "data: [DONE]\n\n")
      conn
    end)

    assert {:ok, stream} = OpenRouter.stream(request_fixture(), openrouter_opts(bypass))
    events = Enum.to_list(stream)

    assert Enum.map(events, & &1.type) == [:started, :delta, :delta, :completed]
    assert %StreamEvent{type: :completed, response: response} = List.last(events)
    assert response.content == "Hola mundo"
  end

  test "captures sanitized attempt request and response bodies", %{bypass: bypass} do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer"}
      })

    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "gen_io",
        "model" => "openai/gpt-oss-120b",
        "choices" => [
          %{"finish_reason" => "stop", "message" => %{"role" => "assistant", "content" => "Hola"}}
        ],
        "usage" => %{"prompt_tokens" => 8, "completion_tokens" => 2, "total_tokens" => 10},
        "provider_responses" => [
          %{
            "endpoint_id" => "endpoint-openrouter",
            "model_permaslug" => "openai/gpt-oss-120b",
            "provider_name" => "deepinfra/bf16",
            "status" => 200
          }
        ]
      })
    end)

    request =
      Request.new!(scope, %{
        session_public_id: session.public_id,
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
      })

    assert {:ok, %Response{}} =
             OpenRouter.complete(
               request,
               openrouter_opts(bypass)
               |> Keyword.put(:models, ["openai/gpt-oss-120b"])
               |> Keyword.put(:llm_attempt, attempt)
             )

    assert {:ok, audit} = AttemptIOAudits.get_for_attempt(scope, attempt.id)
    assert audit.request_json_redacted["stream"] == false
    assert audit.request_json_redacted["models"] == ["openai/gpt-oss-120b"]
    assert audit.response_json_redacted["choice_count"] == 1
    refute Map.has_key?(audit.response_json_redacted, "id")
    assert audit.openrouter_provider_name == "deepinfra/bf16"
    assert audit.provider_http_status == 200
  end

  test "fails safely when the API key is missing" do
    assert {:error, %Error{type: :configuration_error}} =
             OpenRouter.complete(request_fixture(), [])
  end

  defp request_fixture do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_public",
      model: "openai/gpt-oss-120b",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")]
    })
  end

  defp structured_request_fixture do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_public",
      model: "openai/gpt-oss-120b",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
      metadata: %{"response_format" => RecommendationPresentation.response_format()}
    })
  end

  defp openrouter_opts(bypass) do
    [
      api_key: "sk-test",
      base_url: "http://localhost:#{bypass.port}",
      timeout: 5_000,
      stream_timeout: 5_000
    ]
  end

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
