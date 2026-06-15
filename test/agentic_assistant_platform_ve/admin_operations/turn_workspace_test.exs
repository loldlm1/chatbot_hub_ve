defmodule AgenticAssistantPlatformVe.AdminOperations.TurnWorkspaceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.TurnWorkspace

  test "normalizes workflow events deterministically and preserves distinct evidence modes" do
    now = ~U[2026-06-07 12:00:00Z]

    audit = %{
      turn: %{id: "aapv_turn_test", status: "completed", public_status: "answered"},
      session: %{id: "aapv_session_test", status: "active", origin: "https://store.example.test"},
      usage: %{input_tokens: 40, output_tokens: 9, estimated_cost_micros: 777},
      assistant_message: %{sequence: 2, role: "assistant", content_redacted: "safe answer"},
      context_messages: [
        %{sequence: 1, role: "user", content_redacted: "safe user message", inserted_at: now}
      ],
      private_prompt: "PRIVATE_PROMPT_SHOULD_NOT_RENDER",
      attempts: [
        attempt(30,
          attempt_number: 3,
          status: "failed",
          workflow_phase: "answer",
          failure_category: "retry_economics",
          failure_subcategory: "unsupported_current_capability",
          retry_economics: "failed_attempt_count_guard",
          response_retry_decision: "retry_next_route",
          ordered_route_exhausted: true,
          ordered_route_fallback_reason: "provider_timeout",
          terminal_failure_reason: "route_exhausted",
          route_candidate_role: "primary",
          route_candidate_index: "2",
          route_candidate_provider_strategy: "ordered",
          inserted_at: DateTime.add(now, 3, :second)
        ),
        attempt(20,
          attempt_number: 2,
          status: "succeeded",
          workflow_phase: "tool_orchestrator",
          tools_sent: true,
          wall_elapsed_ms: 900,
          provider_elapsed_ms: 650,
          latency_ms: 700,
          inserted_at: DateTime.add(now, 2, :second)
        ),
        attempt(10,
          attempt_number: 1,
          status: "failed",
          workflow_phase: "planner",
          structured_output_requested: true,
          structured_output_strict: true,
          structured_output_schema_name: "assistant_turn_plan",
          structured_output_schema_sha256: String.duplicate("a", 64),
          contract_failure: "invalid_json",
          response_format_sent: true,
          wall_elapsed_ms: 300,
          provider_elapsed_ms: 210,
          latency_ms: 250,
          inserted_at: DateTime.add(now, 1, :second)
        )
      ],
      workflow_steps: [
        %{
          step_index: 2,
          stage: "tool",
          status: "succeeded",
          attempt_id: 20,
          metadata: %{"workflow_contract" => "planned_tool_answer"},
          latency_ms: 701,
          inserted_at: DateTime.add(now, 2, :second)
        },
        %{
          step_index: 1,
          stage: "planner",
          status: "failed",
          attempt_id: 10,
          metadata: %{"workflow_contract" => "planned_tool_answer"},
          latency_ms: 251,
          inserted_at: DateTime.add(now, 1, :second)
        }
      ],
      tool_loop_audits: [%{llm_attempt_id: 20, status: "succeeded"}],
      structured_output_audits: [%{llm_attempt_id: 10, status: "failed"}],
      provider_path_events: [],
      runtime_diagnostics: [],
      context_manifests: [%{llm_attempt_id: 10, workflow_phase: "planner"}],
      workflow_state_snapshots: [%{phase: "planner", phase_index: 1}],
      retrieval_traces: [],
      rendered_grounding: %{},
      current_summary: %{content_redacted: "safe memory summary"}
    }

    workspace = TurnWorkspace.from_audit(audit)

    assert Enum.map(workspace.timeline, & &1.attempt_id) == [10, 20, 30]
    assert Enum.map(workspace.timeline, & &1.index) == [1, 2, 3]

    assert Enum.map(workspace.timeline, & &1.mode) == [
             :strict_schema,
             :tool_call,
             :retry_or_fallback
           ]

    [strict_event, tool_event, retry_event] = workspace.timeline
    assert strict_event.wall_elapsed_ms == 300
    assert strict_event.provider_elapsed_ms == 210
    assert strict_event.latency_ms == 251
    assert tool_event.wall_elapsed_ms == 900
    assert tool_event.provider_elapsed_ms == 650
    assert retry_event.detail =~ "route_exhausted"
    assert retry_event.failure_category == "retry_economics"
    assert retry_event.failure_subcategory == "unsupported_current_capability"
    assert retry_event.retry_economics == "failed_attempt_count_guard"
    assert retry_event.safe_evidence.failure_category == "retry_economics"

    assert workspace.summary.workflow_events == 3
    assert workspace.summary.strict_schema_events == 1
    assert workspace.summary.tool_call_events == 1
    assert workspace.summary.failed_attempts == 2

    assert [strict_schema] = workspace.diagnostics.strict_schema
    assert strict_schema.schema == "assistant_turn_plan@aaaaaaaaaaaa"
    assert strict_schema.strict == true
    assert strict_schema.contract_failure == "invalid_json"

    assert [fallback] = workspace.diagnostics.retry_fallback
    assert fallback.fallback_reason == "provider_timeout"
    assert fallback.terminal_reason == "route_exhausted"
    assert fallback.candidate == "primary/2/ordered"

    assert [prompt_evidence] = workspace.diagnostics.prompt_manifests
    assert prompt_evidence.evidence_contract == "prompt_evidence_v1"
    assert prompt_evidence.summary.budget_state == :unavailable
    assert prompt_evidence.raw_safe_metadata.raw_prompt_available? == false
    assert workspace.diagnostics.workflow_state_snapshots != []
    assert workspace.raw_safe_metadata.evidence_levels.raw_safe =~ "Sanitized JSON"
    refute inspect(workspace) =~ "PRIVATE_PROMPT_SHOULD_NOT_RENDER"
  end

  test "keeps sparse missing-step attempts visible without implying a final answer" do
    now = ~U[2026-06-07 12:00:00Z]

    workspace =
      TurnWorkspace.from_audit(%{
        turn: %{id: "aapv_turn_sparse", status: "failed", public_status: "failed"},
        session: %{id: "aapv_session_sparse", status: "active"},
        attempts: [
          attempt(1,
            status: "failed",
            workflow_phase: "answer",
            attempt_number: 1,
            response_retry_decision: "retry_same_route",
            inserted_at: now
          )
        ],
        workflow_steps: [],
        usage: %{},
        context_messages: [],
        runtime_diagnostics: []
      })

    assert [%{kind: :llm_attempt, mode: :retry_or_fallback, attempt_id: 1}] = workspace.timeline
    assert workspace.assistant_response == nil
    assert workspace.summary.outcome == :needs_review
    assert workspace.redacted_context.full_transcript_exported? == false
  end

  test "splits provider, workflow, runtime, watchdog, and visible turn failures" do
    now = ~U[2026-06-07 12:00:00Z]

    workspace =
      TurnWorkspace.from_audit(%{
        turn: %{id: "aapv_turn_runtime", status: "failed", public_status: "failed"},
        session: %{id: "aapv_session_runtime", status: "active"},
        primary_diagnosis: %{category: "runtime_worker_crash"},
        attempts: [
          attempt(1,
            status: "succeeded",
            workflow_phase: "planner",
            attempt_number: 1,
            inserted_at: now
          )
        ],
        workflow_steps: [
          %{
            step_index: 1,
            stage: "planner",
            status: "failed",
            attempt_id: 1,
            metadata: %{"error_type" => "invalid_response"},
            inserted_at: now
          }
        ],
        usage: %{provider_requests: 1, input_tokens: 10, output_tokens: 3},
        context_messages: [],
        runtime_diagnostics: [
          %{
            origin: "platform_runtime_job",
            state: "discarded",
            diagnosis: %{category: "runtime_worker_crash"}
          },
          %{
            origin: "platform_turn_lifecycle",
            state: "failed",
            failure_category: "backend_turn_deadline",
            timeout_layer: "backend_watchdog",
            diagnosis: %{category: "backend_watchdog_timeout"}
          }
        ]
      })

    assert workspace.summary.outcome == :needs_review
    assert workspace.summary.outcome_reason == "runtime_worker_crash"
    assert workspace.summary.provider_requests == 1
    assert workspace.summary.provider_attempt_failures == 0
    assert workspace.summary.failed_attempts == 0
    assert workspace.summary.workflow_step_failures == 1
    assert workspace.summary.runtime_worker_failures == 1
    assert workspace.summary.backend_watchdog_timeouts == 1
    assert workspace.summary.user_visible_turn_failures == 1
    assert workspace.summary.cancelled_turns == 0
  end

  test "projects safe context pressure and provider spend meters" do
    now = ~U[2026-06-07 12:00:00Z]

    workspace =
      TurnWorkspace.from_audit(%{
        turn: %{
          id: "aapv_turn_budget",
          status: "completed",
          public_status: "answered",
          metadata: %{"prompt_budget_mode" => "8k"}
        },
        session: %{id: "aapv_session_budget", status: "active", metadata: %{}},
        attempts: [
          attempt(1,
            status: "failed",
            workflow_phase: "planner",
            input_tokens: 80,
            output_tokens: 20,
            provider_usage_total_tokens: "100",
            estimated_cost_micros: 20,
            provider_actual_cost_micros: 15,
            inserted_at: now
          ),
          attempt(2,
            status: "succeeded",
            workflow_phase: "answer",
            input_tokens: 20,
            output_tokens: 5,
            estimated_cost_micros: 5,
            provider_actual_cost_micros: 3,
            inserted_at: DateTime.add(now, 1, :second)
          )
        ],
        workflow_steps: [],
        usage: %{},
        context_messages: [],
        runtime_diagnostics: [],
        context_manifests: [
          %{
            id: 1,
            llm_attempt_id: 1,
            workflow_phase: "planner",
            input_message_count: 8,
            input_token_estimate: 7_000,
            source_tokens: %{"planner_context" => 7_000},
            layers: [
              %{
                "name" => "planner_context",
                "token_estimate" => 7_000,
                "messages" => [
                  %{
                    "role" => "system",
                    "content_sha256" => String.duplicate("a", 64),
                    "token_estimate" => 7_000
                  }
                ]
              }
            ],
            metadata: %{
              "prompt_window" => %{
                "hard_input_cap_tokens" => 10_240,
                "input_token_estimate_after_window" => 7_000
              }
            },
            inserted_at: now
          }
        ]
      })

    assert workspace.context_pressure.state == :watch
    assert workspace.context_pressure.retained_context_tokens == 7_000
    assert workspace.context_pressure.compaction_threshold_tokens == 8_192
    assert workspace.context_pressure.hard_cap_tokens == 10_240
    assert workspace.context_pressure.pressure_percent == 85
    assert workspace.context_pressure.hard_cap_percent == 68

    assert workspace.provider_spend.attempt_count == 2
    assert workspace.provider_spend.failed_attempt_count == 1
    assert workspace.provider_spend.total_provider_tokens == 125
    assert workspace.provider_spend.failed_provider_tokens == 100
    assert workspace.provider_spend.failed_token_share_percent == 80
    assert workspace.provider_spend.provider_actual_cost_micros == 18
    assert workspace.provider_spend.most_expensive_turn.turn_id == "aapv_turn_budget"
  end

  test "keeps context pressure independent from high provider spend" do
    now = ~U[2026-06-07 12:00:00Z]

    workspace =
      TurnWorkspace.from_audit(%{
        turn: %{
          id: "aapv_turn_low_context_high_spend",
          status: "completed",
          public_status: "answered",
          metadata: %{"prompt_budget_mode" => "8k"}
        },
        session: %{id: "aapv_session_low_context_high_spend", status: "active", metadata: %{}},
        attempts: [
          attempt(1,
            status: "failed",
            workflow_phase: "planner",
            input_tokens: 4_000,
            output_tokens: 1_000,
            provider_usage_total_tokens: "5000",
            estimated_cost_micros: 200,
            provider_actual_cost_micros: 150,
            inserted_at: now
          ),
          attempt(2,
            status: "succeeded",
            workflow_phase: "final_answer",
            input_tokens: 3_000,
            output_tokens: 2_000,
            provider_usage_total_tokens: "5000",
            estimated_cost_micros: 180,
            provider_actual_cost_micros: 125,
            inserted_at: DateTime.add(now, 1, :second)
          )
        ],
        workflow_steps: [],
        usage: %{},
        context_messages: [],
        runtime_diagnostics: [],
        context_manifests: [
          %{
            id: 10,
            llm_attempt_id: 2,
            workflow_phase: "final_answer",
            input_message_count: 4,
            input_token_estimate: 900,
            source_tokens: %{"summary" => 240, "recent_transcript" => 660},
            layers: [
              %{"name" => "summary", "token_estimate" => 240, "messages" => []},
              %{"name" => "recent_transcript", "token_estimate" => 660, "messages" => []}
            ],
            metadata: %{
              "prompt_window" => %{
                "hard_input_cap_tokens" => 10_240,
                "input_token_estimate_after_window" => 900
              }
            },
            inserted_at: now
          }
        ]
      })

    assert workspace.context_pressure.state == :healthy
    assert workspace.context_pressure.retained_context_tokens == 900
    assert workspace.context_pressure.pressure_percent == 11
    assert workspace.provider_spend.total_provider_tokens == 10_000
    assert workspace.provider_spend.failed_provider_tokens == 5_000
    assert workspace.provider_spend.failed_token_share_percent == 50
    assert workspace.provider_spend.provider_actual_cost_micros == 275
  end

  defp attempt(id, attrs) do
    defaults = %{
      id: id,
      provider: "openrouter",
      model: "openai/test",
      workflow_phase: "answer",
      workflow_contract: nil,
      route_id: "openrouter/test",
      route_candidate_role: nil,
      route_candidate_index: nil,
      route_candidate_provider_strategy: nil,
      response_retry_decision: nil,
      ordered_route_exhausted: nil,
      ordered_route_fallback_reason: nil,
      terminal_failure_reason: nil,
      structured_output_requested: nil,
      structured_output_strict: nil,
      structured_output_schema_name: nil,
      structured_output_schema_sha256: nil,
      contract_failure: nil,
      failure_category: nil,
      failure_subcategory: nil,
      retry_economics: nil,
      same_route_retry: nil,
      route_fallback: nil,
      capability_gap_category: nil,
      error_type: nil,
      tools_sent: nil,
      status: "succeeded",
      attempt_number: id,
      input_tokens: 5,
      output_tokens: 2,
      provider_usage_total_tokens: nil,
      estimated_cost_micros: 10,
      provider_actual_cost_micros: 0,
      latency_ms: 50,
      inserted_at: ~U[2026-06-07 12:00:00Z]
    }

    Map.merge(defaults, Map.new(attrs))
  end
end
