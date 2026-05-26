defmodule ChatbotHubVe.LLM.AttemptIOSanitizerTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.AttemptIOSanitizer

  test "preserves request shape while redacting secrets and hidden reasoning" do
    result =
      AttemptIOSanitizer.sanitize(%{
        "authorization" => "Bearer sk-secret",
        "messages" => [
          %{"role" => "user", "content" => "Mi correo es ana@example.com"},
          %{"role" => "assistant", "reasoning" => "private chain", "content" => "Hola"}
        ],
        "reasoning" => %{effort: "medium", exclude: false},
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
    assert [%{"content" => "Mi correo es [EMAIL]"}, assistant] = result.payload["messages"]
    assert assistant["reasoning"]["_redacted"] == "hidden_reasoning"
    assert result.payload["reasoning"] == %{"effort" => "medium", "exclude" => false}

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
