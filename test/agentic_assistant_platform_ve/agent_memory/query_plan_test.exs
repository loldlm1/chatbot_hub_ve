defmodule AgenticAssistantPlatformVe.AgentMemory.QueryPlanTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.QueryPlan
  alias AgenticAssistantPlatformVe.Chat

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)

    %{scope: scope, chat_session: chat_session}
  end

  test "records safe classifications and hashes without raw latest-message content", context do
    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Cual de esas opciones economicas tiene stock para Maria?"
             )

    plan =
      QueryPlan.build(
        context.scope,
        context.chat_session,
        [latest_message],
        phase: :planner,
        latest_message: latest_message,
        planner_stage: "initial_plan",
        planner_annotations: %{catalog_intent: "product_recommendation"}
      )

    assert plan.intent == :product_search
    assert :esas in plan.follow_up_references
    assert plan.recency_window.policy == "recent_24_turns"
    assert :summary in plan.memory_product_types
    assert :peer_card in plan.memory_product_types
    assert plan.contradiction_preference == :include_for_follow_up
    assert is_binary(plan.query_hash)
    assert plan.query_token_hashes != []

    manifest = QueryPlan.manifest(plan)

    assert manifest["version"] == "agent_memory_query_plan_v1"
    assert manifest["intent"] == "product_search"
    assert manifest["query_token_hash_count"] == length(plan.query_token_hashes)
    assert get_in(manifest, ["planner_annotations", "planner_stage"]) == "initial_plan"

    safe_dump = inspect({plan, manifest})
    refute safe_dump =~ "Maria"
    refute safe_dump =~ "opciones economicas"
    refute safe_dump =~ latest_message.content_redacted
  end

  test "prefers the current turn when a follow-up also contains a stop or reversal signal",
       context do
    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Ya no quiero esas opciones, ahora necesito un martillo para madera"
             )

    plan =
      QueryPlan.build(context.scope, context.chat_session, [latest_message],
        phase: :planner,
        latest_message: latest_message
      )

    assert plan.intent == :topic_change
    assert :esas in plan.follow_up_references
    assert plan.contradiction_preference == :prefer_current_turn

    assert {:omit, "stale_current_turn_override"} =
             QueryPlan.selection_decision(
               plan,
               :current_state,
               "El cliente sigue comparando pocetas y silicon sanitario.",
               source_end_sequence: latest_message.sequence - 1
             )

    assert {:omit, "stale_current_turn_override"} =
             QueryPlan.selection_decision(
               plan,
               :commitments,
               "Assistant committed to compare the previously listed plumbing options.",
               source_end_sequence: latest_message.sequence - 1
             )
  end

  test "keeps tool-orchestrator context minimal and query relevant", context do
    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Necesito una bomba sumergible disponible"
             )

    plan =
      QueryPlan.build(context.scope, context.chat_session, [latest_message],
        phase: :tool_orchestrator,
        latest_message: latest_message
      )

    assert plan.intent == :price_or_availability

    assert plan.memory_product_types == [
             :current_state,
             :relevant_conclusions,
             :negative_findings
           ]

    assert :include =
             QueryPlan.selection_decision(
               plan,
               :current_state,
               "Current task is comparing bomba sumergible options.",
               source_end_sequence: latest_message.sequence
             )

    assert {:omit, "tool_minimal_context"} =
             QueryPlan.selection_decision(
               plan,
               :current_state,
               "Current task is repairing a bathroom leak.",
               source_end_sequence: latest_message.sequence
             )

    assert {:omit, "phase_excluded"} =
             QueryPlan.selection_decision(
               plan,
               :peer_card,
               "Prefers economical product comparisons.",
               source_end_sequence: latest_message.sequence
             )
  end

  test "recognizes returning-to-prior-context wording as a follow-up", context do
    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(
               context.scope,
               context.chat_session,
               "Volviendo a la poceta del bano, que habiamos descartado?"
             )

    plan =
      QueryPlan.build(context.scope, context.chat_session, [latest_message],
        phase: :final_answer,
        latest_message: latest_message
      )

    assert :volviendo in plan.follow_up_references
    assert :descartado in plan.follow_up_references
    assert plan.contradiction_preference == :include_for_follow_up

    assert :include =
             QueryPlan.selection_decision(
               plan,
               :current_state,
               "Resumen compatible del contexto antiguo de reparacion del hogar.",
               source_end_sequence: latest_message.sequence - 1
             )
  end
end
