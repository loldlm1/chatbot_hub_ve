defmodule ChatbotHubVe.AdminOperations.SessionWorkspaceTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.AdminOperations.SessionWorkspace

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
        id: "chv_session_test",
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
          id: "chv_turn_test",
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
      context_budget: %{budget_mode: "8k"},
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
    assert turn.id == "chv_turn_test"
    assert turn.evidence_level == :summary

    assert workspace.memory_runtime.memory_counts.summaries == 1
    assert workspace.memory_runtime.budget_mode == "8k"
    assert workspace.overview.total_tokens == 41
    refute inspect(workspace) =~ "PRIVATE_FULL_TRANSCRIPT_SHOULD_NOT_RENDER"
  end

  test "uses safe defaults when memory and diagnostic evidence are absent" do
    workspace =
      SessionWorkspace.from_audit(%{
        session: %{id: "chv_empty", status: "active", origin: nil, metadata: %{}},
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
  end
end
