defmodule AgenticAssistantPlatformVe.AgentMemory.EventBuilderTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.EventBuilder
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle

  describe "build_turn_events/2" do
    test "builds safe redacted user, assistant, and negative finding events" do
      %{scope: scope, turn: turn} = completed_turn_fixture()

      {:ok, shopper_peer} = AgentMemory.upsert_peer(scope, EventBuilder.shopper_peer_attrs(turn))

      {:ok, assistant_peer} =
        AgentMemory.upsert_peer(scope, EventBuilder.assistant_peer_attrs(turn))

      assert {:ok, events} =
               EventBuilder.build_turn_events(turn,
                 shopper_peer: shopper_peer,
                 assistant_peer: assistant_peer,
                 negative_findings: [
                   %{
                     "query" => "bombas para pozo sin resultados",
                     "reason" => "retrieval_zero_results",
                     "trace_public_id" => "rag_trace_public_123"
                   }
                 ]
               )

      assert Enum.map(events, & &1.event_type) == [
               "user_message",
               "assistant_message",
               "negative_finding"
             ]

      user_event = Enum.find(events, &(&1.event_type == "user_message"))
      assistant_event = Enum.find(events, &(&1.event_type == "assistant_message"))
      negative_event = Enum.find(events, &(&1.event_type == "negative_finding"))

      assert user_event.content_redacted =~ "[EMAIL]"
      assert user_event.source_start_sequence == turn.user_message.sequence
      assert user_event.source_end_sequence == turn.user_message.sequence
      assert user_event.source_message_ids == [turn.user_message.id]
      assert user_event.content_hash == turn.user_message.content_hash

      assert assistant_event.payload["assistant"]["provider"] == "fake"
      assert assistant_event.payload["assistant"]["model"] == "fake:test"

      assert assistant_event.payload["assistant"]["grounding"]["citations"] == [
               %{
                 "citation_key" => "P1",
                 "external_id" => "pump_1",
                 "sku" => "PUMP-1",
                 "title" => "Bomba sumergible"
               }
             ]

      assert negative_event.role == "assistant"
      assert negative_event.content_redacted =~ "retrieval_zero_results"

      assert negative_event.source_message_ids == [
               turn.user_message.id,
               turn.assistant_message.id
             ]

      serialized = inspect(events)
      refute serialized =~ "ana@example.com"
      refute serialized =~ "raw_response"
      refute serialized =~ "provider_request"
    end

    test "rejects unsafe metadata keys instead of silently copying them" do
      %{turn: turn} = completed_turn_fixture()
      unsafe_turn = %{turn | metadata: %{"raw_response" => "provider body"}}

      assert {:error, {:unsafe_metadata, "turn.metadata.raw_response"}} =
               EventBuilder.build_turn_events(unsafe_turn)
    end

    test "rejects non-completed turns" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Hola",
                 client_turn_id: "agent_memory_builder_queued_123",
                 enqueue?: false
               )

      assert {:error, :turn_not_completed} = EventBuilder.build_turn_events(turn)
    end
  end

  defp completed_turn_fixture do
    scope = scope_fixture()
    session = chat_session_fixture(scope, anonymous_ref: "visitor-builder-123")

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com busca bombas para pozo",
               client_turn_id: "agent_memory_builder_turn_123",
               enqueue?: false
             )

    assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(
               scope,
               session,
               "Puedo comparar las bombas disponibles.",
               metadata: %{
                 provider: "fake",
                 model: "fake:test",
                 input_tokens: 20,
                 output_tokens: 8,
                 grounding: %{
                   "retrieval_mode" => "lexical",
                   "live_facts_status" => "skipped",
                   "presentation" => %{"mode" => "cards"},
                   "citations" => [
                     %{
                       "citation_key" => "P1",
                       "external_id" => "pump_1",
                       "sku" => "PUMP-1",
                       "title" => "Bomba sumergible",
                       "unsafe_ignored" => "not copied"
                     }
                   ]
                 }
               }
             )

    assert {:ok, completed_turn} =
             TurnLifecycle.mark_completed(scope, running_turn, assistant_message,
               runtime_warnings: []
             )

    %{scope: scope, session: session, turn: completed_turn}
  end
end
