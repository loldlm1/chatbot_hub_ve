defmodule AgenticAssistantPlatformVe.LLM.AttemptRetryPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.AttemptPlan
  alias AgenticAssistantPlatformVe.LLM.AttemptRetryPolicy
  alias AgenticAssistantPlatformVe.LLM.AttemptRuntime.Result
  alias AgenticAssistantPlatformVe.LLM.ContractFailure
  alias AgenticAssistantPlatformVe.LLM.Error

  @primary_route "openrouter/deepseek/deepseek-v4-flash"
  @fallback_route "openrouter/google/gemini-3.1-flash-lite"

  test "same-route contract retry consumes response retry budget exactly once" do
    result = contract_result("invalid_json")

    decision =
      AttemptRetryPolicy.decide(result,
        route_id: @primary_route,
        route_ids: [@primary_route, @fallback_route],
        llm_response_retry_budget: 1
      )

    assert decision.action == :retry_same_route
    assert decision.retry_policy == "structured_contract_retry"
    assert decision.consume_response_retry_budget? == true
    assert decision.metadata["retry_economics"] == nil
    assert Keyword.fetch!(decision.llm_opts, :llm_response_retry_budget_remaining) == 0
    assert Keyword.fetch!(decision.llm_opts, :route_id) == @primary_route
    assert Keyword.fetch!(decision.llm_opts, :route_retry_index) == 1
    assert Keyword.fetch!(decision.llm_opts, :phase_retry_index) == 1

    retried_result =
      result
      |> Map.update!(:plan, &%{&1 | phase_retry_index: 1, route_retry_index: 1})

    fallback_decision = AttemptRetryPolicy.decide(retried_result, decision.llm_opts, [result])

    assert fallback_decision.action == :ordered_route_fallback
    assert fallback_decision.retry_policy == "ordered_route_fallback"
    assert fallback_decision.route_ids == [@fallback_route]
    assert Keyword.fetch!(fallback_decision.llm_opts, :route_ids) == [@fallback_route]
    assert Keyword.fetch!(fallback_decision.llm_opts, :route_id) == @fallback_route

    assert Keyword.fetch!(fallback_decision.llm_opts, :candidate_route_ids) == [
             @primary_route,
             @fallback_route
           ]

    refute Keyword.has_key?(fallback_decision.llm_opts, :llm_response_retry_budget_remaining)
  end

  test "provider timeout falls through to remaining ordered routes" do
    error = Error.timeout("Provider timed out")
    result = provider_error_result(error)

    decision =
      AttemptRetryPolicy.decide(result,
        route_id: @primary_route,
        route_ids: [@primary_route, @fallback_route]
      )

    assert decision.action == :ordered_route_fallback
    assert decision.route_ids == [@fallback_route]
    assert Keyword.fetch!(decision.llm_opts, :ordered_route_fallback_reason) == "timeout"
  end

  test "refusals and terminal provider failures do not fallback" do
    refusal =
      Error.invalid_response("refusal", %{
        "contract_failure" => "missing_message_content",
        "message_refusal_present" => true
      })

    for error <- [
          refusal,
          Error.safety_blocked(),
          Error.unauthorized(),
          Error.payment_required(),
          Error.budget_exceeded(),
          Error.content_too_large()
        ] do
      result = provider_error_result(error)

      decision =
        AttemptRetryPolicy.decide(result,
          route_id: @primary_route,
          route_ids: [@primary_route, @fallback_route]
        )

      assert decision.action == :stop
      assert decision.terminal? == true
    end
  end

  test "handles AgentMemory structured validation failures without chat dependencies" do
    error =
      Error.invalid_response("Memory validation output failed contract", %{
        "contract_failure" => "unsafe_semantic_validation_output"
      })

    result =
      %Result{
        status: :contract_error,
        plan:
          AttemptPlan.new!(%{
            provider: :fake,
            model: "fake:test",
            attempt_type: "memory_validation",
            workflow_phase: "agent_memory",
            response_format: %{
              "type" => "json_schema",
              "json_schema" => %{"name" => "agent_memory.memory_validation", "strict" => true}
            },
            structured_outputs: true
          }),
        error: error,
        classification: ContractFailure.classify(error),
        metadata: %{}
      }

    decision =
      AttemptRetryPolicy.decide(result,
        provider: :fake,
        model: "fake:test",
        llm_response_retry_budget: 1
      )

    assert decision.action == :retry_same_route
    assert decision.retry_policy == "structured_contract_retry"
    assert Keyword.fetch!(decision.llm_opts, :llm_response_retry_budget_remaining) == 0
  end

  test "repairable grounding wording retries same route but does not route fallback after budget is spent" do
    result = contract_result("unsupported_grounding_claims")

    decision =
      AttemptRetryPolicy.decide(result,
        route_id: @primary_route,
        route_ids: [@primary_route, @fallback_route],
        llm_response_retry_budget: 1
      )

    assert decision.action == :retry_same_route
    assert decision.retry_policy == "structured_contract_retry"
    assert decision.failure == "unsupported_grounding_claims"
    assert decision.metadata["failure_subcategory"] == "repairable_wording"
    assert decision.metadata["retry_economics"] == "same_route_retry"
    assert Keyword.fetch!(decision.llm_opts, :llm_response_retry_budget_remaining) == 0

    retried_result =
      result
      |> Map.update!(:plan, &%{&1 | phase_retry_index: 1, route_retry_index: 1})

    stop_decision = AttemptRetryPolicy.decide(retried_result, decision.llm_opts, [result])

    assert stop_decision.action == :stop
    assert stop_decision.terminal? == true
    assert stop_decision.reason == "unsupported_grounding_claims"
    refute Keyword.get(stop_decision.llm_opts, :retry_policy) == "ordered_route_fallback"
  end

  test "unsupported current capability grounding failures stop without same-route retry" do
    result =
      contract_result("unsupported_grounding_claims", %{
        "planner_fast_path" => true,
        "capability_gap_recoverable" => true,
        "unsupported_claim_categories" => ["purchasability"]
      })

    decision =
      AttemptRetryPolicy.decide(result,
        route_id: @primary_route,
        route_ids: [@primary_route, @fallback_route],
        llm_response_retry_budget: 1
      )

    assert decision.action == :stop
    assert decision.terminal? == true
    assert decision.reason == "unsupported_grounding_claims"
    assert decision.metadata["failure_subcategory"] == "unsupported_current_capability"
    assert decision.metadata["retry_economics"] == "stop"
  end

  test "unsupported evidence facts use ordered route fallback without same-route retry" do
    result =
      contract_result("unsupported_grounding_claims", %{
        "unsupported_claim_categories" => ["price", "availability"]
      })

    decision =
      AttemptRetryPolicy.decide(result,
        route_id: @primary_route,
        route_ids: [@primary_route, @fallback_route],
        llm_response_retry_budget: 1
      )

    assert decision.action == :ordered_route_fallback
    assert decision.retry_policy == "ordered_route_fallback"
    assert decision.metadata["failure_subcategory"] == "unsupported_evidence_fact"
    assert decision.metadata["retry_economics"] == "route_fallback"
    assert Keyword.fetch!(decision.llm_opts, :route_id) == @fallback_route
    refute Keyword.get(decision.llm_opts, :structured_contract_retry)
  end

  defp contract_result(failure, metadata \\ %{}) do
    error =
      Error.invalid_response(
        "Contract failed",
        Map.put(metadata, "contract_failure", failure)
      )

    %Result{
      status: :contract_error,
      plan:
        AttemptPlan.new!(%{
          provider: :openrouter,
          model: "deepseek/deepseek-v4-flash",
          route_id: @primary_route,
          route_ids: [@primary_route, @fallback_route],
          response_format: %{
            "type" => "json_schema",
            "json_schema" => %{"name" => "assistant_turn_plan", "strict" => true}
          },
          structured_outputs: true
        }),
      error: error,
      classification: ContractFailure.classify(error),
      metadata: %{}
    }
  end

  defp provider_error_result(%Error{} = error) do
    %Result{
      status: :provider_error,
      plan:
        AttemptPlan.new!(%{
          provider: :openrouter,
          model: "deepseek/deepseek-v4-flash",
          route_id: @primary_route,
          route_ids: [@primary_route, @fallback_route]
        }),
      error: error,
      classification: ContractFailure.classify(error),
      metadata: %{}
    }
  end
end
