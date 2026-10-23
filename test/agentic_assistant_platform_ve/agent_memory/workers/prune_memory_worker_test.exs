defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Peer
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker
  alias AgenticAssistantPlatformVe.Usage.Event, as: UsageEvent

  test "prunes expired memory records for the target tenant only and preserves active memory" do
    now = DateTime.utc_now(:second)
    context = memory_context_fixture("PRIVATE_FUTURE_MEMORY")
    other_context = memory_context_fixture("PRIVATE_OTHER_TENANT_MEMORY")

    {:ok, _expired_event} =
      AgentMemory.append_event(
        context.scope,
        context.memory_session,
        context |> event_attrs("expired") |> Map.put(:expires_at, past(now))
      )

    {:ok, future_event} =
      AgentMemory.append_event(
        context.scope,
        context.memory_session,
        context |> event_attrs("future") |> Map.put(:expires_at, future(now))
      )

    {:ok, expired_attempt} =
      AgentMemory.create_reasoning_attempt(
        context.scope,
        context.memory_session,
        reasoning_attempt_attrs(context, "expired", past(now))
      )

    {:ok, future_attempt} =
      AgentMemory.create_reasoning_attempt(
        context.scope,
        context.memory_session,
        reasoning_attempt_attrs(context, "future", future(now))
      )

    {:ok, _expired_manifest} =
      AgentMemory.create_context_manifest(context.scope, context.memory_session, %{
        reasoning_attempt_id: expired_attempt.id,
        manifest_type: "planner",
        context_hash: hash("expired-context"),
        input_token_estimate: 12,
        layers: [%{"name" => "summary", "token_estimate" => 12}],
        source_token_counts: %{"summary" => 12},
        omissions: %{},
        privacy_class: "derived",
        retention_policy: "audit_30d",
        expires_at: past(now)
      })

    {:ok, durable_observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        level: "explicit",
        status: "accepted",
        content: "Durable accepted memory should survive pruning.",
        confidence: "high",
        source_start_sequence: context.message.sequence,
        source_end_sequence: context.message.sequence,
        source_message_ids: [context.message.id],
        source_event_ids: [future_event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, other_expired_event} =
      AgentMemory.append_event(
        other_context.scope,
        other_context.memory_session,
        other_context |> event_attrs("expired-other") |> Map.put(:expires_at, past(now))
      )

    event_name = [:agentic_assistant_platform_ve, :agent_memory, :prune, :stop]
    handler_id = "agent-memory-prune-#{System.unique_integer([:positive])}"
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

    assert :ok =
             PruneMemoryWorker.perform(%Oban.Job{
               id: 987,
               args: %{
                 "tenant_id" => context.scope.tenant_id,
                 "now" => DateTime.to_iso8601(now)
               }
             })

    assert_receive {:telemetry, ^event_name, measurements, metadata}

    assert measurements.pruned_count == 3
    assert metadata.tenant_id == context.scope.tenant_id
    assert metadata.status == "succeeded"
    assert metadata.event_count == 1
    assert metadata.context_manifest_count == 1
    assert metadata.reasoning_attempt_count == 1

    assert [^future_event] = AgentMemory.list_events(context.scope, context.memory_session)

    assert [^future_attempt] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session)

    assert [^durable_observation] =
             AgentMemory.list_observations(context.scope, context.memory_session)

    assert Repo.get!(AgenticAssistantPlatformVe.AgentMemory.Event, other_expired_event.id) ==
             other_expired_event

    assert [] = AgentMemory.list_events(other_context.scope, other_context.memory_session)

    assert :ok =
             PruneMemoryWorker.perform(%Oban.Job{
               id: 987,
               args: %{
                 "tenant_id" => context.scope.tenant_id,
                 "now" => DateTime.to_iso8601(now)
               }
             })

    assert [^future_event] = AgentMemory.list_events(context.scope, context.memory_session)

    usage_event =
      Repo.get_by!(UsageEvent,
        tenant_id: context.scope.tenant_id,
        event_type: "agent_memory.prune",
        reference_type: "tenant",
        reference_id: context.scope.tenant_id
      )

    assert usage_event.metadata["event_count"] == 1
    assert usage_event.metadata["context_manifest_count"] == 1
    assert usage_event.metadata["reasoning_attempt_count"] == 1
    refute Map.has_key?(usage_event.metadata, "chat_session_id")
    refute Map.has_key?(usage_event.metadata, "agent_memory_session_id")

    safe_dump = inspect({measurements, metadata, usage_event})
    refute safe_dump =~ "PRIVATE_FUTURE_MEMORY"
    refute safe_dump =~ "PRIVATE_OTHER_TENANT_MEMORY"
  end

  test "enqueues with only safe pruning identifiers" do
    scope = scope_fixture()

    assert {:ok, job} = PruneMemoryWorker.enqueue(%{"tenant_id" => scope.tenant_id})

    assert job.worker == inspect(PruneMemoryWorker)

    assert job.args == %{
             "tenant_id" => scope.tenant_id,
             "job_kind" => "agent_memory_prune"
           }
  end

  defp memory_context_fixture(content) do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, content)

    {:ok, shopper} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: Peer.shopper_key(chat_session.public_id),
        peer_type: "shopper",
        display_label: "Shopper"
      })

    {:ok, assistant} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: Peer.assistant_key(),
        peer_type: "assistant",
        display_label: "Assistant"
      })

    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    %{
      scope: scope,
      chat_session: chat_session,
      message: message,
      shopper: shopper,
      assistant: assistant,
      memory_session: memory_session
    }
  end

  defp event_attrs(context, key) do
    %{
      agent_memory_peer_id: context.shopper.id,
      source_message_id: context.message.id,
      event_key: "#{key}:#{context.message.id}",
      event_type: "user_message",
      role: "user",
      content_redacted: context.message.content_redacted,
      source_start_sequence: context.message.sequence,
      source_end_sequence: context.message.sequence,
      source_message_ids: [context.message.id],
      privacy_class: "redacted_message",
      retention_policy: "recent_7d",
      metadata: %{"source" => "test"}
    }
  end

  defp reasoning_attempt_attrs(context, key, expires_at) do
    %{
      attempt_type: "memory_derivation",
      status: "succeeded",
      provider: "fake",
      model: "fake:test",
      schema_name: "agent_memory.test",
      schema_version: 1,
      schema_hash: hash("schema"),
      input_hash: hash("input-#{key}"),
      output_hash: hash("output-#{key}"),
      sanitized_output: %{"candidate_count" => 1},
      source_start_sequence: context.message.sequence,
      source_end_sequence: context.message.sequence,
      source_message_ids: [context.message.id],
      source_event_ids: [],
      input_tokens: 10,
      output_tokens: 3,
      latency_ms: 1,
      retention_policy: "audit_30d",
      expires_at: expires_at
    }
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
  defp future(now), do: DateTime.add(now, 7, :day)
  defp past(now), do: DateTime.add(now, -1, :day)
end
