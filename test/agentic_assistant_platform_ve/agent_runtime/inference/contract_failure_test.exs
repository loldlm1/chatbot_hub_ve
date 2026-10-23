defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ContractFailureTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ContractFailure
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error

  test "classifies retryable strict structured-output failures" do
    invalid_json =
      Error.invalid_response("invalid", %{
        "contract_failure" => "invalid_json"
      })

    classification = ContractFailure.classify(invalid_json)

    assert classification.failure == "invalid_json"
    assert classification.category == "invalid_structured_output"
    assert classification.retryable == true
    assert classification.same_route_retry == true
    assert classification.route_fallback == true
    assert classification.terminal == false

    blank = ContractFailure.classify("blank_answer_text")
    assert blank.category == "blank_structured_answer"
    assert blank.retryable == true

    missing = ContractFailure.classify("missing_required_fields")
    assert missing.category == "invalid_structured_shape"
    assert missing.route_fallback == true
  end

  test "keeps message refusals terminal even with a retryable contract failure" do
    error =
      Error.invalid_response("missing content", %{
        "contract_failure" => "missing_message_content",
        "message_refusal_present" => true
      })

    classification = ContractFailure.classify(error)

    assert classification.failure == "message_refusal"
    assert classification.category == "message_refusal"
    assert classification.message_refusal == true
    assert classification.retryable == false
    assert classification.route_fallback == false
    assert classification.terminal == true
  end

  test "keeps policy, payment, and size failures terminal" do
    for error <- [
          Error.safety_blocked(),
          Error.payment_required(),
          Error.unauthorized(),
          Error.budget_exceeded(),
          Error.content_too_large(),
          Error.invalid_request()
        ] do
      classification = ContractFailure.classify(error)

      assert classification.retryable == false
      assert classification.route_fallback == false
      assert classification.terminal == true
    end
  end

  test "allows retry and fallback for provider transport failures" do
    classification = ContractFailure.classify(Error.timeout("Provider timed out"))

    assert classification.failure == "timeout"
    assert classification.retryable == true
    assert classification.route_fallback == true
    assert classification.terminal == false
  end

  test "normalizes AgentMemory semantic validation failures without candidate content" do
    classification =
      ContractFailure.classify(
        "{:memory_content_forbidden, [\"new_memory\", \"Ana wants unsupported private data\"]}"
      )

    assert classification.failure == "unsafe_semantic_validation_output"
    assert classification.category == "unsafe_semantic_validation_output"
    assert classification.retryable == true
    assert classification.route_fallback == true
    refute inspect(classification) =~ "Ana wants"
    refute inspect(classification) =~ "new_memory"
  end

  test "classifies unsupported grounding claims with safe retry economics" do
    error =
      Error.invalid_response("Assistant answer includes unsupported grounded claims", %{
        "contract_failure" => "unsupported_grounding_claims",
        "unsupported_claim_categories" => ["price", "delivery"],
        "unsupported_claim_count" => 2
      })

    classification = ContractFailure.classify(error)

    assert classification.failure == "unsupported_grounding_claims"
    assert classification.category == "claim_grounding_failure"
    assert classification.failure_subcategory == "unsupported_evidence_fact"
    assert classification.retry_economics == "route_fallback"
    assert classification.retryable == true
    assert classification.same_route_retry == false
    assert classification.route_fallback == true
    assert classification.terminal == false
    refute inspect(classification) =~ "Assistant answer"
  end

  test "stops unsupported current capability and store policy grounding failures" do
    capability =
      Error.invalid_response("grounding failed", %{
        "contract_failure" => "unsupported_grounding_claims",
        "planner_fast_path" => true,
        "capability_gap_recoverable" => true,
        "unsupported_claim_categories" => ["purchasability"],
        "unsupported_claim_count" => 1
      })

    store_policy =
      Error.invalid_response("grounding failed", %{
        "contract_failure" => "unsupported_grounding_claims",
        "unsupported_claim_categories" => ["store_policy"],
        "unsupported_claim_count" => 1
      })

    assert %{
             failure_subcategory: "unsupported_current_capability",
             retry_economics: "stop",
             retryable: false,
             same_route_retry: false,
             route_fallback: false,
             terminal: true
           } = ContractFailure.classify(capability)

    assert %{
             failure_subcategory: "unsupported_store_policy",
             retry_economics: "stop",
             retryable: false,
             terminal: true
           } = ContractFailure.classify(store_policy)
  end

  test "keeps planner fast-path wording repairable without route fallback" do
    error =
      Error.invalid_response("grounding failed", %{
        "contract_failure" => "unsupported_grounding_claims",
        "planner_fast_path" => true,
        "unsupported_claim_categories" => ["availability", "delivery"],
        "unsupported_claim_count" => 2
      })

    classification = ContractFailure.classify(error)

    assert classification.failure_subcategory == "repairable_wording"
    assert classification.retry_economics == "same_route_retry"
    assert classification.retryable == true
    assert classification.same_route_retry == true
    assert classification.route_fallback == false
    assert classification.terminal == false
  end
end
