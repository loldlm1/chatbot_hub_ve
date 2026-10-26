defmodule AgenticAssistantPlatformVeWeb.StreamLeaseTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVeWeb.StreamLease

  test "independent expiry kills a blocked subscriber owner without depending on its mailbox" do
    supervisor = start_supervised!({Task.Supervisor, []})

    owner =
      spawn(fn ->
        receive do
          :never -> :ok
        end
      end)

    monitor = Process.monitor(owner)
    assert {:ok, _} = StreamLease.start(owner, supervisor: supervisor, lifetime_ms: 25)
    assert_receive {:DOWN, ^monitor, :process, ^owner, :killed}, 1_000
  end

  test "normal cleanup stops the expiry actor while preserving its request owner" do
    supervisor = start_supervised!({Task.Supervisor, []})
    assert {:ok, lease} = StreamLease.start(self(), supervisor: supervisor, lifetime_ms: 25)
    monitor = Process.monitor(lease)
    assert :ok = StreamLease.stop(lease)
    assert_receive {:DOWN, ^monitor, :process, ^lease, _}, 1_000
    assert Process.alive?(self())
  end
end
