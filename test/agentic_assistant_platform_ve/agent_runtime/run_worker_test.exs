defmodule AgenticAssistantPlatformVe.AgentRuntime.RunWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime
  alias AgenticAssistantPlatformVe.AgentRuntime.Run

  defmodule InvalidPause do
    def run(_), do: :paused
  end

  defmodule UnjoinedCompletion do
    def run(lease) do
      {:ok, _} = AgentRuntime.enqueue_child(lease)
      {:ok, "completed"}
    end
  end

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    scope = scope_fixture()
    %{scope: {:tenant, scope.tenant_id}, session: chat_session_fixture(scope)}
  end

  for executor <- [InvalidPause, UnjoinedCompletion] do
    test "#{inspect(executor)} cannot acknowledge an unpersisted terminal transition", f do
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime,
        enabled: true,
        executor: unquote(executor)
      )

      {:ok, run} =
        AgentRuntime.enqueue(f.scope, %{profile: "admin", chat_session_id: f.session.id})

      assert {:error, :invalid_executor_transition} =
               AgentRuntime.RunWorker.perform(%Oban.Job{args: %{"run_id" => run.id}})

      assert Repo.get!(Run, run.id).status == "failed"

      refute Repo.exists?(
               from(r in Run, where: r.root_id == ^run.id and r.status in ["queued", "running"])
             )
    end
  end
end
