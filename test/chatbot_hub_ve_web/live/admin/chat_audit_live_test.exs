defmodule ChatbotHubVeWeb.Admin.ChatAuditLiveTest do
  use ChatbotHubVeWeb.ConnCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.WorkflowStep
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.Repo

  test "turn audit renders structured planner metadata safely", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    session =
      chat_session_fixture(scope,
        metadata: %{
          "assistant_evaluation" => true,
          "evaluation_runner" => "widget_turn",
          "daily_attempt_limit" => 1000,
          "prompt_budget_mode" => "8k"
        }
      )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito reparar una pared humeda",
               client_turn_id: "structured_tool_plan_turn",
               metadata: %{
                 "assistant_evaluation" => true,
                 "evaluation_runner" => "widget_turn",
                 "daily_attempt_limit" => 1000,
                 "prompt_budget_mode" => "8k"
               }
             )

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 1,
               stage: "planner",
               status: "succeeded",
               metadata: %{
                 "workflow_contract" => "planned_answer",
                 "answer_kind" => "simple",
                 "needs_tools" => true,
                 "recommended_final_effort" => "low",
                 "normalized_query" => "reparar pared humeda",
                 "tool_plan" => [
                   %{
                     "tool" => "search_products",
                     "arguments" => %{
                       "query" => "reparar pared humeda",
                       "limit" => 5
                     }
                   }
                 ]
               }
             })
             |> Repo.insert()

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "cerebras",
               model: "gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "cerebras/gpt-oss-120b",
                 "provider_pacing" => %{"wait_ms" => 1100},
                 "provider_correlation" => %{"http_status" => 429, "received" => true}
               }
             })

    assert {:ok, _failed_attempt} =
             Attempts.mark_failed(
               scope,
               attempt,
               LLMError.rate_limited("Provider limited", %{
                 "provider_retry" => %{
                   "cooldown_ms" => 30_000,
                   "retry_after_ms" => 30_000,
                   "source" => "fallback"
                 }
               })
             )

    assert {:ok, planner_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "cerebras",
               model: "gpt-oss-120b",
               attempt_number: 2,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 8,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "cerebras/gpt-oss-120b"
               }
             })

    assert {:ok, _failed_planner_attempt} =
             Attempts.mark_failed(
               scope,
               planner_attempt,
               LLMError.invalid_response("Assistant planner contract is invalid", %{
                 "contract_failure" => "invalid_json",
                 "json_error_position" => 3,
                 "json_error_token" => "El",
                 "planner_output_length" => 64,
                 "planner_output_sha256" => "abcdef1234567890",
                 "planner_output_excerpt_redacted" => "El plan visible no era JSON."
               })
             )

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 2,
               stage: "tool",
               status: "succeeded",
               metadata: %{
                 "workflow_contract" => "planned_answer",
                 "tool_names" => ["search_products"],
                 "candidate_count" => 2,
                 "failed_tool_count" => 0
               }
             })
             |> Repo.insert()

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 3,
               stage: "answer",
               status: "succeeded",
               metadata: %{
                 "workflow_contract" => "planned_answer",
                 "final_effort" => "low"
               }
             })
             |> Repo.insert()

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/chat-turns/#{turn.public_id}")

    assert html =~ "Runtime"
    assert html =~ "Visible turn"
    assert html =~ "Provider requests"
    assert html =~ "Retry"
    assert html =~ "30000 ms"
    assert html =~ "contract=invalid_json"
    assert html =~ "pos=3"
    assert html =~ "sha=abcdef123456"
    assert html =~ "El plan visible no era JSON."
    assert html =~ "planned_answer"
    assert html =~ "planner -&gt; server tools -&gt; answer"
    assert html =~ "One shopper-visible turn can contain planner"
    assert html =~ "widget_turn"
    assert html =~ "1000"
    assert html =~ "8k"
    assert html =~ "search_products"
    assert html =~ "1 planned tool"
    assert html =~ "Sanitized tool plan"
  end

  test "session audit exposes evaluation runner and effective runtime", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()

    session =
      chat_session_fixture(scope,
        metadata: %{
          "assistant_evaluation" => true,
          "evaluation_runner" => "widget_turn",
          "daily_attempt_limit" => 1000,
          "prompt_budget_mode" => "8k"
        }
      )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Necesito una recomendacion",
               client_turn_id: "session_runtime_turn",
               metadata: %{
                 "assistant_evaluation" => true,
                 "evaluation_runner" => "widget_turn",
                 "daily_attempt_limit" => 1000,
                 "prompt_budget_mode" => "8k"
               }
             )

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 1,
               stage: "planner",
               status: "succeeded",
               metadata: %{"workflow_contract" => "planned_answer"}
             })
             |> Repo.insert()

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 2,
               stage: "tool",
               status: "succeeded",
               metadata: %{"workflow_contract" => "planned_answer"}
             })
             |> Repo.insert()

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 3,
               stage: "answer",
               status: "succeeded",
               metadata: %{"workflow_contract" => "planned_answer"}
             })
             |> Repo.insert()

    assert {:ok, planner_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "cerebras",
               model: "gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 8,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "cerebras/gpt-oss-120b"
               }
             })

    assert {:ok, _failed_planner_attempt} =
             Attempts.mark_failed(
               scope,
               planner_attempt,
               LLMError.invalid_response("Assistant planner contract is invalid", %{
                 "contract_failure" => "invalid_json",
                 "json_error_position" => 7,
                 "planner_output_length" => 28,
                 "planner_output_sha256" => "123456abcdef7890",
                 "planner_output_excerpt_redacted" => "Salida del proveedor no JSON."
               })
             )

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/chat-sessions/#{session.public_id}")

    assert html =~ "Runtime"
    assert html =~ "Visible turns"
    assert html =~ "planned_answer"
    assert html =~ "planner -&gt; server tools -&gt; answer"
    assert html =~ "shopper-visible widget turns"
    assert html =~ "contract=invalid_json"
    assert html =~ "pos=7"
    assert html =~ "sha=123456abcdef"
    assert html =~ "Salida del proveedor no JSON."
    assert html =~ "widget_turn"
    assert html =~ "1000"
    assert html =~ "8k"
  end
end
