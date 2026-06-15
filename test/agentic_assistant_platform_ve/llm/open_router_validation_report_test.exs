defmodule AgenticAssistantPlatformVe.LLM.OpenRouterValidationReportTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint
  alias AgenticAssistantPlatformVe.LLM.OpenRouterValidationReport
  alias AgenticAssistantPlatformVe.Repo

  @raw_markers [
    "RAW_PROVIDER_BODY",
    "sk-test-secret",
    "aapv_wgt_SECRET",
    "PRIVATE_PROMPT",
    "HIDDEN_REASONING",
    "customer private text"
  ]

  test "build/3 returns a safe validation and provider ranking report" do
    model_id = "example/report-model-#{System.unique_integer([:positive])}"

    {:ok, model} =
      OpenRouterCatalog.add_model(model_id,
        enqueue_validation?: false,
        label: "Report Model",
        capabilities: strict_capabilities()
      )

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)

    {:ok, %{model: failed, validation_run: validation_run}} =
      OpenRouterCatalog.mark_validation_failed(validating, %{
        safe_failure_code: "metadata_no_compatible_endpoints",
        safe_failure_message:
          "No compatible endpoints. RAW_PROVIDER_BODY sk-test-secret aapv_wgt_SECRET",
        step_summaries: %{
          "metadata" => %{
            "status" => "failed",
            "endpoint_count" => 2,
            "compatible_endpoint_count" => 1,
            "selected_provider" => "deepinfra",
            "raw_payload" => "RAW_PROVIDER_BODY",
            "private_prompt" => "PRIVATE_PROMPT"
          },
          "strict_planner_schema" => %{
            "status" => "passed",
            "schema" => "answer_schema",
            "provider_require_parameters" => true,
            "response_format_sent" => true,
            "output_tokens" => "42",
            "hidden_reasoning" => "HIDDEN_REASONING"
          },
          "strict_evidence_review_schema" => %{
            "status" => "passed",
            "schema" => "evidence_review",
            "provider_require_parameters" => true,
            "response_format_sent" => true
          },
          "real_workflow" => %{
            "status" => "passed",
            "attempt_count" => 4,
            "max_native_tool_rounds" => 3,
            "max_planner_attempts" => 3
          }
        },
        metadata: %{
          "provider_response_body" => "RAW_PROVIDER_BODY",
          "customer_message" => "customer private text"
        }
      })

    insert_endpoint!(failed, %{
      provider_slug: "deepinfra",
      provider_name: "DeepInfra",
      provider_tag: "fast",
      status: "available",
      supported_parameters: ["tools", "tool_choice", "response_format"],
      prompt_micros_per_million: 39_000,
      completion_micros_per_million: 180_000,
      latency_p90_ms: 900,
      throughput_p90_tokens_per_second: Decimal.new("30.5000"),
      weighted_score: Decimal.new("88.1250"),
      eligible: true,
      eligibility_reason: "strict_capability_match",
      metadata_snapshot: %{
        "score_explanation" => %{
          "components" => %{
            "input_price" => "0.21",
            "output_price" => "0.24",
            "latency_p90" => "0.72",
            "throughput_p90" => "0.84",
            "raw_provider_body" => "RAW_PROVIDER_BODY"
          },
          "raw_provider_response" => "RAW_PROVIDER_BODY"
        }
      }
    })

    insert_endpoint!(failed, %{
      provider_slug: "missinghost",
      provider_name: "MissingHost",
      status: "available",
      supported_parameters: ["tools"],
      eligible: false,
      eligibility_reason: "missing_required_parameters:tool_choice",
      metadata_snapshot: %{
        "raw_provider_body" => "RAW_PROVIDER_BODY",
        "hidden_reasoning" => "HIDDEN_REASONING"
      }
    })

    report =
      OpenRouterValidationReport.build(
        failed,
        validation_run,
        OpenRouterCatalog.list_provider_endpoints(failed)
      )

    assert report.model_id == failed.model_id
    assert report.route_id == "openrouter/#{failed.model_id}"
    assert report.status == "validation_failed"
    assert report.attempt_count == 1
    assert report.failure_code == "metadata_no_compatible_endpoints"
    assert report.failure_message == "[redacted]"

    assert report.strict_flags == %{
             "reasoning" => true,
             "tools" => true,
             "tool_choice" => true,
             "structured_outputs" => true,
             "response_format" => true
           }

    assert "DeepInfra" in report.selected_provider_names
    assert Enum.any?(report.steps, &(&1.label == "Metadata" and &1.status == "failed"))

    metadata_step = Enum.find(report.steps, &(&1.name == "metadata"))
    assert metadata_step.counts["endpoint_count"] == 2
    assert metadata_step.counts["compatible_endpoint_count"] == 1

    strict_step = Enum.find(report.steps, &(&1.name == "strict_planner_schema"))
    assert strict_step.strict_flags["provider_require_parameters"] == true
    assert strict_step.strict_flags["response_format_sent"] == true

    evidence_review_step =
      Enum.find(report.steps, &(&1.name == "strict_evidence_review_schema"))

    assert evidence_review_step.schema == "evidence_review"
    assert evidence_review_step.strict_flags["provider_require_parameters"] == true

    workflow_step = Enum.find(report.steps, &(&1.name == "real_workflow"))
    assert workflow_step.counts["attempt_count"] == 4
    assert workflow_step.counts["max_native_tool_rounds"] == 3
    assert workflow_step.counts["max_planner_attempts"] == 3

    deepinfra = Enum.find(report.provider_score_summary, &(&1.provider_slug == "deepinfra"))
    assert deepinfra.provider_name == "DeepInfra"
    assert deepinfra.eligible == true
    assert deepinfra.weighted_score == "88.1250"
    assert deepinfra.score_components["input_price"] == "0.21"
    assert deepinfra.missing_metrics == []

    missinghost = Enum.find(report.provider_score_summary, &(&1.provider_slug == "missinghost"))
    assert missinghost.eligible == false
    assert missinghost.eligibility_reason == "missing_required_parameters:tool_choice"
    assert "score components" in missinghost.missing_metrics
    assert "input price" in missinghost.missing_metrics

    assert report.provider_ranking_summary.total_count == 2
    assert report.provider_ranking_summary.eligible_count == 1
    assert report.provider_ranking_summary.excluded_count == 1
    assert report.provider_ranking_summary.top_provider_name == "DeepInfra"

    safe_dump = inspect(report)
    Enum.each(@raw_markers, &refute(safe_dump =~ &1))
  end

  defp insert_endpoint!(model, attrs) do
    attrs =
      attrs
      |> Map.put(:open_router_model_id, model.id)
      |> Map.put_new(:supported_parameters, [])
      |> Map.put_new(:eligible, true)
      |> Map.put_new(:metadata_snapshot, %{})

    %OpenRouterProviderEndpoint{}
    |> OpenRouterProviderEndpoint.changeset(attrs)
    |> Repo.insert!()
  end

  defp strict_capabilities do
    %{
      "reasoning" => true,
      "tools" => true,
      "tool_choice" => true,
      "structured_outputs" => true,
      "response_format" => true
    }
  end
end
