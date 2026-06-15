defmodule AgenticAssistantPlatformVe.AdminOperations.SessionWorkspaceTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.SessionWorkspace

  test "projects a bounded redacted session workspace without raw transcript data" do
    now = ~U[2026-06-07 12:00:00Z]

    transcript =
      for sequence <- 1..12 do
        %{
          id: sequence,
          role: if(rem(sequence, 2) == 0, do: "assistant", else: "user"),
          sequence: sequence,
          content_redacted: "redacted message #{sequence}",
          inserted_at: DateTime.add(now, sequence, :second),
          metadata: %{}
        }
      end

    audit = %{
      session: %{
        id: "aapv_session_test",
        status: "active",
        origin: "https://store.example.test",
        inserted_at: now,
        last_seen_at: now,
        metadata: %{"prompt_budget_mode" => "8k"}
      },
      transcript: transcript,
      raw_transcript: "PRIVATE_FULL_TRANSCRIPT_SHOULD_NOT_RENDER",
      analytics: %{
        total_turns: 1,
        provider_requests: 2,
        input_tokens: 30,
        output_tokens: 11,
        estimated_cost_micros: 1234
      },
      turns: [
        %{
          id: "aapv_turn_test",
          status: "completed",
          public_status: "answered",
          retry_count: 0,
          error_type: nil,
          user_preview: "redacted user preview",
          assistant_preview: "redacted assistant preview",
          started_at: now,
          completed_at: now,
          inserted_at: now
        }
      ],
      memory: %{counts: %{summaries: 1, peer_cards: 2, observations: 3, conclusions: 4}},
      context_budget: %{
        budget_mode: "8k",
        total_input_tokens_estimate: 6_200,
        session_compaction_min_tokens: 8_192,
        session_compaction_max_tokens: 10_240,
        hard_input_cap_tokens: 10_240
      },
      context_audit: %{retained_message_count: 12, retained_transcript_tokens: 120},
      current_summary: %{content_redacted: "current [EMAIL] summary"},
      summaries: [],
      attempts: [],
      runtime_diagnostics: []
    }

    workspace = SessionWorkspace.from_audit(audit)

    assert Enum.map(workspace.redacted_context.messages, & &1.sequence) == Enum.to_list(3..12)
    assert workspace.redacted_context.rendered_count == 10
    assert workspace.redacted_context.rendered_limit == 10
    assert workspace.redacted_context.read_window_limit == 80
    refute workspace.redacted_context.full_transcript_exported?

    assert workspace.retention.transcript_retention_policy == "bounded_recent_messages"
    assert workspace.retention.raw_prompts_available? == false
    assert workspace.retention.raw_provider_payloads_available? == false
    assert workspace.safe_metadata.evidence_levels.raw_safe_metadata == :raw_safe

    assert [turn] = workspace.turns
    assert turn.id == "aapv_turn_test"
    assert turn.evidence_level == :summary

    assert workspace.memory_runtime.memory_counts.summaries == 1
    assert workspace.memory_runtime.budget_mode == "8k"
    assert workspace.context_pressure.state == :healthy
    assert workspace.context_pressure.retained_context_tokens == 6_200
    assert workspace.context_pressure.compaction_threshold_tokens == 8_192
    assert workspace.context_pressure.pressure_percent == 76
    assert workspace.provider_spend.state == :empty
    assert workspace.overview.total_tokens == 41
    refute inspect(workspace) =~ "PRIVATE_FULL_TRANSCRIPT_SHOULD_NOT_RENDER"
  end

  test "uses safe defaults when memory and diagnostic evidence are absent" do
    workspace =
      SessionWorkspace.from_audit(%{
        session: %{id: "aapv_empty", status: "active", origin: nil, metadata: %{}},
        transcript: [],
        analytics: %{total_turns: 0},
        turns: []
      })

    assert workspace.overview.outcome == :empty
    assert workspace.turns == []
    assert workspace.redacted_context.messages == []
    assert workspace.memory_runtime.memory_available? == false

    assert workspace.memory_runtime.memory_counts == %{
             summaries: 0,
             peer_cards: 0,
             observations: 0,
             conclusions: 0
           }

    assert workspace.context_pressure.state == :unknown
    assert workspace.context_pressure.unavailable_reason =~ "No safe session context-budget"
  end

  test "splits provider, workflow, runtime, watchdog, and visible turn failures" do
    now = ~U[2026-06-07 12:00:00Z]

    workspace =
      SessionWorkspace.from_audit(%{
        session: %{id: "aapv_session_runtime", status: "active", origin: nil, metadata: %{}},
        transcript: [],
        analytics: %{
          total_turns: 1,
          provider_requests: 1,
          failed_attempts: 0,
          input_tokens: 10,
          output_tokens: 3
        },
        turns: [
          %{
            id: "aapv_turn_runtime",
            status: "failed",
            public_status: "failed",
            retry_count: 0,
            error_type: "timeout",
            user_preview: "redacted user",
            assistant_preview: nil,
            started_at: now,
            inserted_at: now,
            completed_at: now
          }
        ],
        attempts: [
          %{id: 1, status: "succeeded", input_tokens: 10, output_tokens: 3}
        ],
        workflow_steps: [
          %{
            turn_id: "aapv_turn_runtime",
            stage: "planner",
            status: "failed",
            metadata: %{"error_type" => "invalid_response"}
          }
        ],
        primary_diagnosis: %{category: "runtime_worker_crash"},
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

    assert workspace.overview.outcome == :needs_review
    assert workspace.overview.outcome_reason == "runtime_worker_crash"
    assert workspace.overview.provider_requests == 1
    assert workspace.overview.provider_attempt_failures == 0
    assert workspace.overview.failed_attempts == 0
    assert workspace.overview.workflow_step_failures == 1
    assert workspace.overview.runtime_worker_failures == 1
    assert workspace.overview.backend_watchdog_timeouts == 1
    assert workspace.overview.user_visible_turn_failures == 1
    assert workspace.overview.cancelled_turns == 0
  end
end
