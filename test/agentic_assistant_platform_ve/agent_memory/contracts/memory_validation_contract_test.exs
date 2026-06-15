defmodule AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryValidationContractTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryValidationContract

  test "parses auditable validation decisions by candidate ref" do
    payload = %{
      "decisions" => [
        %{
          "candidate_ref" => "observations:0",
          "status" => "supported",
          "risk_category" => "current_intent",
          "reason" => "supported_by_cited_events",
          "source_event_ids" => [10],
          "source_message_ids" => [20]
        }
      ]
    }

    assert {:ok, parsed} =
             payload
             |> Jason.encode!()
             |> MemoryValidationContract.parse(["observations:0"])

    assert parsed["schema_name"] == "agent_memory.memory_validation"

    assert [%{"candidate_ref" => "observations:0", "status" => "supported"}] =
             parsed["decisions"]
  end

  test "rejects decisions for unknown candidate refs" do
    payload = %{
      "decisions" => [
        %{
          "candidate_ref" => "observations:99",
          "status" => "supported",
          "risk_category" => "current_intent",
          "reason" => "supported_by_cited_events",
          "source_event_ids" => [10],
          "source_message_ids" => [20]
        }
      ]
    }

    assert {:error, {:unknown_candidate_ref, "observations:99"}} =
             MemoryValidationContract.parse(payload, ["observations:0"])
  end

  test "cannot create or rewrite memory content" do
    payload = %{
      "decisions" => [
        %{
          "candidate_ref" => "observations:0",
          "status" => "supported",
          "risk_category" => "current_intent",
          "reason" => "supported_by_cited_events",
          "content" => "new memory content",
          "source_event_ids" => [10],
          "source_message_ids" => [20]
        }
      ]
    }

    assert {:error, {:memory_content_forbidden, ["decisions", "0", "content"]}} =
             MemoryValidationContract.parse(payload, ["observations:0"])
  end

  test "requires source references on decisions" do
    payload = %{
      "decisions" => [
        %{
          "candidate_ref" => "observations:0",
          "status" => "ambiguous",
          "risk_category" => "current_intent",
          "reason" => "ambiguous_source_support",
          "source_event_ids" => [],
          "source_message_ids" => [20]
        }
      ]
    }

    assert {:error, {:source_references_required, "source_event_ids"}} =
             MemoryValidationContract.parse(payload, ["observations:0"])
  end
end
