defmodule AgenticAssistantPlatformVe.AgentRuntime.RecoveryTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CapacityFixtures,
    CapacityProvider,
    Run,
    Runner,
    TurnExecution
  }

  setup do
    old =
      Map.new(
        [:agent_runtime, :admin_assistant_client, :ecommerce_provider],
        &{&1, Application.get_env(:agentic_assistant_platform_ve, &1)}
      )

    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :admin_assistant_client,
      AgenticAssistantPlatformVe.AgentRuntime.CapacityAdminClient
    )

    Application.put_env(
      :agentic_assistant_platform_ve,
      :ecommerce_provider,
      AgenticAssistantPlatformVe.AgentRuntime.CapacityCommerce
    )

    {:ok, tracker} = Agent.start(fn -> [] end)
    :ok = CapacityProvider.start()
    CapacityProvider.release()

    on_exit(fn ->
      Agent.stop(tracker)
      if Process.whereis(CapacityProvider), do: Agent.stop(CapacityProvider)

      Enum.each(old, fn {key, value} ->
        if value,
          do: Application.put_env(:agentic_assistant_platform_ve, key, value),
          else: Application.delete_env(:agentic_assistant_platform_ve, key)
      end)
    end)

    %{fixture: CapacityFixtures.seed(1, tracker)}
  end

  test "native storefront tool result completes with exact public facts", %{fixture: f} do
    run = CapacityFixtures.storefront(f)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, turn} = TurnExecution.start(lease)

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.Profiles.Storefront.build(lease,
               client: CapacityProvider
             )

    assert {:ok, current} = AgenticAssistantPlatformVe.AgentRuntime.ExecutionContext.load(lease)

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt.messages(
               current,
               turn,
               lease
             )

    assert {:ok, "completed"} = Runner.run(lease, client: CapacityProvider)
    assert Repo.get!(Run, run.id).tool_calls == 1
  end

  test "native admin planning cannot complete without its authorized read facts", %{fixture: f} do
    run = CapacityFixtures.admin(f)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, _} = AgenticAssistantPlatformVe.AgentRuntime.Admin.Execution.input(lease)

    assert {:ok, _} =
             AgenticAssistantPlatformVe.AgentRuntime.Profiles.Admin.build(lease,
               client: CapacityProvider
             )

    assert {:ok, "completed"} = Runner.run(lease, client: CapacityProvider)
    assert Repo.get!(Run, run.id).tool_calls == 2
  end
end
