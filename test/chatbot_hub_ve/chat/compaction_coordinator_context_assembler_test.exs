defmodule ChatbotHubVe.Chat.CompactionCoordinatorContextAssemblerTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionCoordinator
  alias ChatbotHubVe.LLM.PromptBudget

  test "forced budget path uses AgentMemory summary without legacy compaction writes" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)

    first = append_chat_and_memory_event(scope, session, memory_session, "Mensaje inicial largo")

    {:ok, _assistant_message} =
      Chat.append_assistant_message(scope, session, String.duplicate("Respuesta amplia. ", 20))

    {:ok, %{message: latest_message}} =
      Chat.append_user_message(scope, session, "Continuemos con eso")

    {:ok, _observation} =
      AgentMemory.create_observation(scope, memory_session, %{
        observer_peer_id: assistant.id,
        observed_peer_id: shopper.id,
        source_event_id: first.event.id,
        level: "explicit",
        status: "accepted",
        content: "User started a long continuity-sensitive request.",
        confidence: "high",
        source_start_sequence: first.message.sequence,
        source_end_sequence: first.message.sequence,
        source_message_ids: [first.message.id],
        source_event_ids: [first.event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d",
        expires_at: future()
      })

    messages = Chat.list_recent_messages(scope, session)

    budget =
      PromptBudget.new(
        target_input_tokens: 80,
        session_compaction_min_tokens: 10,
        session_compaction_max_tokens: 20,
        summary_preserve_latest_messages: 1
      )

    assert {:ok, ^session, prompt_messages, nil} =
             CompactionCoordinator.prepare_context(
               scope,
               session,
               messages,
               %{prompt_budget: budget},
               latest_message
             )

    assert Enum.all?(prompt_messages, &(&1.sequence > first.message.sequence))
    assert AgentMemory.list_session_summaries(scope, memory_session, status: "current") != []
    assert CompactionCoordinator.list_session_summaries(scope, session) == []
  end

  defp append_chat_and_memory_event(scope, session, memory_session, content) do
    message = chat_message_fixture(scope, session, content)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "forced-context:#{message.id}",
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

    %{message: message, event: event}
  end

  defp shopper_peer(scope, memory_session) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "shopper:#{memory_session.session_key}",
      peer_type: "shopper",
      display_label: "Shopper"
    })
  end

  defp assistant_peer(scope) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "assistant:default",
      peer_type: "assistant",
      display_label: "Assistant"
    })
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
