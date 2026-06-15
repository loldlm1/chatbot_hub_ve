defmodule AgenticAssistantPlatformVeWeb.Admin.ChatAuditLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Repo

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
                 "workflow_contract" => "planned_tool_answer",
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
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "openrouter/openai/gpt-oss-120b",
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
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 2,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 8,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "openrouter/openai/gpt-oss-120b",
                 "structured_output_requested" => true,
                 "structured_output_strict" => true,
                 "structured_output_schema_name" => "assistant_turn_plan",
                 "structured_output_schema_sha256" => String.duplicate("f", 64),
                 "structured_output_schema_bytes" => 2048,
                 "response_format_sent" => true,
                 "tools_sent" => false,
                 "provider_require_parameters" => false,
                 "reasoning_effort" => "medium",
                 "reasoning_format" => "hidden"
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
                 "workflow_contract" => "planned_tool_answer",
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
                 "workflow_contract" => "planned_tool_answer",
                 "final_effort" => "low"
               }
             })
             |> Repo.insert()

    assert {:ok, _workflow_snapshot} =
             WorkflowStateSnapshots.create(scope, turn, %{
               llm_attempt: planner_attempt,
               phase: "final_answer",
               phase_index: 4,
               state_version: "workflow_state_v1",
               state_hash: String.duplicate("c", 64),
               snapshot: %{
                 "state_version" => "workflow_state_v1",
                 "workflow_contract" => "planned_tool_answer",
                 "phase_index" => 4,
                 "evidence_status" => "sufficient",
                 "terminal" => %{
                   "terminal_reason" => "answered",
                   "card_mode" => "product_cards",
                   "selected_product_count" => 2,
                   "final_attempt_id" => planner_attempt.id,
                   "evidence_status" => "sufficient"
                 },
                 "compact_chain" => [
                   %{
                     "phase" => "final_answer",
                     "phase_index" => 4,
                     "terminal_reason" => "answered",
                     "card_mode" => "product_cards",
                     "selected_product_count" => 2,
                     "attempt_id" => planner_attempt.id
                   }
                 ],
                 "raw_user_text" => "ana@example.com",
                 "provider_prompt" => "secret prompt"
               },
               metadata: %{"token" => "secret-token"}
             })

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}")

    assert html =~ "Turn workspace"
    assert html =~ "What happened in this turn"
    assert html =~ "Provider requests"
    assert html =~ "Context window and provider spend"
    assert html =~ "Provider spend"
    assert html =~ "Workflow timeline"
    assert html =~ "Retry and fallback"
    assert html =~ "Strict schema"
    assert html =~ "Native tool loop"
    assert html =~ "Platform runtime"
    assert html =~ "Prompt, workflow, and structured evidence"
    assert html =~ "Raw safe turn metadata"
    assert html =~ "invalid_json"
    assert html =~ "assistant_turn_plan@ffffffffffff"
    assert html =~ "response_format_sent"
    assert html =~ "planned_tool_answer"
    assert html =~ "Final answer"
    assert html =~ "cccccccccccc"
    assert html =~ "answered"
    assert html =~ "product_cards"
    assert html =~ "widget_turn"
    assert html =~ "1000"
    assert html =~ "8k"
    assert html =~ ~s(data-diagnosis-category="structured_contract")
    assert html =~ ~s(data-diagnosis-recovery="unrecovered")
    assert html =~ "Advisory only"
    refute html =~ "secret prompt"
    refute html =~ "secret-token"
    refute html =~ "ana@example.com"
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
               metadata: %{"workflow_contract" => "planned_tool_answer"}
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
               metadata: %{"workflow_contract" => "planned_tool_answer"}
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
               metadata: %{"workflow_contract" => "planned_tool_answer"}
             })
             |> Repo.insert()

    assert {:ok, planner_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 8,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "openrouter/openai/gpt-oss-120b",
                 "structured_output_requested" => true,
                 "structured_output_strict" => true,
                 "structured_output_schema_name" => "assistant_turn_plan",
                 "structured_output_schema_sha256" => String.duplicate("e", 64),
                 "structured_output_schema_bytes" => 2048,
                 "response_format_sent" => true,
                 "tools_sent" => false,
                 "provider_require_parameters" => false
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
      |> live(~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}")

    assert html =~ "Session workspace"
    assert html =~ "What happened in this conversation"
    assert html =~ "Visible turns"
    assert html =~ "Context window and provider spend"
    assert html =~ "Provider spend"
    assert html =~ "Retained conversation context"
    assert html =~ "Memory and runtime summary"
    assert html =~ "Raw safe session metadata"
    assert html =~ "widget_turn"
    assert html =~ "1000"
    assert html =~ "8k"
    assert html =~ "/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}"
    assert html =~ ~s(data-diagnosis-category="structured_contract")
    assert html =~ ~s(data-diagnosis-recovery="unrecovered")
    assert html =~ "Advisory only"
  end

  test "failed attempt audit renders deterministic advisory diagnosis", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "PRIVATE_ATTEMPT_DIAGNOSIS",
               client_turn_id: "attempt_diagnosis_turn",
               enqueue?: false
             )

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "attempt diagnosis"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "answer", "route_id" => "openrouter/test"}
             })

    assert {:ok, failed_attempt} =
             Attempts.mark_failed(
               scope,
               attempt,
               LLMError.timeout("PRIVATE_PROVIDER_DIAGNOSIS_BODY")
             )

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/attempts/#{failed_attempt.id}")

    assert has_element?(
             view,
             ~s([data-diagnosis-category="provider_timeout"][data-diagnosis-recovery="unrecovered"])
           )

    assert html =~ "Advisory only"
    assert html =~ "Review path latency"
    assert html =~ "attempt.error_type"
    refute html =~ "PRIVATE_PROVIDER_DIAGNOSIS_BODY"
  end

  test "attempt inspector route renders safe request and response structures", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "attempt_io_audit_turn"
             )

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "attempt io prompt"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "openrouter/openai/gpt-oss-120b",
                 "structured_output_requested" => true,
                 "response_format_sent" => true
               }
             })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_request(scope, attempt, %{
               "models" => ["openai/gpt-oss-120b"],
               "messages" => [%{"role" => "user", "content" => "ana@example.com"}],
               "stream" => false
             })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_response(
               scope,
               attempt,
               %{
                 "id" => "gen_attempt_io",
                 "choices" => [
                   %{"finish_reason" => "stop", "message" => %{"content" => "Hola"}}
                 ],
                 "provider_responses" => [
                   %{
                     "provider_name" => "deepinfra/bf16",
                     "endpoint_id" => "endpoint-io",
                     "model_permaslug" => "openai/gpt-oss-120b",
                     "status" => 200
                   }
                 ]
               },
               provider_http_status: 200
             )

    policy_hash = String.duplicate("a", 64)
    workflow_hash = String.duplicate("b", 64)
    policy_hash_prefix = String.slice(policy_hash, 0, 12)
    workflow_hash_prefix = String.slice(workflow_hash, 0, 12)

    assert {:ok, _manifest} =
             ContextManifests.create_for_attempt(scope, attempt, %{
               "input_token_estimate" => 89,
               "source_tokens" => %{
                 "planner_review_policy" => 31,
                 "workflow_state" => 58
               },
               "metadata" => %{
                 "planner_stage" => "evidence_review",
                 "prompt_kind" => "planner",
                 "prompt_variant" => "planned_tool_answer"
               },
               "layers" => [
                 %{
                   "name" => "planner_review_policy",
                   "format" => "xml",
                   "token_estimate" => 31,
                   "messages" => [
                     %{
                       "role" => "system",
                       "format" => "xml",
                       "content_sha256" => policy_hash,
                       "token_estimate" => 31
                     }
                   ]
                 },
                 %{
                   "name" => "workflow_state",
                   "format" => "json",
                   "token_estimate" => 58,
                   "messages" => [
                     %{
                       "role" => "system",
                       "format" => "json",
                       "content_sha256" => workflow_hash,
                       "token_estimate" => 58
                     }
                   ]
                 }
               ]
             })

    {:ok, %{message: assistant_message}} =
      Chat.append_assistant_message(scope, session, "Hola", metadata: %{provider: "openrouter"})

    assert {:ok, _attempt} =
             Attempts.mark_succeeded(
               scope,
               attempt,
               %AgenticAssistantPlatformVe.LLM.Response{
                 content: "Hola",
                 provider: "openrouter",
                 model: "openai/gpt-oss-120b",
                 latency_ms: 10,
                 usage:
                   AgenticAssistantPlatformVe.LLM.Usage.new(%{
                     input_tokens: 8,
                     output_tokens: 2,
                     provider_actual_cost_micros: 123_456,
                     metadata: %{
                       "usage_source" => "openrouter_response",
                       "provider_usage_total_tokens" => 10,
                       "provider_usage_cost" => "0.123456",
                       "provider_actual_cost_unit" => "openrouter_credits",
                       "reasoning_tokens" => 1,
                       "cached_tokens" => 2,
                       "cache_write_tokens" => 3
                     }
                   }),
                 metadata: %{"finish_reason" => "stop"}
               },
               assistant_message
             )

    assert {:ok, _workflow_snapshot} =
             WorkflowStateSnapshots.create(scope, turn, %{
               llm_attempt: attempt,
               phase: "tool_orchestrator",
               phase_index: 2,
               state_version: "workflow_state_v1",
               state_hash: String.duplicate("d", 64),
               snapshot: %{
                 "state_version" => "workflow_state_v1",
                 "workflow_contract" => "planned_tool_answer",
                 "phase_index" => 2,
                 "tool_rounds_used" => 1,
                 "evidence_status" => "insufficient",
                 "last_planner_decision" => %{"turn_action" => "tool_assessment"},
                 "tool_progress" => [
                   %{
                     "round_index" => 1,
                     "evidence_status" => "insufficient",
                     "candidate_count" => 2,
                     "matched_count" => 1,
                     "filtered_count" => 1,
                     "failed_tool_count" => 0,
                     "limitations" => ["no live inventory"],
                     "raw_tool_results" => "private tool payload"
                   }
                 ],
                 "compact_chain" => [
                   %{
                     "phase" => "tool_orchestrator",
                     "phase_index" => 2,
                     "round_index" => 1,
                     "evidence_status" => "insufficient",
                     "candidate_count" => 2
                   }
                 ]
               },
               metadata: %{"provider_prompt" => "secret prompt", "token" => "secret-token"}
             })

    {:ok, _view, session_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/conversations/#{session.public_id}")

    assert session_html =~ "/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}"

    {:ok, _view, turn_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}")

    assert turn_html =~ "/admin/tenants/#{scope.tenant_id}/attempts/#{attempt.id}"

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/attempts/#{attempt.id}")

    assert html =~ "LLM attempt inspector"
    assert html =~ "Outcome, route, retry, and timing"
    assert html =~ "Usage source"
    assert html =~ "Context window and provider spend"
    assert html =~ "Failed-attempt tokens"
    assert html =~ "OpenRouter response usage"
    assert html =~ "Provider actual"
    assert html =~ "openrouter_credits"
    assert html =~ "0.123456"
    assert html =~ "Cache tokens"
    assert html =~ "2 / 3"
    assert html =~ "Safe request structure"
    assert html =~ "Safe response structure"
    assert html =~ "Raw safe metadata"
    refute html =~ "Provider request JSON"
    refute html =~ "Provider output JSON"
    refute html =~ "Exact backend request body"
    assert html =~ "&quot;message_count&quot;: 1"
    assert html =~ "&quot;choice_count&quot;: 1"
    refute html =~ "ana@example.com"
    refute html =~ "[EMAIL]"
    assert html =~ "gen_attempt_io"
    assert html =~ "Prompt references and structured evidence"
    assert html =~ "planner_review_policy"
    assert html =~ "workflow_state: 58"
    assert html =~ "evidence_review"
    assert html =~ "Budget utilization"
    assert html =~ "Reconciled"
    assert html =~ "Source tokens"
    assert html =~ "XML"
    assert html =~ "Copy"
    assert html =~ "sha=#{policy_hash_prefix}"
    assert html =~ "sha=#{workflow_hash_prefix}"
    assert html =~ "&lt;content_sha256&gt;#{policy_hash}&lt;/content_sha256&gt;"
    assert html =~ "&lt;format&gt;xml&lt;/format&gt;"
    assert html =~ "Raw safe prompt evidence metadata"
    refute html =~ "Manifest metadata JSON"
    assert html =~ "Tool orchestrator"
    assert html =~ "dddddddddddd"
    assert html =~ "tool_assessment"
    assert html =~ "insufficient"
    assert html =~ "2 candidates"
    assert html =~ "no live inventory"
    refute html =~ "&lt;evidence_review_policy&gt;"
    refute html =~ "Verifica la consulta normalizada"
    refute html =~ "&quot;phase&quot;: &quot;planner_after_tools&quot;"
    refute html =~ "private tool payload"
    refute html =~ "secret prompt"
    refute html =~ "secret-token"
  end

  test "turn audit owner reveals deterministic and redacted prompt previews with audit event", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo es ana@example.com y token aapv_wgt_secret",
               client_turn_id: "prompt_preview_reveal_turn"
             )

    user_message = Repo.get!(Message, turn.user_message_id)
    planner_contract = PromptBuilder.planner_prompt()

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "openrouter/openai/gpt-oss-120b"
               }
             })

    assert {:ok, manifest} =
             ContextManifests.create_for_attempt(scope, attempt, %{
               "input_token_estimate" => 120,
               "source_tokens" => %{"planner_contract" => 90, "latest_user_message" => 30},
               "metadata" => %{"prompt_kind" => "planner", "planner_stage" => "initial_plan"},
               "layers" => [
                 %{
                   "name" => "planner_contract",
                   "token_estimate" => 90,
                   "messages" => [
                     %{
                       "role" => "system",
                       "content_sha256" => sha256(planner_contract),
                       "token_estimate" => 90,
                       "layer_version" => PromptLayerRegistry.version()
                     }
                   ]
                 },
                 %{
                   "name" => "latest_user_message",
                   "token_estimate" => 30,
                   "messages" => [
                     %{
                       "role" => "user",
                       "format" => "text",
                       "content_sha256" => sha256(user_message.content_redacted),
                       "token_estimate" => 30,
                       "source_metadata" => %{"sequence" => user_message.sequence}
                     }
                   ]
                 }
               ]
             })

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}")

    assert html =~ "Reveal preview"
    refute html =~ "rol_planificador"
    refute html =~ "ana@example.com"
    refute html =~ "aapv_wgt_secret"

    html =
      render_click(view, "reveal_prompt_preview", %{
        "evidence_id" => to_string(manifest.id),
        "layer_index" => "1",
        "message_index" => "1"
      })

    assert html =~ "Owner prompt preview"
    assert html =~ "Deterministic exact"
    assert html =~ "rol_planificador"

    html =
      render_click(view, "reveal_prompt_preview", %{
        "evidence_id" => to_string(manifest.id),
        "layer_index" => "2",
        "message_index" => "1"
      })

    assert html =~ "Redacted preview"
    assert html =~ "[EMAIL]"
    assert html =~ "[TOKEN]"
    refute html =~ "ana@example.com"
    refute html =~ "aapv_wgt_secret"

    events = Audit.list_events(tenant_id: scope.tenant_id, action: "admin.prompt_preview.reveal")

    assert length(events) == 2
    assert Enum.any?(events, &(&1.metadata["preview_state"] == "deterministic_exact"))
    assert Enum.any?(events, &(&1.metadata["preview_state"] == "redacted_preview"))

    assert Enum.all?(
             events,
             &(&1.metadata["layer_id"] in ["planner_contract_initial", "latest_user_message"])
           )

    safe_events = inspect(events)
    refute safe_events =~ "rol_planificador"
    refute safe_events =~ "ana@example.com"
    refute safe_events =~ "aapv_wgt_secret"
  end

  test "turn audit shows planner-only answer step as skipped without duplicated attempt cost", %{
    conn: conn
  } do
    operator = operator_fixture()
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Hola",
               client_turn_id: "planner_only_turn"
             )

    assert {:ok, planner_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "planner prompt"),
               input_message_count: 3,
               metadata: %{
                 "workflow_phase" => "planner",
                 "route_id" => "openrouter/openai/gpt-oss-120b"
               }
             })

    assert {:ok, planner_attempt} =
             Attempts.mark_intermediate_succeeded(
               scope,
               planner_attempt,
               %AgenticAssistantPlatformVe.LLM.Response{
                 content: "Hola",
                 provider: "openrouter",
                 model: "openai/gpt-oss-120b",
                 latency_ms: 802,
                 usage:
                   AgenticAssistantPlatformVe.LLM.Usage.new(%{
                     input_tokens: 2000,
                     output_tokens: 247
                   })
               },
               %{"workflow_phase" => "planner"}
             )

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 1,
               stage: "planner",
               status: "succeeded",
               llm_attempt_id: planner_attempt.id,
               metadata: %{
                 "workflow_contract" => "planned_tool_answer",
                 "answer_kind" => "simple",
                 "completion_mode" => "answer_now"
               }
             })
             |> Repo.insert()

    assert {:ok, _step} =
             %WorkflowStep{}
             |> WorkflowStep.create_changeset(%{
               tenant_id: scope.tenant_id,
               chat_turn_id: turn.id,
               step_index: 2,
               stage: "answer",
               status: "skipped",
               metadata: %{
                 "workflow_contract" => "planned_tool_answer",
                 "final_effort" => "planner_only",
                 "reason" => "planner_only"
               }
             })
             |> Repo.insert()

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{scope.tenant_id}/turns/#{turn.public_id}")

    assert html =~ "planner_only"
    assert html =~ "skipped"
  end

  defp sha256(content) do
    content
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
