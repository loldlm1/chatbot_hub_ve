defmodule ChatbotHubVe.LLM.ProviderResponseDiagnosticsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Message
  alias ChatbotHubVe.LLM.ProviderResponseDiagnostics
  alias ChatbotHubVe.LLM.Request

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
          "usage" => %{"prompt_tokens" => 10, "completion_tokens" => 3}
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

  defp strict_request do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_test",
      model: "openai/gpt-oss-120b",
      messages: [Message.new!(:user, "Hola")],
      metadata: %{"response_format" => RecommendationPresentation.response_format()}
    })
  end
end
