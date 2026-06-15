defmodule AgenticAssistantPlatformVe.LLM.AttemptIOSanitizerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.AttemptIOSanitizer

  test "keeps request structure without provider body content" do
    result =
      AttemptIOSanitizer.sanitize(
        %{
          "authorization" => "Bearer sk-secret",
          "id" => "gen-1779764032-cyb5w1zPSNKJ4mPlDTr9",
          "max_tokens" => 4096,
          "messages" => [
            %{
              "role" => "user",
              "content" => "Mi correo es ana@example.com y mi telefono +58 412 123 4567"
            },
            %{"role" => "assistant", "reasoning" => "private chain", "content" => "Hola"}
          ],
          "reasoning" => %{effort: "medium", exclude: false},
          "plugins" => [%{"id" => "response-healing"}],
          "provider_responses" => [
            %{"provider_name" => "deepinfra/bf16", "status" => 200}
          ],
          "usage" => %{
            "prompt_tokens" => 12,
            "completion_tokens" => 4,
            "total_tokens" => 16
          }
        },
        kind: :request
      )

    refute Map.has_key?(result.payload, "authorization")
    refute Map.has_key?(result.payload, "id")
    refute Map.has_key?(result.payload, "messages")
    assert result.payload["max_tokens"] == 4096
    assert result.payload["message_count"] == 2
    assert result.payload["message_roles"] == %{"assistant" => 1, "user" => 1}
    assert result.payload["plugins"] == [%{"id" => "response-healing"}]
    refute Map.has_key?(result.payload, "provider_responses")
    refute Map.has_key?(result.payload, "usage")

    assert is_binary(result.sha256)
    assert result.bytes > 0
  end

  test "marks oversized payloads without persisting an excerpt" do
    result =
      AttemptIOSanitizer.sanitize(%{"content" => String.duplicate("á", 40)},
        max_encoded_bytes: 25
      )

    assert result.truncated?
    assert result.payload["_audit_truncated"] == true
    refute Map.has_key?(result.payload, "_encoded_excerpt")
    refute inspect(result.payload) =~ "á"
  end

  test "keeps response and error audits body-free" do
    response =
      AttemptIOSanitizer.sanitize(
        %{
          "choices" => [
            %{
              "finish_reason" => "stop",
              "message" => %{"content" => "private assistant output"}
            }
          ],
          "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 4},
          "provider_responses" => [%{"provider_name" => "private-provider"}]
        },
        kind: :response
      )

    assert response.payload == %{
             "choice_count" => 1,
             "finish_reasons" => ["stop"],
             "provider_response_count" => 1,
             "usage" => %{"completion_tokens" => 4, "prompt_tokens" => 12}
           }

    refute inspect(response.payload) =~ "private assistant output"
    refute inspect(response.payload) =~ "private-provider"

    error =
      AttemptIOSanitizer.sanitize(
        %{"error" => %{"message" => "secret provider body"}, "status" => 503},
        kind: :error
      )

    assert error.payload == %{
             "body_present" => true,
             "error_object_present" => true,
             "status" => 503
           }

    refute inspect(error.payload) =~ "secret provider body"
  end
end
