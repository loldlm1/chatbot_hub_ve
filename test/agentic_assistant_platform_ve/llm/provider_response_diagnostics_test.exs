defmodule AgenticAssistantPlatformVe.LLM.ProviderResponseDiagnosticsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.ProviderResponseDiagnostics
  alias AgenticAssistantPlatformVe.LLM.Request

  test "marks strict missing content with precise schema failure labels" do
    request = strict_request()

    metadata =
      ProviderResponseDiagnostics.success_parse_error_metadata(
        "openrouter",
        :missing_content,
        %{
          "choices" => [
            %{"finish_reason" => "stop", "message" => %{"content" => nil}}
          ],
          "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 3},
          "provider_responses" => [
            %{"provider_name" => "Provider Failed", "status" => 503, "latency" => 500},
            %{"provider_name" => "Provider A", "status" => 200, "latency" => 40}
          ]
        },
        %Req.Response{status: 200, body: %{}},
        request,
        DateTime.utc_now(:millisecond),
        42
      )

    assert metadata["contract_failure"] == "missing_message_content"
    assert metadata["strict_schema_failure_category"] == "missing_message_content"
    assert metadata["provider_usage_input_tokens"] == 10
    assert metadata["provider_usage_output_tokens"] == 3
    assert metadata["wall_elapsed_ms"] == 42
    assert metadata["provider_elapsed_ms"] == 40
    assert metadata["output_tokens_per_second"] == 71.43
  end

  test "marks strict length finish as truncation" do
    request = strict_request()

    metadata =
      ProviderResponseDiagnostics.success_parse_error_metadata(
        "openrouter",
        :missing_content,
        %{
          "choices" => [
            %{"finish_reason" => "length", "message" => %{"content" => ""}}
          ]
        },
        %Req.Response{status: 200, body: %{}},
        request,
        DateTime.utc_now(:millisecond),
        99
      )

    assert metadata["contract_failure"] == "structured_output_truncated_no_content"
    assert metadata["strict_schema_failure_category"] == "structured_output_truncated"
  end

  test "keeps slow high-token strict responses as schema failures not latency failures" do
    request = strict_request()

    metadata =
      ProviderResponseDiagnostics.success_parse_error_metadata(
        "openrouter",
        :missing_content,
        %{
          "choices" => [
            %{"finish_reason" => "stop", "message" => %{"content" => nil}}
          ],
          "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 1_600},
          "provider_responses" => [
            %{
              "provider_name" => "Provider Slow Output",
              "status" => 200,
              "latency" => 7_800
            }
          ]
        },
        %Req.Response{status: 200, body: %{}},
        request,
        DateTime.utc_now(:millisecond),
        8_000
      )

    assert metadata["contract_failure"] == "missing_message_content"
    assert metadata["strict_schema_failure_category"] == "missing_message_content"
    assert metadata["finish_reason"] == "stop"
    assert metadata["provider_usage_output_tokens"] == 1_600
    assert metadata["wall_elapsed_ms"] == 8_000
    assert metadata["provider_elapsed_ms"] == 7_800
    assert metadata["output_tokens_per_second"] == 200.0

    refute metadata["failure_category"] in ["provider_latency_failure", "timeout"]
  end

  defp strict_request do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_test",
      model: "openai/gpt-oss-120b",
      messages: [Message.new!(:user, "Hola")],
      metadata: %{"response_format" => RecommendationPresentation.response_format()}
    })
  end
end
