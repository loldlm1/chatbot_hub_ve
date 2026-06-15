defmodule AgenticAssistantPlatformVe.LLM.AttemptPlanMetadataTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.AttemptPlanMetadata

  test "exports safe audit metadata for strict attempts" do
    input_hash = :crypto.hash(:sha256, "input")
    schema_hash = :crypto.hash(:sha256, "schema")

    plan =
      AttemptPlan.new!(%{
        provider: :openrouter,
        model: "openai/gpt-oss-120b",
        route_id: "openrouter/openai/gpt-oss-120b",
        route_candidate_id: "openrouter/openai/gpt-oss-120b:primary:1",
        route_candidate_index: 1,
        route_candidate_role: "primary",
        route_candidate_models: ["openai/gpt-oss-120b"],
        route_ids: [
          "openrouter/openai/gpt-oss-120b",
          "openrouter/google/gemini-3.1-flash-lite"
        ],
        attempt_type: "planner",
        workflow_phase: "planner",
        retry_policy: "ordered_route_fallback",
        phase_retry_index: 1,
        route_retry_index: 0,
        fallback: true,
        fallback_reason: "invalid_json",
        response_format: %{
          "type" => "json_schema",
          "json_schema" => %{"name" => "assistant_turn_plan", "strict" => true}
        },
        structured_outputs: true,
        input_hash: input_hash,
        input_message_count: 3,
        schema_name: "assistant_turn_plan",
        schema_version: 1,
        schema_hash: schema_hash
      })

    metadata =
      AttemptPlanMetadata.from_plan(plan, %{
        "phase_call_index" => 2,
        "operator_note" => "Contact ana@example.com",
        "prompt" => "raw prompt with aapv_wgt_secret",
        "messages" => [%{"content" => "raw customer message"}],
        "authorization_header" => "Bearer super-secret-token",
        "provider_response_body" => %{"content" => "raw response"}
      })

    assert metadata["attempt_plan_version"] == 1
    assert metadata["attempt_type"] == "planner"
    assert metadata["workflow_phase"] == "planner"
    assert metadata["execution_mode"] == "strict_response_format"
    assert metadata["requested_provider"] == "openrouter"
    assert metadata["selected_model"] == "openai/gpt-oss-120b"
    assert metadata["route_id"] == "openrouter/openai/gpt-oss-120b"
    assert metadata["route_candidate_id"] == "openrouter/openai/gpt-oss-120b:primary:1"
    assert metadata["retry_policy"] == "ordered_route_fallback"
    assert metadata["phase_retry_index"] == 1
    assert metadata["fallback"] == true
    assert metadata["fallback_reason"] == "invalid_json"
    assert metadata["response_format_sent"] == true
    assert metadata["structured_output_strict"] == true
    assert metadata["structured_output_schema_name"] == "assistant_turn_plan"
    assert metadata["structured_outputs_sent"] == true
    assert metadata["tools_sent"] == false
    assert metadata["input_hash"] == Base.encode16(input_hash, case: :lower)
    assert metadata["schema_hash"] == Base.encode16(schema_hash, case: :lower)
    assert metadata["operator_note"] == "Contact [EMAIL]"

    refute Map.has_key?(metadata, "prompt")
    refute Map.has_key?(metadata, "messages")
    refute Map.has_key?(metadata, "authorization_header")
    refute Map.has_key?(metadata, "provider_response_body")
    refute inspect(metadata) =~ "aapv_wgt_secret"
    refute inspect(metadata) =~ "raw customer"
    refute inspect(metadata) =~ "super-secret-token"
    refute inspect(metadata) =~ "raw response"
  end

  test "exports explicit tool-call metadata without strict response-format flags" do
    plan =
      AttemptPlan.new!(%{
        provider: :openrouter,
        model: "openai/gpt-oss-120b",
        attempt_type: "tool_orchestrator",
        workflow_phase: "tool_orchestrator",
        tools_enabled: true,
        tool_choice: "auto"
      })

    metadata = AttemptPlanMetadata.from_plan(plan)

    assert metadata["execution_mode"] == "tool_call"
    assert metadata["tools_enabled"] == true
    assert metadata["tools_sent"] == true
    assert metadata["tool_choice_sent"] == true
    assert metadata["tool_choice_value"] == "auto"
    assert metadata["response_format_sent"] == false
    assert metadata["structured_output_strict"] == false
    assert metadata["structured_outputs_sent"] == false
  end

  test "safe metadata drops nested sensitive keys" do
    metadata =
      AttemptPlanMetadata.safe_metadata(%{
        "safe" => "route diagnostics",
        "nested" => %{
          "raw_request" => "hidden",
          "status" => "ok",
          "token" => "aapv_wgt_hidden"
        }
      })

    assert metadata == %{
             "safe" => "route diagnostics",
             "nested" => %{"status" => "ok"}
           }
  end
end
