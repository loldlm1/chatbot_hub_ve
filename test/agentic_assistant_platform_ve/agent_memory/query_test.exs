defmodule AgenticAssistantPlatformVe.AgentMemory.QueryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Peer

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)

    message =
      chat_message_fixture(
        scope,
        chat_session,
        "RAW_TRANSCRIPT_SECRET should not appear in safe memory query output."
      )

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        agent_memory_peer_id: shopper.id,
        source_message_id: message.id,
        event_key: "query:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    {:ok, self_observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: shopper.id,
        observed_peer_id: shopper.id,
        source_event_id: event.id,
        level: "explicit",
        status: "accepted",
        content: "I prefer concise product comparisons.",
        confidence: "high",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, assistant_observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        source_event_id: event.id,
        level: "commitment",
        status: "accepted",
        content: "Assistant should keep comparing pump options.",
        confidence: "high",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, conclusion} =
      AgentMemory.create_conclusion(scope, memory_session, %{
        source_observation_id: assistant_observation.id,
        conclusion_type: "current_state",
        status: "accepted",
        content: "Current state is a pump comparison for the shopper.",
        confidence: "high",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        source_observation_ids: [assistant_observation.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, peer_card} =
      AgentMemory.create_peer_card(scope, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        chat_session_id: chat_session.id,
        source_observation_id: self_observation.id,
        entry_type: "preference",
        status: "active",
        content: "Prefers concise product comparisons.",
        position: 1,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_observation_ids: [self_observation.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, summary} =
      AgentMemory.create_session_summary(scope, memory_session, %{
        summary_type: "current_state",
        status: "current",
        content_redacted: "The shopper is comparing available pump options.",
        summary_token_estimate: 12,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d"
      })

    %{
      scope: scope,
      chat_session: chat_session,
      memory_session: memory_session,
      shopper: shopper,
      assistant: assistant,
      self_observation: self_observation,
      assistant_observation: assistant_observation,
      conclusion: conclusion,
      peer_card: peer_card,
      summary: summary
    }
  end

  test "returns prompt-ready context without raw transcript exposure", context do
    assert {:ok, query} = AgentMemory.query_context(context.scope, context.memory_session)

    assert query.prompt_ready
    assert query.observed_peer.id == context.shopper.id
    assert [%{id: summary_id}] = query.summaries
    assert summary_id == context.summary.id
    assert [%{id: peer_card_id}] = query.peer_cards
    assert peer_card_id == context.peer_card.id
    assert Enum.any?(query.memory, &(&1.type == :conclusion and &1.id == context.conclusion.id))
    assert query.metadata.raw_transcript_included == false
    assert query.metadata.provider_payload_included == false
    refute inspect(query) =~ "RAW_TRANSCRIPT_SECRET"
  end

  test "returns distinct shopper-self and assistant-observed representations", context do
    assert {:ok, representation} =
             AgentMemory.query_representation(context.scope, context.memory_session)

    assert representation.observed_peer.id == context.shopper.id

    assert [%{type: :observation, id: self_id}] = representation.self.memory
    assert self_id == context.self_observation.id

    assert Enum.any?(representation.assistant_observed.memory, fn item ->
             item.type == :conclusion and item.id == context.conclusion.id and
               item.perspective.observer_peer_id == context.assistant.id and
               item.perspective.observed_peer_id == context.shopper.id
           end)

    refute Enum.any?(
             representation.assistant_observed.memory,
             &(&1.type == :observation and &1.id == self_id)
           )
  end

  test "lets internal callers inspect peer cards and conclusions through safe products",
       context do
    assert {:ok, cards} = AgentMemory.query_peer_cards(context.scope, context.shopper)
    assert [%{id: card_id, perspective: perspective}] = cards.cards
    assert card_id == context.peer_card.id
    assert perspective.observer_peer_id == context.assistant.id
    assert perspective.observed_peer_id == context.shopper.id

    assert {:ok, conclusions} =
             AgentMemory.query_conclusions(context.scope, context.memory_session,
               observer_peer: context.assistant,
               observed_peer: context.shopper
             )

    assert [%{id: conclusion_id, type: :conclusion}] = conclusions.conclusions
    assert conclusion_id == context.conclusion.id
    refute inspect(conclusions) =~ "RAW_TRANSCRIPT_SECRET"
  end

  test "rejects cross-tenant query access", context do
    other_scope = scope_fixture()

    assert {:error, :not_found} =
             AgentMemory.query_context(other_scope, context.memory_session)

    assert {:error, :not_found} =
             AgentMemory.query_peer_cards(other_scope, context.shopper)
  end

  defp shopper_peer(scope, memory_session) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: Peer.shopper_key(memory_session.session_key),
      peer_type: "shopper",
      display_label: "Shopper"
    })
  end

  defp assistant_peer(scope) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: Peer.assistant_key(),
      peer_type: "assistant",
      display_label: "Assistant"
    })
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
