defmodule AgenticAssistantPlatformVe.AgentMemory.PeerCardTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.PeerCardDeriver

  test "derives durable preference entries with source provenance" do
    observation = %Observation{
      id: 10,
      status: "accepted",
      level: "explicit",
      content: "Prefiero opciones economicas y duraderas siempre.",
      confidence: "high",
      source_start_sequence: 1,
      source_end_sequence: 1,
      source_message_ids: [20],
      source_event_ids: [30],
      metadata: %{"risk_category" => "durable_preference"}
    }

    assert [entry] = PeerCardDeriver.derive_entries([observation])

    assert entry["entry_type"] == "preference"
    assert entry["content"] =~ "Prefiero opciones economicas"
    assert entry["source_observation_id"] == observation.id
    assert entry["source_observation_ids"] == [observation.id]
    assert entry["source_message_ids"] == [20]
    assert entry["retention_policy"] == "durable_memory"
  end

  test "rejects transient session topics from peer-card derivation" do
    transient = %Observation{
      id: 11,
      status: "accepted",
      level: "explicit",
      content: "Ahora necesito revisar pintura blanca.",
      confidence: "high",
      source_start_sequence: 1,
      source_end_sequence: 1,
      source_message_ids: [21],
      source_event_ids: [31],
      metadata: %{}
    }

    assert PeerCard.transient_topic?(transient.content)
    assert [] = PeerCardDeriver.derive_entries([transient])
  end

  test "keeps entry categories bounded and mergeable" do
    assert PeerCard.durable_entry_types() == ~w(identity preference trait instruction)
    assert PeerCard.max_items_per_type() == 40
    assert PeerCard.merge_source_ids([1, 2], [2, 3]) == [1, 2, 3]
    assert PeerCard.entry_type_for("Instruccion: siempre responder breve") == "instruction"
    assert PeerCard.entry_type_for("Soy comprador frecuente") == "identity"
  end

  test "source payload is compact and hashable" do
    observation = %Observation{
      id: 12,
      status: "accepted",
      level: "explicit",
      content: "Prefiere productos duraderos.",
      confidence: "high",
      source_start_sequence: 2,
      source_end_sequence: 2,
      source_message_ids: [22],
      source_event_ids: [32],
      metadata: %{}
    }

    payload = PeerCardDeriver.source_payload([observation])

    assert [%{"observation_id" => 12, "source_message_ids" => [22]}] =
             payload["accepted_observations"]

    assert is_binary(PeerCardDeriver.input_hash([observation]))
  end
end
