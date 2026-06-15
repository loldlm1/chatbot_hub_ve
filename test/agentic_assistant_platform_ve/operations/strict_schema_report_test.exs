defmodule AgenticAssistantPlatformVe.Operations.StrictSchemaReportTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.Operations.StrictSchemaReport

  test "builds a safe strict schema report for one chat session" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Necesito ayuda privada")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: strict_attempt_metadata(session.public_id)
      })

    {:ok, _audit} =
      AttemptIOAudits.capture_request(scope, attempt, %{
        "models" => ["openai/gpt-oss-120b"],
        "messages" => [
          %{"role" => "user", "content" => "raw customer text must not appear"}
        ],
        "response_format" => %{
          "type" => "json_schema",
          "json_schema" => %{"name" => "assistant_turn_plan", "strict" => true}
        },
        "structured_outputs" => true,
        "provider" => %{"require_parameters" => true},
        "plugins" => [%{"id" => "response-healing"}]
      })

    {:ok, _audit} =
      AttemptIOAudits.capture_response(
        scope,
        attempt,
        %{
          "id" => "gen_report",
          "model" => "openai/gpt-oss-120b",
          "choices" => [
            %{"finish_reason" => "length", "message" => %{"content" => ""}}
          ],
          "provider_responses" => [
            %{
              "provider_name" => "Google",
              "endpoint_id" => "endpoint-google",
              "model_permaslug" => "openai/gpt-oss-120b",
              "status" => 200
            }
          ]
        },
        provider_http_status: 200
      )

    error =
      Error.invalid_response("Assistant planner contract is invalid", %{
        "contract_failure" => "invalid_json",
        "finish_reason" => "length",
        "provider_usage_input_tokens" => 815,
        "provider_usage_output_tokens" => 4096,
        "provider_correlation" => %{"http_status" => 200, "hub_elapsed_ms" => 22_025},
        "openrouter" => %{
          "providers" => [
            %{
              "provider_name" => "Google",
              "endpoint_id" => "endpoint-google",
              "model_permaslug" => "openai/gpt-oss-120b",
              "status" => 200
            }
          ]
        }
      })

    assert {:ok, _failed} = Attempts.mark_failed(scope, attempt, error)

    assert {:ok, report} =
             StrictSchemaReport.run(chat_session_public_id: session.public_id)

    assert report.tenant_public_id == scope.tenant_public_id
    assert report.chat_session_public_id == session.public_id
    assert report.attempt_count == 1
    assert report.strict_attempt_count == 1
    assert report.summary.response_healing_requested_count == 1
    assert report.summary.hidden_model_fallback_count == 0
    assert report.summary.planner_stages == %{"initial_plan" => 1}

    assert report.summary.strict_schema_failure_categories == %{
             "structured_output_truncated" => 1
           }

    [row] = report.attempts
    assert row.attempt_id == attempt.id
    assert row.workflow_phase == "planner"
    assert row.planner_stage == "initial_plan"
    assert row.route_id == "openrouter/openai/gpt-oss-120b"
    assert row.route_candidate_role == "primary"
    assert row.ordered_route_index == 1
    assert row.ordered_route_count == 2
    assert row.route_retry_index == 0
    assert row.route_retry_budget == 1
    assert row.request_models == ["openai/gpt-oss-120b"]
    assert row.response_format_sent == true
    assert row.structured_outputs_sent == true
    assert row.strict_schema_strict == true
    assert row.provider_require_parameters == true
    assert row.plugins_sent == true
    assert row.plugin_ids == ["response-healing"]
    assert row.response_healing_requested == true
    assert row.selected_openrouter_provider == "Google"
    assert row.finish_reason == "length"
    assert row.failure_category == "invalid_structured_output"
    assert row.strict_schema_failure_category == "structured_output_truncated"
    assert row.contract_failure == "invalid_json"
    assert row.input_tokens == 815
    assert row.output_tokens == 4096
    assert row.wall_elapsed_ms == 22_025

    refute inspect(report) =~ "raw customer text"
    refute Map.has_key?(row, :request_json_redacted)
    refute Map.has_key?(row, :response_json_redacted)
  end

  test "resolves tenant from session and excludes other session attempts" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)
    user_message = chat_message_fixture(scope, session, "Hola")
    other_user_message = chat_message_fixture(other_scope, other_session, "Hola")

    {:ok, attempt} =
      started_attempt(scope, session, user_message, 1, "openrouter/openai/gpt-oss-120b")

    {:ok, other_attempt} =
      started_attempt(
        other_scope,
        other_session,
        other_user_message,
        1,
        "openrouter/openai/gpt-oss-20b"
      )

    assert {:ok, report} =
             StrictSchemaReport.run(%{"chat_session_public_id" => session.public_id})

    assert Enum.map(report.attempts, & &1.attempt_id) == [attempt.id]
    refute Enum.any?(report.attempts, &(&1.attempt_id == other_attempt.id))
  end

  test "returns not found for unknown sessions" do
    assert {:error, :not_found} =
             StrictSchemaReport.run(chat_session_public_id: "chat_sess_missing")
  end

  defp started_attempt(scope, session, user_message, attempt_number, route_id) do
    Attempts.create_started(scope, %{
      chat_session_id: session.id,
      user_message_id: user_message.id,
      provider: "openrouter",
      model: String.replace_prefix(route_id, "openrouter/", ""),
      attempt_number: attempt_number,
      input_hash: :crypto.hash(:sha256, "prompt-#{attempt_number}"),
      input_message_count: 1,
      metadata: strict_attempt_metadata(session.public_id, route_id)
    })
  end

  defp strict_attempt_metadata(session_public_id, route_id \\ "openrouter/openai/gpt-oss-120b") do
    %{
      "session_public_id" => session_public_id,
      "workflow_phase" => "planner",
      "planner_stage" => "initial_plan",
      "phase_call_index" => 1,
      "phase_retry_index" => 0,
      "route_id" => route_id,
      "route_candidate_id" => "#{route_id}:primary:1",
      "route_candidate_index" => 1,
      "route_candidate_role" => "primary",
      "ordered_route_index" => 1,
      "ordered_route_count" => 2,
      "route_retry_index" => 0,
      "route_retry_budget" => 1,
      "requested_model" => String.replace_prefix(route_id, "openrouter/", ""),
      "structured_output_requested" => true,
      "structured_output_strict" => true,
      "structured_output_schema_name" => "assistant_turn_plan",
      "structured_output_schema_sha256" => String.duplicate("a", 64),
      "response_format_sent" => true,
      "structured_outputs_sent" => true,
      "provider_require_parameters" => true,
      "tools_sent" => false,
      "llm_response_retry_budget" => 1,
      "llm_response_retry_remaining" => 1
    }
  end
end
