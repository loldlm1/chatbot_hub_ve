defmodule AgenticAssistantPlatformVe.AgentMemory.SearchTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Peer

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)

    first_message =
      chat_message_fixture(scope, chat_session, "Necesito bombas economicas disponibles")

    second_message =
      chat_message_fixture(scope, chat_session, "Tambien prefiero opciones duraderas")

    first_event = append_event(scope, memory_session, shopper, first_message)
    second_event = append_event(scope, memory_session, shopper, second_message)

    {:ok, commitment} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        source_event_id: first_event.id,
        level: "commitment",
        status: "accepted",
        content: "Assistant must compare the shopper's requested económicas pump options.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [first_event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, self_observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: shopper.id,
        observed_peer_id: shopper.id,
        source_event_id: second_event.id,
        level: "explicit",
        status: "accepted",
        content: "I prefer durable product options.",
        confidence: "high",
        source_start_sequence: second_message.sequence,
        source_end_sequence: second_message.sequence,
        source_message_ids: [second_message.id],
        source_event_ids: [second_event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    {:ok, conclusion} =
      AgentMemory.create_conclusion(scope, memory_session, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        source_observation_id: commitment.id,
        conclusion_type: "current_state",
        status: "accepted",
        content: "Current task is comparing pump options for the shopper.",
        confidence: "high",
        source_start_sequence: first_message.sequence,
        source_end_sequence: first_message.sequence,
        source_message_ids: [first_message.id],
        source_event_ids: [first_event.id],
        source_observation_ids: [commitment.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    other = other_tenant_memory("tenantisolatedphrase must stay isolated.")

    %{
      scope: scope,
      memory_session: memory_session,
      shopper: shopper,
      assistant: assistant,
      first_message: first_message,
      second_message: second_message,
      commitment: commitment,
      self_observation: self_observation,
      conclusion: conclusion,
      other_scope: other.scope,
      other_memory_session: other.memory_session
    }
  end

  test "retrieves session-scoped observations and conclusions with lexical metadata", context do
    assert {:ok, result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "pump options")

    assert result.metadata.retrieval_mode == :lexical
    assert result.metadata.embedding_status == :unavailable
    assert result.metadata.deterministic_fallback
    assert result.metadata.scope.tenant_id == context.scope.tenant_id
    assert result.metadata.scope.agent_memory_session_id == context.memory_session.id

    assert Enum.any?(
             result.results,
             &(&1.type == :observation and &1.id == context.commitment.id)
           )

    assert Enum.any?(result.results, &(&1.type == :conclusion and &1.id == context.conclusion.id))
  end

  test "filters by peer perspective, observation level, and source range", context do
    assert {:ok, result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "",
               types: [:observation],
               observer_peer: context.assistant,
               observed_peer: context.shopper,
               level: "commitment",
               source_range: {context.first_message.sequence, context.first_message.sequence}
             )

    assert [%{type: :observation, id: id, level: "commitment"}] = result.results
    assert id == context.commitment.id

    assert {:ok, empty_result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "",
               types: [:observation],
               observer_peer: context.assistant,
               observed_peer: context.shopper,
               level: "commitment",
               source_range: {context.second_message.sequence, context.second_message.sequence}
             )

    assert empty_result.results == []
  end

  test "keeps shopper self-observations distinct from assistant-observed conclusions", context do
    assert {:ok, self_result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "",
               observer_peer: context.shopper,
               observed_peer: context.shopper
             )

    assert [%{type: :observation, id: self_id}] = self_result.results
    assert self_id == context.self_observation.id

    assert {:ok, assistant_result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "",
               types: [:conclusion],
               observer_peer: context.assistant,
               observed_peer: context.shopper
             )

    assert [%{type: :conclusion, id: conclusion_id}] = assistant_result.results
    assert conclusion_id == context.conclusion.id
  end

  test "never crosses tenants", context do
    assert {:error, :not_found} =
             AgentMemory.search_memory(
               context.other_scope,
               context.memory_session,
               "pump options"
             )

    assert {:ok, result} =
             AgentMemory.search_memory(
               context.scope,
               context.memory_session,
               "tenantisolatedphrase"
             )

    assert result.results == []

    assert {:ok, other_result} =
             AgentMemory.search_memory(
               context.other_scope,
               context.other_memory_session,
               "tenantisolatedphrase"
             )

    assert [%{type: :observation}] = other_result.results
  end

  test "uses deterministic fallback when full text does not match normalized content", context do
    assert {:ok, result} =
             AgentMemory.search_memory(context.scope, context.memory_session, "economicas")

    assert result.metadata.fallback_used
    assert [%{id: id} | _rest] = result.results
    assert id == context.commitment.id
  end

  defp other_tenant_memory(content) do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)
    message = chat_message_fixture(scope, chat_session, content)
    event = append_event(scope, memory_session, shopper, message)

    {:ok, _observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        source_event_id: event.id,
        level: "explicit",
        status: "accepted",
        content: content,
        confidence: "high",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "durable_memory"
      })

    %{scope: scope, memory_session: memory_session}
  end

  defp append_event(scope, memory_session, shopper, message) do
    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        agent_memory_peer_id: shopper.id,
        source_message_id: message.id,
        event_key: "search:#{message.id}",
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

    event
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
