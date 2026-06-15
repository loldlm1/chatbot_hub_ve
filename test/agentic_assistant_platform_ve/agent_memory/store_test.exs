defmodule AgenticAssistantPlatformVe.AgentMemory.StoreTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Peer

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Necesito todas las bombas disponibles")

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

  describe "upserts and safe event ingestion" do
    test "upserts peers and sessions idempotently", %{scope: scope, chat_session: chat_session} do
      {:ok, first_peer} =
        AgentMemory.upsert_peer(scope, %{
          peer_key: Peer.shopper_key(chat_session.public_id),
          peer_type: "shopper",
          display_label: "First label"
        })

      {:ok, second_peer} =
        AgentMemory.upsert_peer(scope, %{
          peer_key: Peer.shopper_key(chat_session.public_id),
          peer_type: "shopper",
          display_label: "Updated label"
        })

      assert first_peer.id == second_peer.id
      assert second_peer.display_label == "Updated label"

      {:ok, second_memory_session} = AgentMemory.upsert_session(scope, chat_session)

      assert AgentMemory.get_session_by_chat_session(scope, chat_session).id ==
               second_memory_session.id
    end

    test "appends events idempotently by tenant and event key", context do
      attrs = event_attrs(context)

      assert {:ok, %Event{} = first_event} =
               AgentMemory.append_event(context.scope, context.memory_session, attrs)

      assert {:ok, %Event{} = second_event} =
               AgentMemory.append_event(context.scope, context.memory_session, attrs)

      assert first_event.id == second_event.id
      assert is_binary(first_event.content_hash)
      assert [event] = AgentMemory.list_events(context.scope, context.memory_session)
      assert event.event_key == attrs.event_key
      assert event.content_redacted == attrs.content_redacted
    end

    test "rejects cross-tenant writes and reads", context do
      other_scope = scope_fixture()
      other_chat_session = chat_session_fixture(other_scope)
      other_message = chat_message_fixture(other_scope, other_chat_session, "Otro tenant")
      {:ok, other_memory_session} = AgentMemory.upsert_session(other_scope, other_chat_session)

      assert AgentMemory.get_session(other_scope, context.memory_session.id) == nil
      assert AgentMemory.get_session_by_chat_session(other_scope, context.chat_session) == nil
      assert {:error, :not_found} = AgentMemory.list_events(other_scope, context.memory_session)
      assert [] = AgentMemory.list_events(other_scope, other_memory_session)

      assert {:error, :not_found} =
               AgentMemory.append_event(other_scope, context.memory_session, event_attrs(context))

      cross_tenant_source_attrs =
        context
        |> event_attrs()
        |> Map.merge(%{
          event_key: "cross-source:#{context.message.id}",
          source_message_ids: [other_message.id]
        })

      assert {:error, :not_found} =
               AgentMemory.append_event(
                 context.scope,
                 context.memory_session,
                 cross_tenant_source_attrs
               )
    end
  end

  describe "derived memory products" do
    test "creates observations, conclusions, peer cards, summaries, and context manifests",
         context do
      {:ok, event} =
        AgentMemory.append_event(context.scope, context.memory_session, event_attrs(context))

      {:ok, %Observation{} = observation} =
        AgentMemory.create_observation(context.scope, context.memory_session, %{
          observer_peer_id: context.assistant.id,
          observed_peer_id: context.shopper.id,
          source_event_id: event.id,
          level: "commitment",
          status: "accepted",
          content: "The assistant should preserve the user's request for all listed pumps.",
          confidence: "high",
          source_start_sequence: context.message.sequence,
          source_end_sequence: context.message.sequence,
          source_message_ids: [context.message.id],
          source_event_ids: [event.id],
          privacy_class: "derived",
          retention_policy: "durable_memory"
        })

      assert [^observation] =
               AgentMemory.list_observations(context.scope, context.memory_session,
                 status: "accepted"
               )

      {:ok, conclusion} =
        AgentMemory.create_conclusion(context.scope, context.memory_session, %{
          source_observation_id: observation.id,
          conclusion_type: "current_state",
          status: "accepted",
          content: "Current task is comparing all available pump options.",
          confidence: "high",
          source_start_sequence: context.message.sequence,
          source_end_sequence: context.message.sequence,
          source_message_ids: [context.message.id],
          source_event_ids: [event.id],
          source_observation_ids: [observation.id],
          privacy_class: "derived",
          retention_policy: "durable_memory"
        })

      assert [^conclusion] =
               AgentMemory.list_conclusions(context.scope, context.memory_session,
                 status: "accepted"
               )

      assert conclusion.observer_peer_id == context.assistant.id
      assert conclusion.observed_peer_id == context.shopper.id

      {:ok, peer_card} =
        AgentMemory.create_peer_card(context.scope, %{
          observer_peer_id: context.assistant.id,
          observed_peer_id: context.shopper.id,
          chat_session_id: context.chat_session.id,
          source_observation_id: observation.id,
          entry_type: "preference",
          status: "active",
          content: "Prefers comparing every option that the assistant already mentioned.",
          position: 1,
          source_start_sequence: context.message.sequence,
          source_end_sequence: context.message.sequence,
          source_message_ids: [context.message.id],
          source_observation_ids: [observation.id],
          privacy_class: "derived",
          retention_policy: "durable_memory"
        })

      assert [^peer_card] = AgentMemory.list_peer_cards(context.scope, context.shopper)

      {:ok, summary} =
        AgentMemory.create_session_summary(context.scope, context.memory_session, %{
          summary_type: "current_state",
          status: "current",
          content_redacted: "The user wants all previously mentioned pump options compared.",
          summary_token_estimate: 15,
          source_start_sequence: context.message.sequence,
          source_end_sequence: context.message.sequence,
          source_message_ids: [context.message.id],
          source_event_ids: [event.id],
          privacy_class: "derived",
          retention_policy: "rolling_30d"
        })

      assert [^summary] =
               AgentMemory.list_session_summaries(context.scope, context.memory_session,
                 summary_type: "current_state"
               )

      {:ok, reasoning_attempt} =
        AgentMemory.create_reasoning_attempt(context.scope, context.memory_session, %{
          attempt_type: "memory_derivation",
          status: "succeeded",
          provider: "test",
          model: "fixture",
          schema_name: "agent_memory.observation",
          schema_version: 1,
          schema_hash: hash("schema"),
          input_hash: hash("input"),
          output_hash: hash("output"),
          sanitized_output: %{"observations" => 1},
          source_start_sequence: context.message.sequence,
          source_end_sequence: context.message.sequence,
          source_message_ids: [context.message.id],
          source_event_ids: [event.id],
          input_tokens: 20,
          output_tokens: 8,
          latency_ms: 10,
          retention_policy: "audit_30d",
          expires_at: future()
        })

      {:ok, manifest} =
        AgentMemory.create_context_manifest(context.scope, context.memory_session, %{
          reasoning_attempt_id: reasoning_attempt.id,
          manifest_type: "planner",
          context_hash: hash("context"),
          input_token_estimate: 120,
          layers: [%{"type" => "summary", "token_estimate" => 15}],
          source_token_counts: %{"summary" => 15},
          omissions: %{"recent_messages" => 0},
          privacy_class: "derived",
          retention_policy: "audit_30d",
          expires_at: future()
        })

      assert [^manifest] =
               AgentMemory.list_context_manifests(context.scope, context.memory_session)
    end

    test "prunes only expired records for the provided tenant scope", context do
      expired_attrs =
        context
        |> event_attrs()
        |> Map.merge(%{event_key: "expired:#{context.message.id}", expires_at: past()})

      future_attrs =
        context
        |> event_attrs()
        |> Map.merge(%{event_key: "future:#{context.message.id}", expires_at: future()})

      {:ok, _expired_event} =
        AgentMemory.append_event(context.scope, context.memory_session, expired_attrs)

      {:ok, future_event} =
        AgentMemory.append_event(context.scope, context.memory_session, future_attrs)

      assert %{events: 1} = AgentMemory.prune_expired(context.scope, DateTime.utc_now(:second))
      assert [^future_event] = AgentMemory.list_events(context.scope, context.memory_session)
    end
  end

  defp event_attrs(%{
         message: message,
         shopper: shopper
       }) do
    %{
      agent_memory_peer_id: shopper.id,
      source_message_id: message.id,
      event_key: "chat_message:#{message.id}",
      event_type: "user_message",
      role: "user",
      content_redacted: message.content_redacted,
      source_start_sequence: message.sequence,
      source_end_sequence: message.sequence,
      source_message_ids: [message.id],
      privacy_class: "redacted_message",
      retention_policy: "recent_7d",
      expires_at: future(),
      metadata: %{"source" => "test"}
    }
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
  defp past, do: DateTime.add(DateTime.utc_now(:second), -1, :day)
end
