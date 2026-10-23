defmodule AgenticAssistantPlatformVe.AgentMemory.DeriverTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.{Contracts.MemoryDerivationContract, Deriver}
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures, as: Native

  setup do
    Native.enable()
    Native.source_fixture("Mi correo ana@example.com busca bombas")
  end

  test "native derivation records sanitized products and exact source ownership", f do
    output =
      Native.empty_output()
      |> Map.put("observations", [
        %{
          "observation_type" => "user_stated",
          "level" => "explicit",
          "content" => "User stated: #{f.message.content_redacted}",
          "confidence" => "high",
          "source_event_ids" => [f.event.id],
          "source_message_ids" => [f.message.id],
          "source_start_sequence" => f.message.sequence,
          "source_end_sequence" => f.message.sequence
        }
      ])

    lease = Native.claim(f.scope, f.memory_session, output)

    assert {:ok, attempt} =
             Native.with_heartbeat(lease, fn ->
               Deriver.derive(f.scope, f.memory_session, Native.opts(lease))
             end)

    assert attempt.status == "succeeded"
    assert attempt.schema_name == MemoryDerivationContract.schema_name()
    assert attempt.agent_run_id == lease.run_id
    assert attempt.metadata["candidate_observation_count"] == 1
    assert [%{"observation_type" => "user_stated"}] = attempt.sanitized_output["observations"]
    refute inspect(attempt) =~ "ana@example.com"
    assert inspect(attempt.sanitized_output) =~ "[EMAIL]"
    assert [_] = AgentMemory.list_reasoning_attempts(f.scope, f.memory_session)
  end

  test "invalid native JSON is terminal and cannot renew a derivation budget", f do
    lease = Native.claim(f.scope, f.memory_session, :invalid)

    assert {:error, _} =
             Native.with_heartbeat(lease, fn ->
               Deriver.derive(f.scope, f.memory_session, Native.opts(lease))
             end)

    assert [%{status: "failed"}] = AgentMemory.list_reasoning_attempts(f.scope, f.memory_session)

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Run, lease.run_id).provider_calls ==
             1
  end
end
