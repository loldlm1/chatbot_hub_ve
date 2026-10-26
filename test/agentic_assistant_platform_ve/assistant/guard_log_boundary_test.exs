defmodule AgenticAssistantPlatformVe.Assistant.GuardLogBoundaryTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.ExecutionGuard
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  import ExUnit.CaptureLog

  defmodule Handler do
    def adding_handler(config), do: {:ok, config}
    def removing_handler(_config), do: :ok
    def log(event, %{config: %{owner: owner}}), do: send(owner, {:guard_structured_log, event})
  end

  test "actual Guard OTP crash reports never expose private captured evidence or the triggering message" do
    scope = scope_fixture()
    {:ok, guard} = ExecutionGuard.open(scope, [])
    {pid, _} = guard

    {:ok, _} =
      ExecutionGuard.register_products(guard, [
        %ProductDocument{id: 123, tenant_id: scope.tenant_id, catalog_status: "active"}
      ])

    assert {:ok, [_]} =
             ExecutionGuard.record_evidence(guard, [
               %{
                 "reference" => "p_123",
                 "title" => "synthetic-private-evidence",
                 "description_excerpt" => "synthetic-private-tool-body"
               }
             ])

    :ok = :logger.add_handler(__MODULE__, Handler, %{config: %{owner: self()}})
    on_exit(fn -> :logger.remove_handler(__MODULE__) end)
    monitor = Process.monitor(pid)
    refute inspect(:sys.get_status(pid), limit: :infinity) =~ "synthetic-private-"

    rendered =
      capture_log(fn ->
        GenServer.cast(pid, {:unsupported, "synthetic-private-trigger"})
        assert_receive {:DOWN, ^monitor, :process, ^pid, _}, 2_000
        Logger.flush()
      end)

    refute rendered =~ "synthetic-private-"
    assert_receive {:guard_structured_log, event}, 1_000
    assert event.msg == {:string, "Provider library diagnostic; payload omitted"}
    assert Enum.all?(Map.keys(event.meta), &(&1 in [:mfa, :time, :pid, :gl]))
    refute inspect(event, limit: :infinity) =~ "synthetic-private-"
    inspect_remaining()
  end

  defp inspect_remaining do
    receive do
      {:guard_structured_log, event} ->
        refute inspect(event, limit: :infinity) =~ "synthetic-private-"
        inspect_remaining()
    after
      0 -> :ok
    end
  end
end
