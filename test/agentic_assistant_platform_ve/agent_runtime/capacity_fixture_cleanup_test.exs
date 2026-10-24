defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityFixtureCleanupTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime.{CapacityFixtures, Run}
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker

  test "capacity cleanup removes only its owned ingestion jobs" do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    {:ok, tracker} = Agent.start(fn -> [] end)
    on_exit(fn -> Agent.stop(tracker) end)
    a = CapacityFixtures.seed(6, tracker)
    b = CapacityFixtures.seed(7, tracker)
    own = CapacityFixtures.storefront(a)
    other = CapacityFixtures.storefront(b)
    {:ok, own_job} = IngestTurnWorker.enqueue(own.tenant_id, own.chat_turn_id)
    {:ok, other_job} = IngestTurnWorker.enqueue(other.tenant_id, other.chat_turn_id)

    CapacityFixtures.cleanup([own.tenant_id])

    refute Repo.get(Oban.Job, own_job.id)
    assert Repo.get!(Oban.Job, other_job.id).args["tenant_id"] == other.tenant_id
    assert Repo.get!(Run, other.id).tenant_id == other.tenant_id
  end
end
