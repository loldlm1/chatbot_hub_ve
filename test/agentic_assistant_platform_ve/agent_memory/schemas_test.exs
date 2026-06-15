defmodule AgenticAssistantPlatformVe.AgentMemory.SchemasTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary

  describe "schema changesets" do
    test "observations require explicit retention metadata" do
      attrs = observation_attrs() |> Map.delete(:retention_policy)

      changeset = Observation.changeset(%Observation{}, attrs)

      refute changeset.valid?
      assert %{retention_policy: ["can't be blank"]} = errors_on(changeset)
    end

    test "events require source sequence range or source message ids" do
      attrs =
        event_attrs()
        |> Map.delete(:source_start_sequence)
        |> Map.delete(:source_end_sequence)
        |> Map.put(:source_message_ids, [])

      changeset = Event.changeset(%Event{}, attrs)

      refute changeset.valid?

      assert "must include source sequence range or source ids" in errors_on(changeset).source_message_ids
    end

    test "peer cards restrict durable entry types and max item position" do
      attrs =
        peer_card_attrs()
        |> Map.put(:entry_type, "raw_transcript")
        |> Map.put(:position, PeerCard.max_items_per_type() + 1)

      changeset = PeerCard.changeset(%PeerCard{}, attrs)

      refute changeset.valid?
      assert "is invalid" in errors_on(changeset).entry_type

      assert "must be less than or equal to #{PeerCard.max_items_per_type()}" in errors_on(
               changeset
             ).position
    end

    test "session summaries support only planned summary types" do
      attrs = Map.put(session_summary_attrs(), :summary_type, "prompt_dump")

      changeset = SessionSummary.changeset(%SessionSummary{}, attrs)

      refute changeset.valid?
      assert "is invalid" in errors_on(changeset).summary_type
      assert "short" in SessionSummary.summary_types()
      assert "long" in SessionSummary.summary_types()
      assert "current_state" in SessionSummary.summary_types()
    end
  end

  defp expires_at, do: DateTime.add(DateTime.utc_now(:second), 7, :day)

  defp event_attrs do
    %{
      tenant_id: 1,
      agent_memory_session_id: 1,
      chat_session_id: 1,
      event_key: "message:1",
      event_type: "user_message",
      role: "user",
      content_redacted: "Necesito las bombas disponibles.",
      source_start_sequence: 1,
      source_end_sequence: 1,
      source_message_ids: [1],
      privacy_class: "redacted_message",
      retention_policy: "recent_7d",
      expires_at: expires_at()
    }
  end

  defp observation_attrs do
    %{
      tenant_id: 1,
      agent_memory_session_id: 1,
      chat_session_id: 1,
      level: "commitment",
      status: "accepted",
      content: "The assistant committed to compare the listed pumps.",
      confidence: "high",
      source_start_sequence: 1,
      source_end_sequence: 2,
      source_message_ids: [1, 2],
      privacy_class: "derived",
      retention_policy: "durable_memory"
    }
  end

  defp peer_card_attrs do
    %{
      tenant_id: 1,
      observer_peer_id: 1,
      observed_peer_id: 2,
      entry_type: "preference",
      status: "active",
      content: "Prefers concise product comparisons.",
      position: 1,
      source_start_sequence: 1,
      source_end_sequence: 2,
      source_message_ids: [1, 2],
      privacy_class: "derived",
      retention_policy: "durable_memory"
    }
  end

  defp session_summary_attrs do
    %{
      tenant_id: 1,
      agent_memory_session_id: 1,
      chat_session_id: 1,
      summary_type: "current_state",
      status: "current",
      content_redacted: "User is comparing available pumps.",
      summary_token_estimate: 18,
      source_start_sequence: 1,
      source_end_sequence: 2,
      source_message_ids: [1, 2],
      privacy_class: "derived",
      retention_policy: "rolling_30d"
    }
  end
end
