defmodule ChatbotHubVe.LLM.AttemptIOSanitizerTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.AttemptIOSanitizer

  test "preserves request shape while redacting secrets and hidden reasoning" do
    result =
      AttemptIOSanitizer.sanitize(%{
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
      })

    assert result.payload["authorization"] == "[REDACTED]"
    assert result.payload["id"] == "gen-1779764032-cyb5w1zPSNKJ4mPlDTr9"
    assert result.payload["max_tokens"] == 4096

    assert [%{"content" => "Mi correo es [EMAIL] y mi telefono [PHONE]"}, assistant] =
             result.payload["messages"]

    assert assistant["reasoning"]["_redacted"] == "hidden_reasoning"
    assert result.payload["reasoning"] == %{"effort" => "medium", "exclude" => false}
    assert result.payload["plugins"] == [%{"id" => "response-healing"}]

    assert result.payload["provider_responses"] == [
             %{"provider_name" => "deepinfra/bf16", "status" => 200}
           ]

    assert result.payload["usage"] == %{
             "prompt_tokens" => 12,
             "completion_tokens" => 4,
             "total_tokens" => 16
           }

    assert is_binary(result.sha256)
    assert result.bytes > 0
  end

  test "truncates oversized payload excerpts without invalid UTF-8" do
    result =
      AttemptIOSanitizer.sanitize(%{"content" => String.duplicate("á", 40)},
        max_encoded_bytes: 25
      )

    assert result.truncated?
    assert result.payload["_audit_truncated"] == true
    assert String.valid?(result.payload["_encoded_excerpt"])
    assert is_integer(result.payload["_original_sanitized_bytes"])
  end
end
