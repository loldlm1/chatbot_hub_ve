defmodule AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosisTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis

  @cases [
    {"authorization_or_configuration", %{status: "failed", error_type: "unauthorized"}},
    {"provider_rate_limit", %{status: "failed", error_type: "rate_limited"}},
    {"provider_timeout", %{status: "failed", error_type: "timeout"}},
    {"provider_transport", %{status: "failed", error_type: "provider_unavailable"}},
    {"structured_contract",
     %{
       status: "failed",
       error_type: "invalid_response",
       contract_failure: "invalid_json",
       strict_schema_failure_category: "invalid_json"
     }},
    {"grounding_validation",
     %{status: "failed", contract_failure: "unsupported_grounding_claims"}},
    {"capability_gap_routing",
     %{
       status: "failed",
       contract_failure: "unsupported_grounding_claims",
       failure_subcategory: "unsupported_current_capability",
       retry_economics: "stop",
       capability_gap_recoverable: true
     }},
    {"non_repairable_grounding",
     %{
       status: "failed",
       contract_failure: "unsupported_grounding_claims",
       failure_subcategory: "unsupported_store_policy",
       retry_economics: "stop"
     }},
    {"retry_economics_stop",
     %{
       status: "failed",
       failure_category: "retry_economics",
       retry_economics: "failed_attempt_count_guard"
     }},
    {"route_exhausted",
     %{
       status: "failed",
       ordered_route_exhausted: true,
       response_retry_decision: "terminal_phase_failure"
     }},
    {"tool_or_live_fact",
     %{
       status: "failed",
       workflow_phase: "tool_orchestrator",
       contract_failure: "tool_loop_invalid_result"
     }},
    {"memory_or_context",
     %{
       status: "failed",
       workflow_phase: "memory_validation",
       contract_failure: "memory_validation_rejected"
     }},
    {"backend_watchdog_timeout",
     %{
       origin: "platform_turn_lifecycle",
       state: "failed",
       error_type: "timeout",
       failure_category: "backend_turn_deadline",
       timeout_layer: "backend_watchdog"
     }},
    {"runtime_worker_crash",
     %{
       origin: "platform_runtime_job",
       worker: "AgenticAssistantPlatformVe.Chat.Workers.TurnWorker",
       job_id: 123,
       turn_id: "chat_turn_safe",
       state: "discarded",
       latest_error: "** (CaseClauseError) no case clause matching"
     }},
    {"workflow_step_failed",
     %{
       origin: "platform_workflow_step",
       turn_id: "chat_turn_safe",
       stage: "answer",
       state: "failed",
       error_type: "invalid_response"
     }},
    {"cancelled_or_superseded", %{status: "failed", error_type: "stream_aborted"}},
    {"unknown", %{status: "failed"}}
  ]

  test "classifies the versioned category table with value-free evidence references" do
    for {category, evidence} <- @cases do
      diagnosis = FailureDiagnosis.diagnose(evidence, recovered: false)

      assert diagnosis.version == "failure_diagnosis_v1"
      assert diagnosis.category == category
      assert diagnosis.recovery_state == :unrecovered
      assert diagnosis.next_action.title != ""
      assert diagnosis.next_action.message != ""
      evidence_prefix = if Map.has_key?(evidence, :origin), do: "runtime.", else: "attempt."
      assert Enum.all?(diagnosis.evidence, &String.starts_with?(&1, evidence_prefix))
    end
  end

  test "uses explicit precedence for ambiguous structured workflow failures" do
    grounding =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_type: "timeout",
        workflow_phase: "tool",
        contract_failure: "unsupported_grounding_claims",
        ordered_route_exhausted: true
      })

    tool =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_type: "timeout",
        workflow_phase: "tool",
        contract_failure: "tool_loop_invalid_result",
        ordered_route_exhausted: true
      })

    structured =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_type: "timeout",
        contract_failure: "invalid_json",
        ordered_route_exhausted: true
      })

    assert grounding.rule_id == :grounding_validation
    assert tool.rule_id == :tool_or_live_fact
    assert structured.rule_id == :structured_contract

    workflow_grounding =
      FailureDiagnosis.diagnose(%{
        origin: "platform_workflow_step",
        state: "failed",
        stage: "final_answer",
        contract_failure: "unsupported_grounding_claims",
        failure_subcategory: "unsupported_store_policy",
        retry_economics: "stop"
      })

    workflow_retry_economics =
      FailureDiagnosis.diagnose(%{
        origin: "platform_workflow_step",
        state: "failed",
        stage: "answer",
        failure_category: "retry_economics",
        retry_economics: "failed_attempt_count_guard"
      })

    assert workflow_grounding.rule_id == :non_repairable_grounding
    assert workflow_retry_economics.rule_id == :retry_economics_stop

    timeout =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_type: "timeout",
        workflow_phase: "tool_orchestrator"
      })

    assert timeout.rule_id == :provider_timeout

    assert FailureDiagnosis.rule_order() == [
             :cancelled_or_superseded,
             :backend_watchdog_timeout,
             :runtime_worker_crash,
             :capability_gap_routing,
             :non_repairable_grounding,
             :retry_economics_stop,
             :final_answer_fallback_recovered,
             :authorization_or_configuration,
             :grounding_validation,
             :tool_or_live_fact,
             :memory_or_context,
             :structured_contract,
             :provider_rate_limit,
             :provider_timeout,
             :provider_transport,
             :route_exhausted,
             :workflow_step_failed,
             :unknown
           ]
  end

  test "recovered failures are advisory rather than terminal incidents" do
    recovered =
      FailureDiagnosis.diagnose(
        %{status: "failed", error_type: "timeout", ordered_route_exhausted: true},
        recovered: true
      )

    assert recovered.category == "provider_timeout"
    assert recovered.recovery_state == :recovered
    assert recovered.severity == :warning
    assert recovered.summary =~ "later stored attempt completed successfully"
    assert "attempt.siblings.status" in recovered.evidence
  end

  test "advisory-only evidence is explicit and non-terminal" do
    advisory =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_type: "timeout",
        recovery_state: "advisory_only"
      })

    assert advisory.recovery_state == :advisory_only
    assert advisory.severity == :info
    assert advisory.summary =~ "advisory-only"
  end

  test "missing failure evidence does not create a diagnosis" do
    assert FailureDiagnosis.diagnose(%{}) == nil
    assert FailureDiagnosis.diagnose(%{status: "succeeded"}) == nil
    assert FailureDiagnosis.diagnose(nil) == nil
  end

  test "unknown failures remain non-alarming and never copy evidence values" do
    private = "PRIVATE_PROVIDER_BODY_DO_NOT_COPY"

    diagnosis =
      FailureDiagnosis.diagnose(%{
        status: "failed",
        error_message: private,
        metadata: %{"raw_response" => private}
      })

    assert diagnosis.category == "unknown"
    assert diagnosis.severity == :info
    refute inspect(diagnosis) =~ private
    refute inspect(diagnosis) =~ "raw_response"
  end

  test "selects unrecovered diagnoses before recovered or unknown diagnoses" do
    recovered =
      FailureDiagnosis.diagnose(%{status: "failed", error_type: "timeout"}, recovered: true)

    unknown =
      FailureDiagnosis.diagnose(%{status: "failed", error_type: "timeout"})

    unrecovered =
      FailureDiagnosis.diagnose(%{status: "failed", error_type: "rate_limited"},
        recovered: false
      )

    assert FailureDiagnosis.primary([recovered, nil, unknown, unrecovered]) == unrecovered
  end
end
