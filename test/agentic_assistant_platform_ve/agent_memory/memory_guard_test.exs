defmodule AgenticAssistantPlatformVe.AgentMemory.MemoryGuardTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.MemoryGuard
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Error

  test "blocks planner-only plumbing follow-up drift into school supplies" do
    %{scope: scope, session: session, latest_message: latest_message} = plumbing_follow_up()

    assert {:error, %Error{type: :invalid_response} = error} =
             MemoryGuard.validate_planner_answer(%{
               scope: scope,
               session: session,
               user_message: latest_message,
               answer_text: "Para recomendar utiles escolares, dime el grado del estudiante.",
               answer_source: "planner_clarification",
               planner_state: %{
                 decision: %{
                   completion_mode: "needs_clarification",
                   follow_up_reference: "esas opciones de plomeria"
                 }
               }
             })

    assert error.metadata["contract_failure"] == "planner_memory_guard_topic_drift"
    assert error.metadata["failure_category"] == "planner_memory_guard"
    refute inspect(error.metadata) =~ "grado del estudiante"
  end

  test "allows domain-consistent clarification for ambiguous follow-up" do
    %{scope: scope, session: session, latest_message: latest_message} = plumbing_follow_up()

    assert :ok =
             MemoryGuard.validate_planner_answer(%{
               scope: scope,
               session: session,
               user_message: latest_message,
               answer_text: "Te refieres al silicon sanitario o a la llave de paso para la fuga?",
               answer_source: "planner_clarification",
               planner_state: %{
                 decision: %{
                   completion_mode: "needs_clarification",
                   follow_up_reference: "esas opciones de plomeria"
                 }
               }
             })
  end

  test "fails closed with retryable safe error when validation cannot run" do
    %{scope: scope, session: session, latest_message: latest_message} = plumbing_follow_up()

    assert {:error, %Error{type: :temporary_unavailable, retryable: true} = error} =
             MemoryGuard.validate_planner_answer(%{
               scope: %{scope | tenant_id: nil},
               session: session,
               user_message: latest_message,
               answer_text: "Te refieres al silicon sanitario?",
               answer_source: "planner_clarification",
               planner_state: %{decision: %{follow_up_reference: "esas opciones"}}
             })

    assert error.metadata["failure_category"] == "planner_memory_guard_unavailable"
    refute inspect(error.metadata) =~ "Te refieres"
  end

  defp plumbing_follow_up do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: first_message}} =
             Chat.append_user_message(scope, session, "Necesito reparar una fuga en la poceta")

    assert {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    {:ok, _summary} =
      AgentMemory.create_session_summary(scope, memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted:
          "El cliente sigue comparando opciones de plomeria para una fuga de poceta.",
        summary_token_estimate: 20,
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    {:ok, _observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        level: "commitment",
        status: "accepted",
        content:
          "Assistant committed to compare plumbing repair options: silicon sanitario and llave de paso.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d",
        expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
      })

    assert {:ok, _assistant_message} =
             Chat.append_assistant_message(
               scope,
               session,
               "Lista anterior: silicon sanitario para poceta y llave de paso para la fuga."
             )

    assert {:ok, %{message: latest_message}} =
             Chat.append_user_message(scope, session, "Cual de esas conviene mas?")

    %{scope: scope, session: session, latest_message: latest_message}
  end
end
