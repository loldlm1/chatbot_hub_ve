defmodule AgenticAssistantPlatformVe.LLM.OpenRouterMetadataTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.OpenRouterMetadata

  test "normalizes complete model metadata and converts token pricing to micros per million" do
    model =
      OpenRouterMetadata.normalize_model(%{
        "id" => "openai/gpt-oss-120b",
        "name" => "OpenAI GPT OSS 120B",
        "pricing" => %{"prompt" => "0.000000039", "completion" => "0.00000018"},
        "context_length" => 131_072,
        "max_completion_tokens" => "8192",
        "supported_parameters" => [
          "reasoning",
          "tools",
          "tool_choice",
          "structured_outputs",
          "response_format"
        ]
      })

    assert model.model_id == "openai/gpt-oss-120b"
    assert model.prompt_micros_per_million == 39_000
    assert model.completion_micros_per_million == 180_000
    assert model.context_length == 131_072
    assert model.max_completion_tokens == 8192
    assert model.capabilities["structured_outputs"] == true
    assert model.capabilities["response_format"] == true
  end

  test "normalizes complete endpoint metadata with explicit eligibility" do
    [endpoint] =
      OpenRouterMetadata.normalize_endpoints([
        %{
          "provider_name" => "DeepInfra",
          "provider_slug" => "deepinfra",
          "provider_tag" => "bf16",
          "id" => "deepinfra/openai/gpt-oss-120b",
          "status" => "available",
          "pricing" => %{"prompt" => "0.000000039", "completion" => "0.00000018"},
          "context_length" => 131_072,
          "max_completion_tokens" => 65_536,
          "supported_parameters" => [
            "reasoning",
            "tools",
            "tool_choice",
            "structured_outputs",
            "response_format"
          ],
          "latency" => %{"p50" => 0.2, "p90" => 0.45},
          "throughput" => %{"p50" => "60.5", "p90" => "45.25"},
          "uptime" => "0.999"
        }
      ])

    assert endpoint.provider_slug == "deepinfra"
    assert endpoint.provider_tag == "bf16"
    assert endpoint.endpoint_id == "deepinfra/openai/gpt-oss-120b"
    assert endpoint.prompt_micros_per_million == 39_000
    assert endpoint.completion_micros_per_million == 180_000
    assert endpoint.latency_p90_ms == 450
    assert Decimal.equal?(endpoint.throughput_p90_tokens_per_second, Decimal.new("45.25"))
    assert Decimal.equal?(endpoint.uptime_percent, Decimal.new("99.900"))
    assert endpoint.eligible == true
    assert endpoint.eligibility_reason == "eligible"
    assert endpoint.metadata_sha256 =~ ~r/\A[a-f0-9]{64}\z/
  end

  test "keeps missing metrics as nil without crashing" do
    [endpoint] =
      OpenRouterMetadata.normalize_endpoints([
        %{
          "provider_name" => "Provider Without Metrics",
          "supported_parameters" => [
            "reasoning",
            "tools",
            "tool_choice",
            "structured_outputs",
            "response_format"
          ]
        }
      ])

    assert endpoint.provider_slug == "provider-without-metrics"
    assert endpoint.latency_p90_ms == nil
    assert endpoint.throughput_p90_tokens_per_second == nil
    assert endpoint.uptime_percent == nil
    assert endpoint.eligible == true
  end

  test "compares required hard parameters case-sensitively" do
    [endpoint] =
      OpenRouterMetadata.normalize_endpoints([
        %{
          "provider_name" => "Case Sensitive Provider",
          "supported_parameters" => [
            "reasoning",
            "tools",
            "Tool_Choice",
            "structured_outputs",
            "response_format"
          ]
        }
      ])

    assert endpoint.eligible == false
    assert endpoint.missing_parameters == ["tool_choice"]
    assert endpoint.eligibility_reason == "missing_required_parameters:tool_choice"
  end

  test "marks unhealthy endpoint statuses ineligible" do
    [endpoint] =
      OpenRouterMetadata.normalize_endpoints([
        %{
          "provider_name" => "Offline Provider",
          "status" => "offline",
          "supported_parameters" => OpenRouterMetadata.required_parameters()
        }
      ])

    assert endpoint.eligible == false
    assert endpoint.eligibility_reason == "endpoint_status_unhealthy"
  end
end
