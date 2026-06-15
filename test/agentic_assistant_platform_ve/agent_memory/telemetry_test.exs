defmodule AgenticAssistantPlatformVe.AgentMemory.TelemetryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.Usage.Event, as: UsageEvent

  test "emits only allowlisted AgentMemory telemetry metadata" do
    event_name = [:agentic_assistant_platform_ve, :agent_memory, :ingest, :stop]
    handler_id = "agent-memory-telemetry-#{System.unique_integer([:positive])}"
    test_pid = self()

    :telemetry.attach(
      handler_id,
      event_name,
      fn event, measurements, metadata, _config ->
        send(test_pid, {:telemetry, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    MemoryTelemetry.execute(
      [:ingest, :stop],
      %{duration_ms: 12, event_count: 2, unsafe_measurement: "PRIVATE"},
      %{
        tenant_id: 10,
        chat_session_id: 20,
        agent_memory_session_id: 30,
        status: "succeeded",
        provider: "fake",
        model: "fake:test",
        input_tokens: 40,
        output_tokens: 5,
        event_count: 2,
        prompt: "PRIVATE_PROMPT",
        raw_message: "PRIVATE_MESSAGE",
        provider_payload: %{"body" => "PRIVATE_PROVIDER_BODY"},
        credential: "PRIVATE_CREDENTIAL",
        token: "PRIVATE_TOKEN"
      }
    )

    assert_receive {:telemetry, ^event_name, measurements, metadata}

    assert measurements == %{duration_ms: 12, event_count: 2}

    assert metadata.tenant_id == 10
    assert metadata.chat_session_id == 20
    assert metadata.agent_memory_session_id == 30
    assert metadata.provider == "fake"
    assert metadata.model == "fake:test"
    assert metadata.input_tokens == 40
    assert metadata.output_tokens == 5

    refute Map.has_key?(metadata, :prompt)
    refute Map.has_key?(metadata, :raw_message)
    refute Map.has_key?(metadata, :provider_payload)
    refute Map.has_key?(metadata, :credential)
    refute Map.has_key?(metadata, :token)

    safe_dump = inspect({measurements, metadata})
    refute safe_dump =~ "PRIVATE_PROMPT"
    refute safe_dump =~ "PRIVATE_MESSAGE"
    refute safe_dump =~ "PRIVATE_PROVIDER_BODY"
    refute safe_dump =~ "PRIVATE_CREDENTIAL"
    refute safe_dump =~ "PRIVATE_TOKEN"
  end

  test "records usage with safe aggregate metadata only" do
    scope = scope_fixture()

    assert {:ok, event} =
             MemoryTelemetry.record_usage(
               scope,
               [:validation],
               %{
                 tenant_id: scope.tenant_id,
                 chat_session_id: 100,
                 agent_memory_session_id: 200,
                 status: "succeeded",
                 provider: "fake",
                 model: "fake:test",
                 input_tokens: 30,
                 output_tokens: 7,
                 candidate_count: 4,
                 accepted_count: 2,
                 rejected_count: 2,
                 selected_message_count: 3,
                 prompt: "PRIVATE_PROMPT",
                 raw_message: "PRIVATE_MESSAGE",
                 token: "PRIVATE_TOKEN"
               },
               reference_id: 200,
               idempotency_key: "agent-memory-usage-test"
             )

    persisted = Repo.get!(UsageEvent, event.id)

    assert persisted.tenant_id == scope.tenant_id
    assert persisted.event_type == "agent_memory.validation"
    assert persisted.source == "agent_memory"
    assert persisted.status == "succeeded"
    assert persisted.reference_type == "agent_memory_session"
    assert persisted.reference_id == 200
    assert persisted.provider == "fake"
    assert persisted.model == "fake:test"
    assert persisted.input_tokens == 30
    assert persisted.output_tokens == 7

    assert persisted.metadata["candidate_count"] == 4
    assert persisted.metadata["accepted_count"] == 2
    assert persisted.metadata["rejected_count"] == 2

    refute Map.has_key?(persisted.metadata, "chat_session_id")
    refute Map.has_key?(persisted.metadata, "agent_memory_session_id")
    refute Map.has_key?(persisted.metadata, "selected_message_count")
    refute Map.has_key?(persisted.metadata, "input_tokens")
    refute Map.has_key?(persisted.metadata, "prompt")
    refute Map.has_key?(persisted.metadata, "raw_message")
    refute Map.has_key?(persisted.metadata, "token")

    safe_dump = inspect(persisted)
    refute safe_dump =~ "PRIVATE_PROMPT"
    refute safe_dump =~ "PRIVATE_MESSAGE"
    refute safe_dump =~ "PRIVATE_TOKEN"
  end
end
