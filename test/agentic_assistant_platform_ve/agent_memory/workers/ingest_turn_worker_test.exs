defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error, as: LLMError

  describe "perform/1" do
    test "persists completed turn events idempotently from stored redacted messages" do
      %{scope: scope, session: session, turn: turn} = completed_turn_fixture()
      Repo.delete_all(Oban.Job)

      args = %{"tenant_id" => scope.tenant_id, "chat_turn_id" => turn.id}

      assert :ok = IngestTurnWorker.perform(%Oban.Job{args: args})
      assert :ok = IngestTurnWorker.perform(%Oban.Job{args: args})

      memory_session = AgentMemory.get_session_by_chat_session(scope, session)
      assert memory_session.session_key == session.public_id

      assert [%Event{} = user_event, %Event{} = assistant_event] =
               AgentMemory.list_events(scope, memory_session)

      assert user_event.event_type == "user_message"
      assert user_event.content_redacted =~ "[EMAIL]"
      assert user_event.source_message_ids == [turn.user_message.id]

      assert assistant_event.event_type == "assistant_message"
      assert assistant_event.content_redacted == turn.assistant_message.content_redacted

      assert assistant_event.payload["assistant"]["grounding"]["citations"] == [
               %{
                 "citation_key" => "P1",
                 "external_id" => "pump_1",
                 "sku" => "PUMP-1",
                 "title" => "Bomba sumergible"
               }
             ]

      assert length(AgentMemory.list_events(scope, memory_session)) == 2
      refute inspect(AgentMemory.list_events(scope, memory_session)) =~ "ana@example.com"
    end

    test "skips failed turns without creating normal memory events" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "Hola",
                 client_turn_id: "agent_memory_failed_turn_123",
                 enqueue?: false
               )

      assert {:ok, running_turn} = TurnLifecycle.mark_running(scope, turn)

      assert {:ok, failed_turn} =
               TurnLifecycle.fail(scope, running_turn, LLMError.timeout("boom"))

      assert :ok =
               IngestTurnWorker.perform(%Oban.Job{
                 args: %{"tenant_id" => scope.tenant_id, "chat_turn_id" => failed_turn.id}
               })

      assert AgentMemory.get_session_by_chat_session(scope, session) == nil
    end

    test "enqueues jobs with only safe identifiers" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, %{turn: turn}} =
               Chat.start_widget_turn(scope, session.public_id, "private customer text",
                 client_turn_id: "agent_memory_enqueue_safe_123",
                 enqueue?: false
               )

      assert {:ok, job} = IngestTurnWorker.enqueue(scope.tenant_id, turn.id)

      assert job.worker == inspect(IngestTurnWorker)

      assert job.args == %{
               "tenant_id" => scope.tenant_id,
               "memory_chat_turn_id" => turn.id,
               "job_kind" => "agent_memory_ingest_turn"
             }

      refute inspect(job.args) =~ "private customer text"
      refute inspect(job.args) =~ session.public_id
    end
  end

  defp completed_turn_fixture do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com busca bombas para pozo",
               client_turn_id: "agent_memory_worker_turn_123",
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
                   "presentation" => %{"mode" => "cards"},
                   "citations" => [
                     %{
                       "citation_key" => "P1",
                       "external_id" => "pump_1",
                       "sku" => "PUMP-1",
                       "title" => "Bomba sumergible"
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
