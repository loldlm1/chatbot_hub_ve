defmodule AgenticAssistantPlatformVe.LLM.ProviderPathEventsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvent
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  test "captures one row for each safe OpenRouter provider response path" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{
          "workflow_phase" => "planner",
          "requested_model" => "openai/gpt-oss-120b",
          "route_id" => "openrouter/openai/gpt-oss-120b",
          "route_candidate_id" => "openrouter/openai/gpt-oss-120b",
          "route_candidate_provider_strategy" => "weighted",
          "structured_output_requested" => true,
          "structured_output_strict" => true,
          "response_format_sent" => true,
          "tools_sent" => false,
          "reasoning_enabled" => true,
          "reasoning_effort" => "high",
          "reasoning_exclude" => true,
          "reasoning_policy" => "tenant_phase_reasoning",
          "tool_chain_evidence_status" => "sufficient",
          "tool_loop_conclusion_present" => true
        }
      })

    {:ok, %{message: assistant_message}} =
      Chat.append_assistant_message(scope, session, "Hola, estoy aqui.",
        metadata: %{provider: "openrouter"}
      )

    response =
      %Response{
        content: ~s({"completion_mode":"answer_now","simple_answer_text":"Hola"}),
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        latency_ms: 123,
        usage: Usage.new(%{input_tokens: 10, output_tokens: 4, estimated_cost_micros: 25}),
        metadata: %{
          "finish_reason" => "stop",
          "provider_response" => "raw body must not be copied",
          "openrouter" => %{
            "providers" => [
              %{
                "provider_name" => "Provider A",
                "endpoint_id" => "endpoint-a",
                "model_permaslug" => "openai/gpt-oss-120b",
                "status" => 503,
                "latency" => 250,
                "body" => "raw"
              },
              %{
                "provider_name" => "Provider B",
                "endpoint_id" => "endpoint-b",
                "model_permaslug" => "openai/gpt-oss-120b",
                "status" => 200,
                "latency" => 800
              }
            ]
          },
          "provider_correlation" => %{
            "http_status" => 200,
            "received" => true,
            "generation_id" => "gen-123",
            "hub_elapsed_ms" => 123
          }
        }
      }

    assert {:ok, _succeeded} =
             Attempts.mark_succeeded(scope, attempt, response, assistant_message)

    assert [failed_path, succeeded_path] =
             ProviderPathEvents.list_for_attempts(scope, [attempt.id])

    assert failed_path.openrouter_provider_name == "Provider A"
    assert failed_path.openrouter_status == 503
    assert failed_path.path_status == "failed"

    assert succeeded_path.openrouter_provider_name == "Provider B"
    assert succeeded_path.openrouter_status == 200
    assert succeeded_path.path_status == "succeeded"
    assert succeeded_path.request_flags["structured_output_requested"] == true
    assert succeeded_path.request_flags["response_format_sent"] == true
    assert succeeded_path.request_flags["reasoning_enabled"] == true
    assert succeeded_path.request_flags["reasoning_effort"] == "high"
    assert succeeded_path.request_flags["reasoning_exclude"] == true
    assert succeeded_path.request_flags["reasoning_policy"] == "tenant_phase_reasoning"
    assert succeeded_path.request_flags["tool_chain_evidence_status"] == "sufficient"
    assert succeeded_path.request_flags["tool_loop_conclusion_present"] == true
    assert succeeded_path.metadata["finish_reason"] == "stop"
    assert succeeded_path.metadata["wall_elapsed_ms"] == 123
    assert succeeded_path.metadata["provider_elapsed_ms"] == 800
    assert succeeded_path.metadata["output_tokens_per_second"] == 32.52
    assert succeeded_path.metadata["provider_output_tokens_per_second"] == 5.0
    refute succeeded_path.metadata["provider_response"]
  end

  test "captures terminal failures and enforces tenant scoping" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{
          "workflow_phase" => "answer",
          "requested_model" => "openai/gpt-oss-120b",
          "route_id" => "openrouter/openai/gpt-oss-120b",
          "route_candidate_id" => "openrouter/openai/gpt-oss-120b",
          "route_candidate_role" => "primary",
          "ordered_route_index" => 1,
          "ordered_route_count" => 2,
          "route_retry_index" => 1,
          "route_retry_budget" => 1,
          "ordered_route_exhausted" => true,
          "ordered_route_fallback_reason" => "missing_message_content",
          "response_retry_decision" => "ordered_route_fallback",
          "structured_output_requested" => true,
          "structured_output_strict" => true,
          "response_format_sent" => true,
          "provider_require_parameters" => true
        }
      })

    assert {:ok, failed} =
             Attempts.mark_failed(
               scope,
               attempt,
               Error.invalid_response("Invalid structured response", %{
                 "contract_failure" => "missing_message_content",
                 "openrouter" => %{
                   "providers" => [
                     %{
                       "provider_name" => "Provider C",
                       "endpoint_id" => "endpoint-c",
                       "status" => 200
                     }
                   ]
                 }
               })
             )

    assert [event] = ProviderPathEvents.list_for_attempts(scope, [failed.id])
    assert event.attempt_status == "failed"
    assert event.path_status == "succeeded"
    assert event.failure_category == "structured_contract_failure"
    assert event.contract_failure == "missing_message_content"
    assert event.openrouter_provider_name == "Provider C"
    assert event.route_id == "openrouter/openai/gpt-oss-120b"
    assert event.route_candidate_role == "primary"
    assert event.request_flags["ordered_route_index"] == 1
    assert event.request_flags["ordered_route_count"] == 2
    assert event.request_flags["route_retry_index"] == 1
    assert event.request_flags["route_retry_budget"] == 1
    assert event.request_flags["ordered_route_exhausted"] == true
    assert event.request_flags["ordered_route_fallback_reason"] == "missing_message_content"
    assert event.request_flags["response_retry_decision"] == "ordered_route_fallback"
    assert event.request_flags["provider_require_parameters"] == true

    assert [
             %{
               workflow_phase: "answer",
               route_id: "openrouter/openai/gpt-oss-120b",
               failure_category: "structured_contract_failure",
               count: 1
             }
           ] = ProviderPathEvents.recent_statistics(scope, workflow_phase: "answer", limit: 5)

    assert ProviderPathEvents.list_for_attempts(other_scope, [failed.id]) == []
  end

  test "prunes expired provider path events" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "planner"}
      })

    {:ok, failed} = Attempts.mark_failed(scope, attempt, Error.timeout())
    assert [event] = ProviderPathEvents.list_for_attempts(scope, [failed.id])

    ProviderPathEvent
    |> Repo.get!(event.id)
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :day))
    |> Repo.update!()

    assert {:ok, 1} = ProviderPathEvents.prune_expired()
    assert ProviderPathEvents.list_for_attempts(scope, [failed.id]) == []
  end
end
