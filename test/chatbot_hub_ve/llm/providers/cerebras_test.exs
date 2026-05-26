defmodule ChatbotHubVe.LLM.Providers.CerebrasTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.AttemptIOAudits
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.Providers.Cerebras
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass}
  end

  test "sends bearer auth and normalizes strict non-streaming responses", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      assert ["Bearer csk-test"] = Plug.Conn.get_req_header(conn, "authorization")
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert payload["stream"] == false
      assert payload["model"] == "gpt-oss-120b"
      assert payload["reasoning_effort"] == "low"
      assert payload["reasoning_format"] == "hidden"
      assert payload["response_format"]["type"] == "json_schema"
      refute Map.has_key?(payload, "provider")
      refute Map.has_key?(payload, "models")

      conn
      |> Plug.Conn.put_resp_header("x-request-id", "req_cerebras_123")
      |> json(200, %{
        "id" => "chatcmpl_cerebras_123",
        "model" => "gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" =>
                Jason.encode!(%{
                  "answer_text" => "Respuesta QA desde Cerebras.",
                  "card_mode" => "none",
                  "selected_products" => []
                })
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 100, "completion_tokens" => 20, "total_tokens" => 120},
        "time_info" => %{"total_time" => 0.25}
      })
    end)

    assert {:ok, %Response{} = response} =
             Cerebras.complete(request_fixture(), cerebras_opts(bypass))

    assert response.provider == "cerebras"
    assert response.model == "gpt-oss-120b"
    assert response.content =~ "Respuesta QA"
    assert response.usage.input_tokens == 100
    assert response.usage.output_tokens == 20
    assert response.usage.estimated_cost_micros > 0
    assert response.metadata["id"] == "chatcmpl_cerebras_123"
    assert response.metadata["provider_correlation"]["body_id"] == "chatcmpl_cerebras_123"

    assert [%{"name" => "x-request-id", "value" => "req_cerebras_123"}] =
             response.metadata["provider_correlation"]["id_headers"]
  end

  test "normalizes tool-call-only responses", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "chatcmpl_tool",
        "model" => "gpt-oss-120b",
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
             Cerebras.complete(request_fixture(), cerebras_opts(bypass, tools_enabled: true))

    assert response.content == ""
    assert [%{"function" => %{"name" => "search_products"}}] = response.tool_calls
    refute Map.has_key?(response.metadata, "tool_calls")
  end

  test "keeps safe response-shape diagnostics for structured 2xx responses without content", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "chatcmpl_blank",
        "model" => "gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{"role" => "assistant", "content" => ""}
          }
        ],
        "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 0, "total_tokens" => 10}
      })
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata}} =
             Cerebras.complete(request_fixture(), cerebras_opts(bypass))

    assert metadata["contract_failure"] == "missing_message_content"
    assert metadata["response_parse_error"] == "missing_content"
    assert metadata["finish_reason"] == "stop"
    assert metadata["message_content_type"] == "string"
    assert metadata["message_content_length"] == 0
    assert metadata["provider_usage_input_tokens"] == 10
    assert metadata["provider_usage_output_tokens"] == 0
    assert metadata["provider_usage_total_tokens"] == 10
    assert metadata["provider_correlation"]["body_id"] == "chatcmpl_blank"
    refute inspect(metadata) =~ "content\" => \""
  end

  test "classifies structured length responses without content as truncation", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "chatcmpl_truncated",
        "model" => "gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "length",
            "message" => %{"role" => "assistant"}
          }
        ],
        "usage" => %{"prompt_tokens" => 22, "completion_tokens" => 8, "total_tokens" => 30}
      })
    end)

    assert {:error, %Error{type: :invalid_response, metadata: metadata} = error} =
             Cerebras.complete(request_fixture(), cerebras_opts(bypass))

    assert metadata["contract_failure"] == "structured_output_truncated_no_content"
    assert metadata["response_parse_error"] == "missing_content"
    assert metadata["finish_reason"] == "length"
    assert metadata["message_content_type"] == nil
    assert metadata["provider_usage_input_tokens"] == 22
    assert metadata["provider_usage_output_tokens"] == 8
    assert metadata["provider_usage_total_tokens"] == 30
    assert Error.failure_category(error) == "structured_output_truncated"
    refute inspect(metadata) =~ "content\" =>"
  end

  test "maps provider errors to typed sanitized errors", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      conn
      |> Plug.Conn.put_resp_header("retry-after", "2")
      |> json(429, %{"error" => %{"message" => "Rate limited for Bearer csk-secret-value"}})
    end)

    assert {:error, %Error{type: :rate_limited, message: message, metadata: metadata}} =
             Cerebras.complete(request_fixture(), cerebras_opts(bypass))

    assert message =~ "[TOKEN]"
    assert metadata["status"] == 429
    assert metadata["provider_retry"]["retry_after_ms"] == 2_000
  end

  test "maps top-level Cerebras error messages", %{bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 400, %{"message" => "\"tools\" is incompatible with \"response_format\""})
    end)

    assert {:error, %Error{type: :invalid_request, message: message, metadata: metadata}} =
             Cerebras.complete(request_fixture(), cerebras_opts(bypass))

    assert message == "\"tools\" is incompatible with \"response_format\""
    assert metadata["status"] == 400
  end

  test "stream keeps public output buffered until the final normalized response", %{
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["stream"] == false

      json(conn, 200, %{
        "id" => "chatcmpl_stream",
        "model" => "gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" =>
                Jason.encode!(%{
                  "answer_text" => "Respuesta completa.",
                  "card_mode" => "none",
                  "selected_products" => []
                })
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 8, "completion_tokens" => 4, "total_tokens" => 12}
      })
    end)

    assert {:ok, stream} = Cerebras.stream(request_fixture(), cerebras_opts(bypass))

    assert [%StreamEvent{type: :started}, %StreamEvent{type: :completed, response: response}] =
             Enum.to_list(stream)

    assert response.provider == "cerebras"
    assert response.content =~ "Respuesta completa"
  end

  test "captures sanitized attempt request and response bodies", %{bypass: bypass} do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "cerebras",
        model: "gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer"}
      })

    Bypass.expect_once(bypass, "POST", "/chat/completions", fn conn ->
      json(conn, 200, %{
        "id" => "chatcmpl_io",
        "model" => "gpt-oss-120b",
        "choices" => [
          %{
            "finish_reason" => "stop",
            "message" => %{
              "role" => "assistant",
              "content" =>
                Jason.encode!(%{
                  "answer_text" => "Hola",
                  "card_mode" => "none",
                  "selected_products" => []
                })
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 7, "completion_tokens" => 3, "total_tokens" => 10}
      })
    end)

    request =
      Request.new!(scope, %{
        session_public_id: session.public_id,
        model: "gpt-oss-120b",
        messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
        metadata: %{"response_format" => RecommendationPresentation.response_format()}
      })

    assert {:ok, %Response{}} =
             Cerebras.complete(request, cerebras_opts(bypass, llm_attempt: attempt))

    assert {:ok, audit} = AttemptIOAudits.get_for_attempt(scope, attempt.id)
    assert audit.request_json_redacted["stream"] == false
    assert audit.request_json_redacted["model"] == "gpt-oss-120b"
    assert audit.response_json_redacted["id"] == "chatcmpl_io"
    assert audit.provider_body_id == "chatcmpl_io"
    assert audit.provider_http_status == 200
  end

  defp request_fixture do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_123",
      model: "gpt-oss-120b",
      messages: [Message.new!(:system, "Sistema"), Message.new!(:user, "Hola")],
      metadata: %{"response_format" => RecommendationPresentation.response_format()}
    })
  end

  defp cerebras_opts(bypass, extra_opts \\ []) do
    [
      api_key: "csk-test",
      base_url: "http://localhost:#{bypass.port}",
      provider: :cerebras
    ]
    |> Keyword.merge(extra_opts)
  end

  defp json(conn, status, payload) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(payload))
  end
end
