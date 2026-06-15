defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.DeriveMemoryWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.DeriveMemoryWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle

  setup do
    original_config = Application.get_env(:agentic_assistant_platform_ve, :agent_memory, [])

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_memory, original_config)
    end)
  end

  test "derives candidate memory into a separate audited reasoning attempt" do
    %{scope: scope, session: session, turn: turn} = completed_turn_fixture()
    Repo.delete_all(Oban.Job)

    assert :ok =
             IngestTurnWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "chat_turn_id" => turn.id}
             })

    memory_session = AgentMemory.get_session_by_chat_session(scope, session)

    assert :ok =
             DeriveMemoryWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => scope.tenant_id,
                 "agent_memory_session_id" => memory_session.id
               }
             })

    assert [%ReasoningAttempt{} = attempt] =
             AgentMemory.list_reasoning_attempts(scope, memory_session,
               attempt_type: "memory_derivation"
             )

    assert attempt.status == "succeeded"
    assert attempt.provider == "fake"
    assert attempt.model == "fake:test"
    assert attempt.schema_name == "agent_memory.memory_derivation"
    assert is_binary(attempt.schema_hash)
    assert is_binary(attempt.input_hash)
    assert is_binary(attempt.output_hash)
    assert attempt.source_event_ids != []
    assert attempt.source_message_ids != []
    assert is_integer(attempt.metadata["input_token_estimate"])

    assert [%{"observation_type" => "user_stated"} = observation] =
             attempt.sanitized_output["observations"]

    assert [%{"content" => commitment_content}] =
             attempt.sanitized_output["assistant_commitments"]

    assert observation["source_event_ids"] != []
    assert observation["source_message_ids"] != []
    assert commitment_content =~ "Assistant committed"

    assert [%ReasoningAttempt{} = validation_attempt] =
             AgentMemory.list_reasoning_attempts(scope, memory_session,
               attempt_type: "memory_validation"
             )

    assert validation_attempt.status == "succeeded"
    assert validation_attempt.sanitized_output["accepted_count"] > 0

    assert observations = AgentMemory.list_observations(scope, memory_session, status: "accepted")
    assert Enum.any?(observations, &(&1.level == "explicit"))

    refute inspect(attempt) =~ "ana@example.com"
    refute inspect(attempt.metadata) =~ "provider_response"
    assert inspect(attempt.sanitized_output) =~ "[EMAIL]"
  end

  test "can be disabled by config without creating attempts" do
    %{scope: scope, session: session, turn: turn} = completed_turn_fixture()

    assert :ok =
             IngestTurnWorker.perform(%Oban.Job{
               args: %{"tenant_id" => scope.tenant_id, "chat_turn_id" => turn.id}
             })

    memory_session = AgentMemory.get_session_by_chat_session(scope, session)
    put_derivation_enabled(false)

    assert :ok =
             DeriveMemoryWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => scope.tenant_id,
                 "agent_memory_session_id" => memory_session.id
               }
             })

    assert [] =
             AgentMemory.list_reasoning_attempts(scope, memory_session,
               attempt_type: "memory_derivation"
             )
  end

  test "enqueues jobs with only safe identifiers" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    assert {:ok, job} = DeriveMemoryWorker.enqueue(scope.tenant_id, memory_session.id)

    assert job.worker == inspect(DeriveMemoryWorker)

    assert job.args == %{
             "tenant_id" => scope.tenant_id,
             "agent_memory_session_id" => memory_session.id,
             "job_kind" => "agent_memory_derive_memory"
           }

    refute inspect(job.args) =~ session.public_id
  end

  defp completed_turn_fixture do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    unique_id = System.unique_integer([:positive])

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com busca bombas para pozo",
               client_turn_id: "agent_memory_deriver_turn_#{unique_id}",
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
                 output_tokens: 8
               }
             )

    assert {:ok, completed_turn} =
             TurnLifecycle.mark_completed(scope, running_turn, assistant_message,
               runtime_warnings: []
             )

    %{scope: scope, session: session, turn: completed_turn}
  end

  defp put_derivation_enabled(enabled?) do
    config = Application.get_env(:agentic_assistant_platform_ve, :agent_memory, [])
    derivation = config |> Keyword.get(:derivation, []) |> Keyword.put(:enabled, enabled?)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :agent_memory,
      Keyword.put(config, :derivation, derivation)
    )
  end
end
