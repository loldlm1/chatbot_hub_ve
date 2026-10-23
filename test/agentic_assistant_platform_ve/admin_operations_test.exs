defmodule AgenticAssistantPlatformVe.AdminOperationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AdminOperations, AgentMemory, Catalog, RAG}
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker

  test "tenant summaries are scoped and do not return message content" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    setting = connection_setting_fixture(scope)
    other_setting = connection_setting_fixture(other_scope)

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Scoped Product"),
        enqueue_chunk_index?: false
      )

    {:ok, {:inserted, _other_product}} =
      Catalog.upsert_product(other_scope, other_setting, ecommerce_product(name: "Other Product"),
        enqueue_chunk_index?: false
      )

    assert {:ok, _result} = RAG.refresh_product_chunks(scope, product)

    assert {:ok, session} =
             AgenticAssistantPlatformVe.Chat.start_session(scope,
               origin: "https://store.example.com"
             )

    assert {:ok, _message} =
             AgenticAssistantPlatformVe.Chat.append_user_message(
               scope,
               session,
               "customer private text"
             )

    summary =
      AdminOperations.tenant_summary(
        AgenticAssistantPlatformVe.Tenants.get_tenant!(scope.tenant_id)
      )

    assert summary.catalog_products["active"] == 1
    assert summary.rag_chunks["ready"] >= 1
    assert summary.chat_activity.messages == 1
    refute inspect(summary) =~ "customer private text"
  end

  test "job summary does not expose job args" do
    scope = scope_fixture()

    setting =
      connection_setting_fixture(scope, settings: %{"runtime_env_var" => "MISSING_TEST_TOKEN"})

    assert {:ok, _job} = AdminOperations.enqueue_catalog_sync(scope, setting.id)

    assert [%{queue: "catalog", state: "available", count: 1}] = AdminOperations.job_counts()
    assert AdminOperations.recent_failed_jobs() == []
  end

  test "activity summary exposes AgentMemory status without memory payload content" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, session, "ana@example.com PRIVATE_ACTIVITY_MEMORY")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    {:ok, shopper} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: AgenticAssistantPlatformVe.AgentMemory.Peer.shopper_key(session.public_id),
        peer_type: "shopper",
        display_label: "Shopper"
      })

    {:ok, assistant} =
      AgentMemory.upsert_peer(scope, %{
        peer_key: AgenticAssistantPlatformVe.AgentMemory.Peer.assistant_key(),
        peer_type: "assistant",
        display_label: "Assistant"
      })

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        agent_memory_peer_id: shopper.id,
        source_message_id: message.id,
        event_key: "activity-memory-event:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: "PRIVATE_ACTIVITY_MEMORY [EMAIL]",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
      })

    assert {:ok, _conclusion} =
             AgentMemory.create_conclusion(scope, memory_session, %{
               observer_peer_id: assistant.id,
               observed_peer_id: shopper.id,
               conclusion_type: "current_state",
               status: "accepted",
               content: "PRIVATE_AGENT_MEMORY_CONCLUSION",
               confidence: "high",
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               source_observation_ids: [],
               privacy_class: "derived",
               retention_policy: "durable_memory"
             })

    assert {:ok, _summary} =
             AgentMemory.create_session_summary(scope, memory_session, %{
               summary_type: "current_state",
               status: "current",
               content_redacted: "PRIVATE_AGENT_MEMORY_SUMMARY",
               summary_token_estimate: 12,
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               privacy_class: "derived",
               retention_policy: "rolling_30d"
             })

    assert {:ok, _attempt} =
             AgentMemory.create_reasoning_attempt(scope, memory_session, %{
               attempt_type: "memory_validation",
               status: "succeeded",
               provider: "fake",
               model: "fake:test",
               schema_name: "agent_memory.validation",
               schema_version: 1,
               schema_hash: hash("schema"),
               input_hash: hash("input"),
               output_hash: hash("output"),
               sanitized_output: %{
                 "rejected_candidates" => [%{"content" => "PRIVATE_REJECTED_CANDIDATE"}]
               },
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [event.id],
               input_tokens: 10,
               output_tokens: 3,
               latency_ms: 5,
               retention_policy: "audit_30d",
               expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day),
               metadata: %{"accepted_candidate_count" => 1, "quarantined_candidate_count" => 2}
             })

    assert {:ok, _job} = PruneMemoryWorker.enqueue(%{"tenant_id" => scope.tenant_id})

    other_session = chat_session_fixture(other_scope)
    other_message = chat_message_fixture(other_scope, other_session, "other private memory")
    {:ok, other_memory_session} = AgentMemory.upsert_session(other_scope, other_session)

    {:ok, other_shopper} =
      AgentMemory.upsert_peer(other_scope, %{
        peer_key:
          AgenticAssistantPlatformVe.AgentMemory.Peer.shopper_key(other_session.public_id),
        peer_type: "shopper",
        display_label: "Shopper"
      })

    assert {:ok, _other_event} =
             AgentMemory.append_event(other_scope, other_memory_session, %{
               agent_memory_peer_id: other_shopper.id,
               source_message_id: other_message.id,
               event_key: "other-activity-memory-event:#{other_message.id}",
               event_type: "user_message",
               role: "user",
               content_redacted: "PRIVATE_OTHER_MEMORY",
               source_start_sequence: other_message.sequence,
               source_end_sequence: other_message.sequence,
               source_message_ids: [other_message.id],
               privacy_class: "redacted_message",
               retention_policy: "recent_7d",
               expires_at: DateTime.add(DateTime.utc_now(:second), 7, :day)
             })

    summary = AdminOperations.activity_summary(scope)

    assert summary.agent_memory.events == 1
    assert summary.agent_memory.conclusions["accepted"] == 1
    assert summary.agent_memory.summaries["current"] == 1
    assert summary.agent_memory.rejected_candidate_count == 2

    assert Enum.any?(summary.agent_memory.queue, fn row ->
             row.worker_name == "PruneMemoryWorker" and row.state == "available"
           end)

    assert [
             %{
               attempt_type: "memory_validation",
               status: "succeeded",
               accepted_count: 1,
               rejected_count: 2
             }
           ] = summary.agent_memory.recent_reasoning_attempts

    safe_dump = inspect(summary.agent_memory)
    refute safe_dump =~ "PRIVATE_ACTIVITY_MEMORY"
    refute safe_dump =~ "PRIVATE_AGENT_MEMORY_CONCLUSION"
    refute safe_dump =~ "PRIVATE_AGENT_MEMORY_SUMMARY"
    refute safe_dump =~ "PRIVATE_REJECTED_CANDIDATE"
    refute safe_dump =~ "PRIVATE_OTHER_MEMORY"
    refute safe_dump =~ "ana@example.com"
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
end
