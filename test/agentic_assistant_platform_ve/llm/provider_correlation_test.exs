defmodule AgenticAssistantPlatformVe.LLM.ProviderCorrelationTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.ProviderCorrelation

  test "keeps safe provider ids and rate-limit headers" do
    response = %Req.Response{
      status: 200,
      headers: %{
        "x-request-id" => ["req_123"],
        "x-ratelimit-remaining-requests-minute" => ["4"],
        "authorization" => ["Bearer secret"]
      }
    }

    metadata =
      ProviderCorrelation.success(
        "openrouter",
        %{
          "id" => "chatcmpl_123",
          "time_info" => %{"queue_time" => 0.1, "total_time" => 0.4}
        },
        response,
        DateTime.utc_now(:millisecond),
        412
      )

    assert %{"provider_correlation" => correlation} = metadata
    assert correlation["body_id"] == "chatcmpl_123"
    assert correlation["generation_id"] == "chatcmpl_123"
    assert [%{"name" => "x-request-id", "value" => "req_123"}] = correlation["id_headers"]

    assert [
             %{
               "name" => "x-ratelimit-remaining-requests-minute",
               "value" => "4"
             }
           ] = correlation["rate_limits"]

    refute inspect(metadata) =~ "authorization"
    refute inspect(metadata) =~ "Bearer secret"
  end

  test "captures transport timeout without provider receipt" do
    metadata =
      ProviderCorrelation.transport_error(
        "openrouter",
        :recv_timeout,
        90_000,
        DateTime.utc_now(:millisecond),
        95_004
      )

    assert %{
             "provider_correlation" => %{
               "provider" => "openrouter",
               "received" => false,
               "transport_reason" => "recv_timeout",
               "configured_timeout_ms" => 90_000,
               "hub_elapsed_ms" => 95_004
             }
           } = metadata
  end

  test "captures bounded retry hints from provider rate-limit headers" do
    response = %Req.Response{
      status: 429,
      headers: %{
        "retry-after" => ["3"],
        "authorization" => ["Bearer secret"]
      }
    }

    metadata =
      ProviderCorrelation.http_error(
        "openrouter",
        429,
        %{"error" => %{"message" => "rate limited"}},
        response,
        DateTime.utc_now(:millisecond),
        42
      )

    assert %{"provider_retry" => %{"retry_after_ms" => 3_000, "source" => "retry-after"}} =
             metadata

    refute inspect(metadata) =~ "authorization"
    refute inspect(metadata) =~ "Bearer secret"
  end
end
