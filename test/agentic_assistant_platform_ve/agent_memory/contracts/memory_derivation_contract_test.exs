defmodule AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContractTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract

  test "parses explicit user observations and assistant commitments with source references" do
    payload = %{
      "observations" => [
        %{
          "observation_type" => "user_stated",
          "level" => "explicit",
          "content" => "User stated they are comparing pumps.",
          "confidence" => "high",
          "source_event_ids" => [10],
          "source_message_ids" => [20],
          "source_start_sequence" => 1,
          "source_end_sequence" => 1
        }
      ],
      "assistant_commitments" => [
        %{
          "content" => "Assistant committed to compare available options.",
          "confidence" => "high",
          "source_event_ids" => [11],
          "source_message_ids" => [21],
          "source_start_sequence" => 2,
          "source_end_sequence" => 2
        }
      ],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => []
    }

    assert {:ok, parsed} = payload |> Jason.encode!() |> MemoryDerivationContract.parse()

    assert parsed["schema_name"] == "agent_memory.memory_derivation"

    assert [%{"observation_type" => "user_stated", "level" => "explicit"}] =
             parsed["observations"]

    assert [%{"content" => "Assistant committed to compare available options."}] =
             parsed["assistant_commitments"]
  end

  test "requires event and message references on every output item" do
    payload = %{
      "observations" => [
        %{
          "observation_type" => "user_stated",
          "level" => "explicit",
          "content" => "User stated a preference.",
          "confidence" => "high",
          "source_event_ids" => [],
          "source_message_ids" => [20]
        }
      ],
      "assistant_commitments" => [],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => []
    }

    assert {:error, {:source_references_required, "source_event_ids"}} =
             MemoryDerivationContract.parse(payload)
  end

  test "rejects planner and workflow fields" do
    payload = %{
      "observations" => [],
      "assistant_commitments" => [],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => [],
      "turn_action" => "answer_now"
    }

    assert {:error, {:planner_fields_forbidden, ["turn_action"]}} =
             MemoryDerivationContract.parse(payload)
  end

  test "does not allow assistant commitments inside user-stated observations" do
    payload = %{
      "observations" => [
        %{
          "observation_type" => "assistant_commitment",
          "level" => "commitment",
          "content" => "Assistant promised a comparison.",
          "confidence" => "high",
          "source_event_ids" => [10],
          "source_message_ids" => [20]
        }
      ],
      "assistant_commitments" => [],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => []
    }

    assert {:error, {:invalid_required_value, "observation_type", "user_stated"}} =
             MemoryDerivationContract.parse(payload)
  end
end
