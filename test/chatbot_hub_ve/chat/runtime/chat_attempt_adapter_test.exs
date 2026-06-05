defmodule ChatbotHubVe.Chat.Runtime.ChatAttemptAdapterTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.Runtime.ChatAttemptAdapter
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.Request

  @primary_route "openrouter/openai/gpt-oss-120b"
  @fallback_route "openrouter/openai/gpt-oss-20b"
  @primary_model "openai/gpt-oss-120b"
  @fallback_model "openai/gpt-oss-20b"

  test "plans same-route retries from the requested route model, not the response model" do
    request = request()

    failed_attempt =
      failed_attempt(%{
        "requested_model" => @primary_model,
        "route_id" => @primary_route
      })
      |> Map.put(:model, @fallback_model)

    error =
      Error.invalid_response("Planner output was invalid", %{"contract_failure" => "invalid_json"})

    result =
      ChatAttemptAdapter.failed_result(
        %{attempts: [failed_attempt]},
        error,
        request,
        phase_opts(route_ids: [@primary_route, @fallback_route])
      )

    decision =
      ChatAttemptAdapter.retry_decision(
        %{attempts: [failed_attempt]},
        error,
        request,
        phase_opts(route_ids: [@primary_route, @fallback_route])
      )

    assert result.status == :contract_error
    assert result.plan.model == @primary_model
    assert result.plan.selected_model == @primary_model
    assert result.plan.route_id == @primary_route
    assert result.classification.failure == "invalid_json"

    assert decision.action == :retry_same_route
    assert Keyword.get(decision.llm_opts, :structured_contract_retry) == true
    assert Keyword.get(decision.llm_opts, :retry_policy) == "structured_contract_retry"
    assert Keyword.get(decision.llm_opts, :model) == @primary_model
    assert Keyword.get(decision.llm_opts, :models) == [@primary_model]
    refute Keyword.has_key?(decision.llm_opts, :openrouter_primary_model_contract_retry)
  end

  test "falls through to remaining ordered routes when same-route retry budget is exhausted" do
    request = request()

    failed_attempt =
      failed_attempt(%{
        "requested_model" => @primary_model,
        "route_id" => @primary_route,
        "phase_retry_index" => 1,
        "route_retry_index" => 1,
        "retry_policy" => "structured_contract_retry"
      })

    error =
      Error.invalid_response("Planner output was still invalid", %{
        "contract_failure" => "invalid_json"
      })

    decision =
      ChatAttemptAdapter.retry_decision(
        %{attempts: [failed_attempt]},
        error,
        request,
        phase_opts(
          route_ids: [@primary_route, @fallback_route],
          llm_response_retry_budget_remaining: 0,
          retry_policy: "structured_contract_retry"
        )
      )

    assert decision.action == :ordered_route_fallback
    assert decision.route_ids == [@fallback_route]
    assert Keyword.get(decision.llm_opts, :route_ids) == [@fallback_route]
    assert Keyword.get(decision.llm_opts, :retry_policy) == "ordered_route_fallback"
    assert Keyword.get(decision.llm_opts, :fallback_from_route_id) == @primary_route
    assert Keyword.get(decision.llm_opts, :phase_retry_index) == 2
    assert Keyword.get(decision.llm_opts, :route_retry_index) == 0
  end

  test "keeps refusal failures terminal" do
    request = request()
    failed_attempt = failed_attempt(%{"route_id" => @primary_route})

    error =
      Error.invalid_response("Provider returned a refusal", %{
        "contract_failure" => "missing_message_content",
        "message_refusal_present" => true
      })

    decision =
      ChatAttemptAdapter.retry_decision(
        %{attempts: [failed_attempt]},
        error,
        request,
        phase_opts(route_ids: [@primary_route, @fallback_route])
      )

    assert decision.action == :stop
    assert decision.terminal? == true
    assert decision.reason == "message_refusal"
  end

  test "delegates retry execution through injected chat phase operations" do
    test_pid = self()
    request = request()
    failed_attempt = failed_attempt(%{"route_id" => @primary_route})
    error = Error.invalid_response("Invalid JSON", %{"contract_failure" => "invalid_json"})
    opts = phase_opts(route_ids: [@primary_route, @fallback_route])

    ops = %{
      complete_phase: fn payload ->
        send(test_pid, {:complete_phase, payload})
        {:ok, :response, :started_attempt, [:provider_failed_attempt]}
      end
    }

    on_success = fn updated_opts ->
      send(test_pid, {:on_success, updated_opts})
      {:ok, Map.take(updated_opts, [:attempts, :llm_opts, :response, :started_attempt])}
    end

    assert {:ok, result} =
             ChatAttemptAdapter.retry_phase(%{
               opts: %{
                 scope: :scope,
                 session: :session,
                 user_message: :user_message,
                 request: request,
                 llm_opts: opts,
                 grounding_context: :grounding_context,
                 retrieval_trace: :retrieval_trace,
                 ops: ops
               },
               failure: %{attempts: [failed_attempt], reason: error},
               error: error,
               phase_opts_key: :llm_opts,
               on_success: on_success
             })

    assert_received {:complete_phase, payload}
    assert payload.attempt_number == 2
    assert payload.request == request
    assert Keyword.get(payload.llm_opts, :structured_contract_retry) == true
    assert Keyword.get(payload.llm_opts, :retry_policy) == "structured_contract_retry"

    assert_received {:on_success, updated_opts}
    assert updated_opts.response == :response
    assert updated_opts.started_attempt == :started_attempt
    assert result.attempts == [failed_attempt, :provider_failed_attempt]
  end

  defp request do
    %Request{
      tenant_scope: :scope,
      session_public_id: "sess_test",
      model: @primary_model,
      max_output_tokens: 512,
      messages: [LLMMessage.new!(:user, "Hola")],
      metadata: %{
        "workflow_phase" => "planner",
        "workflow_contract" => "planned_tool_answer",
        "input_hash" => :crypto.hash(:sha256, "prompt"),
        "input_message_count" => 1,
        "response_format" => %{
          "type" => "json_schema",
          "json_schema" => %{"name" => "assistant_turn_plan", "strict" => true}
        }
      }
    }
  end

  defp failed_attempt(metadata) do
    %Attempt{
      id: System.unique_integer([:positive]),
      provider: "openrouter",
      model: @primary_model,
      status: "failed",
      attempt_number: 1,
      metadata:
        Map.merge(
          %{
            "requested_provider" => "openrouter",
            "requested_model" => @primary_model,
            "workflow_phase" => "planner",
            "attempt_type" => "planner",
            "phase_retry_index" => 0,
            "route_retry_index" => 0,
            "response_format_sent" => true,
            "structured_outputs_sent" => true
          },
          metadata
        )
    }
  end

  defp phase_opts(extra_opts) do
    [
      provider: :openrouter,
      model: @primary_model,
      models: [@primary_model],
      route_ids: [],
      attempt_type: "planner",
      phase_retry_index: 0,
      route_retry_index: 0,
      structured_outputs: true,
      tools_enabled: false
    ]
    |> Keyword.merge(extra_opts)
  end
end
