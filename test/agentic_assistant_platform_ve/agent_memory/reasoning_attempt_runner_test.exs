defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunnerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures, as: Native

  setup do
    Native.enable()
    Native.source_fixture()
  end

  test "native provider refusal stays terminal and raw diagnostic content is excluded", f do
    lease = Native.claim(f.scope, f.memory_session, :refusal)

    assert {:error, _} =
             Native.with_heartbeat(lease, fn ->
               AgentMemory.Deriver.derive(f.scope, f.memory_session, Native.opts(lease))
             end)

    assert [%{status: "failed"} = attempt] =
             AgentMemory.list_reasoning_attempts(f.scope, f.memory_session)

    assert attempt.agent_run_id == lease.run_id
    refute inspect(attempt) =~ "SYNTHETIC-PRIVATE-REFUSAL"

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Run, lease.run_id).provider_calls ==
             1
  end
end
