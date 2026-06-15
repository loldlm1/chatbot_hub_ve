defmodule AgenticAssistantPlatformVe.Chat.Runtime.WorkflowStateTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState
  alias AgenticAssistantPlatformVe.LLM.Response

  test "records planner, tool, and final answer transitions with server-owned counters" do
    state =
      [workflow_contract: "planned_tool_answer", max_native_tool_rounds: 2]
      |> WorkflowState.new()
      |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{attempt_id: 10})

    assert state.phase_index == 1
    assert state.planner_stage == "initial_plan"
    assert state.next_planner_stage == "evidence_review"
    assert state.planner_attempts_used == 1
    assert state.max_planner_attempts == 3
    assert state.tool_rounds_used == 0
    assert state.last_planner_decision["turn_action"] == "tool_assessment"
    assert state.last_planner_decision["normalized_query"] == "taladro compacto"
    assert state.last_planner_decision["tool_objective"] == "buscar taladro compacto"
    assert state.last_planner_decision["evidence_gap"] == "catalog_needed"

    assert state.allowed_next_actions == [
             "final_answer",
             "needs_clarification",
             "tool_assessment",
             "capability_gap"
           ]

    assert WorkflowState.metadata(state)["planner_stage"] == "initial_plan"
    assert WorkflowState.metadata(state)["next_planner_stage"] == "evidence_review"
    assert WorkflowState.metadata(state)["planner_attempts_remaining"] == 2

    state =
      WorkflowState.record_tool_round(state, tool_state(round: 1), %{
        attempt_id: 11,
        native_tool_round: 1
      })

    assert state.phase_index == 2
    assert state.tool_rounds_used == 1
    assert state.next_planner_stage == "evidence_review"
    assert WorkflowState.metadata(state)["tool_rounds_remaining"] == 1
    assert WorkflowState.metadata(state)["tool_round_limit_reached"] == false
    assert [%{"round_index" => 1, "tools_called" => ["search_catalog"]}] = state.tool_progress
    assert state.evidence_status == "sufficient"
    assert hd(state.tool_progress)["server_retrieval_status"] == "candidates_found"

    assert hd(state.tool_progress)["query_history"] == [
             %{
               "query" => "taladro compacto",
               "normalized_query" => "taladro compacto"
             }
           ]

    state =
      state
      |> WorkflowState.record_planner(validated_decision("final_answer"), %{
        attempt_id: 12,
        planner_stage: "evidence_review"
      })
      |> WorkflowState.record_final_answer(
        %{
          "card_mode" => "recommended",
          "selected_products" => [%{"external_id" => "prod_drill"}]
        },
        %{attempt_id: 13, answer_source: "final_provider"}
      )

    assert state.phase_index == 4
    assert state.allowed_next_actions == []
    assert state.planner_attempts_used == 2
    assert state.terminal_state == "completed"
    assert state.terminal["terminal_reason"] == "answered_with_products"
    assert state.terminal["selected_product_count"] == 1
    assert state.terminal["final_attempt_id"] == 13

    assert Enum.map(state.compact_chain, & &1["phase"]) == [
             "planner",
             "tool_orchestrator",
             "planner",
             "final_answer"
           ]

    assert Enum.map(state.compact_chain, & &1["planner_stage"]) == [
             "initial_plan",
             nil,
             "evidence_review",
             nil
           ]
  end

  test "declares current workflow authority over compacted memory" do
    assert WorkflowState.authority_policy() == %{
             "latest_user_message" => "authoritative_current_turn",
             "runtime_capabilities" => "authoritative_current_runtime",
             "workflow_state" => "authoritative_current_workflow",
             "agent_memory" => "reference_only_background"
           }
  end

  test "removes tool assessment from allowed next actions when round limit is reached" do
    state =
      [max_native_tool_rounds: 1]
      |> WorkflowState.new()
      |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{})
      |> WorkflowState.record_tool_round(tool_state(round: 1), %{native_tool_round: 1})

    refute "tool_assessment" in state.allowed_next_actions

    assert state.allowed_next_actions == [
             "final_answer",
             "needs_clarification",
             "answer_now",
             "capability_gap"
           ]

    assert state.next_planner_stage == "terminal_decision"
    assert WorkflowState.metadata(state)["tool_round_limit_reached"] == true
    assert WorkflowState.metadata(state)["tool_rounds_remaining"] == 0
  end

  test "records capability gap decisions with safe metadata and bounded renderings" do
    state =
      [workflow_contract: "planned_tool_answer", max_native_tool_rounds: 2]
      |> WorkflowState.new()
      |> WorkflowState.record_planner(validated_decision("capability_gap"), %{attempt_id: 14})

    assert state.phase_index == 1
    assert state.planner_stage == "initial_plan"
    assert state.next_planner_stage == nil

    assert state.allowed_next_actions == [
             "answer_now",
             "needs_clarification",
             "tool_assessment",
             "capability_gap"
           ]

    assert state.last_planner_decision["turn_action"] == "capability_gap"
    assert state.last_planner_decision["capability_gap_category"] == "mutable_commerce"
    assert hd(state.compact_chain)["capability_gap_category"] == "mutable_commerce"

    snapshot = WorkflowState.compact_snapshot(state)
    assert snapshot["last_planner_decision"]["capability_gap_category"] == "mutable_commerce"

    terminal_render = WorkflowState.render(:terminal_decision, state)

    assert terminal_render =~
             "<capability_gap_category>mutable_commerce</capability_gap_category>"

    assert String.length(terminal_render) <=
             WorkflowState.render_character_budget(:terminal_decision)
  end

  test "authorizes only material evidence-review tool retries with remaining budgets" do
    state =
      [max_native_tool_rounds: 2]
      |> WorkflowState.new()
      |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{})
      |> WorkflowState.record_tool_round(tool_state(round: 1), %{native_tool_round: 1})
      |> WorkflowState.record_planner(validated_decision("tool_assessment", "taladro compacto"),
        planner_stage: "evidence_review"
      )

    assert {:error, "revised_query_not_material"} =
             WorkflowState.authorize_evidence_review_tool_retry(
               state,
               validated_decision("tool_assessment", "taladro compacto")
             )

    assert {:ok, %{"query_change" => %{"status" => "material"}}} =
             WorkflowState.authorize_evidence_review_tool_retry(
               state,
               validated_decision("tool_assessment", "taladro percutor compacto concreto")
             )

    capped_state =
      WorkflowState.record_tool_round(state, tool_state(round: 2), %{native_tool_round: 2})

    assert {:error, "tool_round_limit_reached"} =
             WorkflowState.authorize_evidence_review_tool_retry(
               capped_state,
               validated_decision("tool_assessment", "taladro percutor compacto concreto")
             )
  end

  test "renders phase-specific XML-native context within budgets" do
    state =
      [max_native_tool_rounds: 1]
      |> WorkflowState.new()
      |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{})
      |> WorkflowState.record_tool_round(tool_state(round: 1), %{native_tool_round: 1})

    assert WorkflowState.render(:planner_initial, state) == ""

    tool_render = WorkflowState.render(:tool_orchestrator, state)
    assert tool_render =~ "<workflow_state>"
    assert tool_render =~ "<phase>tool_orchestrator</phase>"
    assert tool_render =~ "<planner_stage>initial_plan</planner_stage>"
    assert tool_render =~ "<planner_objective>"
    assert tool_render =~ "<tool_objective>buscar taladro compacto</tool_objective>"
    assert tool_render =~ "<prior_tool_progress>"
    refute tool_render =~ "```"
    assert String.length(tool_render) <= WorkflowState.render_character_budget(:tool_orchestrator)

    after_tools_render = WorkflowState.render(:planner_after_tools, state)
    assert after_tools_render =~ "<phase>planner_after_tools</phase>"
    assert after_tools_render =~ "<planner_stage>evidence_review</planner_stage>"
    assert after_tools_render =~ "<evidence_status>sufficient</evidence_status>"

    assert after_tools_render =~
             "<server_retrieval_status>candidates_found</server_retrieval_status>"

    assert after_tools_render =~ "<query_history>"
    assert after_tools_render =~ "<evidence_gap>catalog_needed</evidence_gap>"
    assert after_tools_render =~ "<tool_round_limit_reached>true</tool_round_limit_reached>"
    assert after_tools_render =~ "<action>final_answer</action>"
    assert after_tools_render =~ "<action>needs_clarification</action>"
    assert after_tools_render =~ "<action>capability_gap</action>"

    assert after_tools_render =~ "Catalogo sin politicas conectadas"
    refute after_tools_render =~ "```"

    terminal_render =
      state
      |> WorkflowState.require_terminal_decision("tool_round_limit_reached")
      |> then(&WorkflowState.render(:terminal_decision, &1))

    assert terminal_render =~ "<phase>terminal_decision</phase>"
    assert terminal_render =~ "<planner_stage>terminal_decision</planner_stage>"

    assert terminal_render =~
             "<terminal_decision_reason>tool_round_limit_reached</terminal_decision_reason>"

    assert terminal_render =~ "<action>final_answer</action>"
    assert terminal_render =~ "<action>needs_clarification</action>"
    assert terminal_render =~ "<action>answer_now</action>"
    assert terminal_render =~ "<action>capability_gap</action>"

    refute terminal_render =~ "```"

    assert String.length(terminal_render) <=
             WorkflowState.render_character_budget(:terminal_decision)

    state =
      state
      |> WorkflowState.record_planner(validated_decision("final_answer"), %{})
      |> WorkflowState.record_final_answer(
        %{"card_mode" => "none", "selected_products" => []},
        %{}
      )

    final_render = WorkflowState.render(:final_answer, state)
    assert final_render =~ "<phase>final_answer</phase>"
    assert final_render =~ "<terminal_decision>"
    assert final_render =~ "<tool_chain_summary>"
    assert final_render =~ "<terminal>"
    refute final_render =~ "<tool_objective>"
    refute final_render =~ "<evidence_gap>"
    refute final_render =~ "prior_tool_progress"
    refute final_render =~ "```"
    assert String.length(final_render) <= WorkflowState.render_character_budget(:final_answer)
  end

  test "serializes safe snapshots and deterministic hashes without raw payloads" do
    raw_tool_state =
      tool_state(round: 1)
      |> Map.put(:raw_tool_arguments, %{"query" => "taladro para ana@example.com"})
      |> Map.put(:raw_tool_results, [%{"content" => "raw result with aapv_wgt_secret"}])
      |> Map.put(:provider_response, %{"content" => "provider envelope"})

    state =
      WorkflowState.new(max_native_tool_rounds: 2)
      |> WorkflowState.record_planner(
        Map.merge(validated_decision("tool_assessment"), %{
          raw_prompt: "prompt with ana@example.com",
          hidden_reasoning: "private reasoning"
        }),
        %{attempt_id: 10}
      )
      |> WorkflowState.record_tool_round(raw_tool_state, %{attempt_id: 11})

    snapshot = WorkflowState.compact_snapshot(state)

    assert snapshot["state_version"] == "workflow_state_v1"
    assert snapshot["workflow_contract"] == "planned_tool_answer"
    assert snapshot["planner_stage"] == "initial_plan"
    assert snapshot["next_planner_stage"] == "evidence_review"
    assert snapshot["planner_attempts_used"] == 1
    assert snapshot["max_tool_rounds"] == 2
    assert snapshot["state_hash"] == WorkflowState.state_hash(state)
    assert byte_size(snapshot["state_hash"]) == 64

    refute inspect(snapshot) =~ "ana@example.com"
    refute inspect(snapshot) =~ "aapv_wgt_secret"
    refute inspect(snapshot) =~ "provider envelope"
    refute inspect(snapshot) =~ "private reasoning"
    refute inspect(snapshot) =~ "raw result"

    assert WorkflowState.state_hash(state) ==
             WorkflowState.state_hash(
               WorkflowState.new(max_native_tool_rounds: 2)
               |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{
                 attempt_id: 10
               })
               |> WorkflowState.record_tool_round(tool_state(round: 1), %{attempt_id: 11})
             )

    changed =
      WorkflowState.new(max_native_tool_rounds: 2)
      |> WorkflowState.record_planner(validated_decision("tool_assessment"), %{attempt_id: 10})
      |> WorkflowState.record_tool_round(tool_state(round: 1, candidate_count: 5), %{
        attempt_id: 11
      })

    refute WorkflowState.state_hash(state) == WorkflowState.state_hash(changed)
  end

  test "truncates excessive strings, lists, tool progress, and compact chain" do
    long_query = String.duplicate("taladro ", 80)

    decision =
      validated_decision("tool_assessment")
      |> Map.put(:normalized_query, long_query)

    state =
      WorkflowState.new(max_native_tool_rounds: 3)
      |> WorkflowState.record_planner(decision, %{})

    assert String.length(state.last_planner_decision["normalized_query"]) == 180

    state =
      Enum.reduce(1..8, state, fn round, acc ->
        WorkflowState.record_tool_round(
          acc,
          tool_state(
            round: round,
            limitations: Enum.map(1..12, &"Limitacion #{&1}"),
            tools_called: Enum.map(1..12, &"tool_#{&1}")
          ),
          %{native_tool_round: round}
        )
      end)

    assert length(state.tool_progress) == 4
    assert length(List.last(state.tool_progress)["limitations"]) == 6
    assert length(List.last(state.tool_progress)["tools_called"]) == 8
    assert state.tool_rounds_used == 3
    assert length(state.compact_chain) <= 12
  end

  defp validated_decision(turn_action, revised_query \\ nil) do
    answer_text =
      case turn_action do
        "answer_now" -> "Hola, puedo ayudarte."
        "needs_clarification" -> "Que uso le daras?"
        _other -> ""
      end

    {:ok, decision} =
      %Response{
        content:
          Jason.encode!(%{
            "turn_action" => turn_action,
            "catalog_intent" => "product_recommendation",
            "normalized_query" => "taladro compacto",
            "answer_text" => answer_text,
            "tool_objective" =>
              if(turn_action == "tool_assessment", do: "buscar taladro compacto", else: ""),
            "evidence_gap" =>
              if(turn_action == "tool_assessment", do: "catalog_needed", else: "none"),
            "capability_gap_category" =>
              if(turn_action == "capability_gap", do: "mutable_commerce", else: "none"),
            "query_revision" => %{
              "reason" =>
                if(is_binary(revised_query), do: "more_specific_user_intent", else: "none"),
              "revised_query" => revised_query || ""
            }
          }),
        provider: "mock",
        model: "fake:test"
      }
      |> PlannerDecision.from_response()

    decision
  end

  defp tool_state(opts) do
    round = Keyword.fetch!(opts, :round)
    candidate_count = Keyword.get(opts, :candidate_count, 2)
    tools_called = Keyword.get(opts, :tools_called, ["search_catalog"])
    limitations = Keyword.get(opts, :limitations, ["Catalogo sin politicas conectadas."])

    %{
      tool_rounds: round,
      tool_round_limit_reached: false,
      candidate_count: candidate_count,
      tool_names: tools_called,
      tool_chain_summary: %{
        "rounds" => round,
        "tools_called" => tools_called,
        "queries" => ["taladro compacto"],
        "query_history" => [
          %{"query" => "taladro compacto", "normalized_query" => "taladro compacto"}
        ],
        "latest_query_change" => %{
          "status" => "material",
          "normalized_query" => "taladro compacto"
        },
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "candidate_count" => candidate_count,
        "matched_count" => 1,
        "filtered_count" => 0,
        "failed_tool_count" => 0,
        "limitations" => limitations
      },
      tools_evidence: %{
        "evidence_status" => "sufficient",
        "server_retrieval_status" => "candidates_found",
        "tool_names" => tools_called,
        "candidate_count" => candidate_count,
        "matched_count" => 1,
        "filtered_count" => 0,
        "failed_tool_count" => 0,
        "limitations" => limitations
      },
      tool_loop_conclusion: "Evidencia suficiente para responder."
    }
  end
end
