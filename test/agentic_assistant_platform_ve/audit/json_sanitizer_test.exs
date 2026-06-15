defmodule AgenticAssistantPlatformVe.Audit.JSONSanitizerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer

  test "preserves machine ids and token accounting while redacting human text" do
    payload = %{
      "id" => "gen-1779764032-cyb5w1zPSNKJ4mPlDTr9",
      "provider_name" => "deepinfra/bf16",
      "external_id" => "spree_product_1234567890",
      "max_tokens" => 4096,
      "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 5},
      "choices" => [
        %{
          "message" => %{
            "role" => "assistant",
            "content" => "Contacta a ana@example.com o +58 412 123 4567."
          }
        }
      ]
    }

    assert JSONSanitizer.sanitize(payload) == %{
             "id" => "gen-1779764032-cyb5w1zPSNKJ4mPlDTr9",
             "provider_name" => "deepinfra/bf16",
             "external_id" => "spree_product_1234567890",
             "max_tokens" => 4096,
             "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 5},
             "choices" => [
               %{
                 "message" => %{
                   "role" => "assistant",
                   "content" => "Contacta a [EMAIL] o [PHONE]."
                 }
               }
             ]
           }
  end

  test "redacts credential keys and hidden reasoning metadata" do
    payload = %{
      "authorization" => "Bearer sk-secret",
      "api_key" => "secret",
      "max_completion_tokens" => 1200,
      "reasoning_details" => [%{"text" => "private reasoning"}],
      "metadata" => %{"request_id" => "req-1234567890"}
    }

    sanitized = JSONSanitizer.sanitize(payload)

    assert sanitized["authorization"] == "[REDACTED]"
    assert sanitized["api_key"] == "[REDACTED]"
    assert sanitized["max_completion_tokens"] == 1200
    assert sanitized["reasoning_details"]["_redacted"] == "hidden_reasoning"
    assert sanitized["reasoning_details"]["type"] == "list"
    assert sanitized["metadata"]["request_id"] == "req-1234567890"
  end
end
