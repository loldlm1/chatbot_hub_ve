defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.RollbackTriggerTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.RollbackTrigger

  test "returns ready when evidence is passed and sample threshold is met" do
    assert %{
             "recommendation" => "ready",
             "trigger_codes" => [],
             "automatic_rollback" => false
           } = RollbackTrigger.evaluate(summary(canary_turn_count: 12, min_canary_turns: 10))
  end

  test "holds when only the canary sample is too small" do
    assert %{
             "recommendation" => "hold",
             "trigger_codes" => ["insufficient_canary_sample"]
           } = RollbackTrigger.evaluate(summary(canary_turn_count: 4, min_canary_turns: 10))
  end

  test "recommends rollback for failed gates, unsafe metadata, and cap breaches" do
    result =
      summary(
        canary_turn_count: 12,
        min_canary_turns: 10,
        deterministic_gate_status: "failed",
        live_eval_status: "failed",
        unsafe_runtime_metadata_count: 1,
        request_cap_breach_count: 1
      )
      |> RollbackTrigger.evaluate()

    assert result["recommendation"] == "rollback_recommended"
    assert "deterministic_gate_failed" in result["trigger_codes"]
    assert "live_eval_failed" in result["trigger_codes"]
    assert "unsafe_runtime_metadata" in result["trigger_codes"]
    assert "provider_request_cap_exceeded" in result["trigger_codes"]
    assert result["rollback_target_requires_known_good_eval"] == true
  end

  defp summary(opts) do
    min_canary_turns = Keyword.get(opts, :min_canary_turns, 10)

    %{
      "assignment" => %{"status" => Keyword.get(opts, :assignment_status, "active")},
      "deterministic_gate" => %{
        "status" => Keyword.get(opts, :deterministic_gate_status, "passed")
      },
      "live_provider_eval" => %{"status" => Keyword.get(opts, :live_eval_status, "passed")},
      "kill_switch" => %{"active" => Keyword.get(opts, :kill_switch_active, false)},
      "thresholds" => %{"min_canary_turns" => min_canary_turns},
      "observation" => %{
        "canary_turn_count" => Keyword.get(opts, :canary_turn_count, min_canary_turns)
      },
      "counts" => %{
        "unsafe_runtime_metadata_count" => Keyword.get(opts, :unsafe_runtime_metadata_count, 0),
        "unsupported_workflow_shape_count" =>
          Keyword.get(opts, :unsupported_workflow_shape_count, 0),
        "provider_error_count" => Keyword.get(opts, :provider_error_count, 0),
        "schema_failure_count" => Keyword.get(opts, :schema_failure_count, 0),
        "tool_authorization_failure_count" =>
          Keyword.get(opts, :tool_authorization_failure_count, 0),
        "request_cap_breach_count" => Keyword.get(opts, :request_cap_breach_count, 0),
        "public_contract_regression_count" =>
          Keyword.get(opts, :public_contract_regression_count, 0)
      }
    }
  end
end
