defmodule AgenticAssistantPlatformVe.Providers.AdmissionTest do
  use ExUnit.Case, async: false

  alias AgenticAssistantPlatformVe.Providers.Admission
  alias AgenticAssistantPlatformVe.Tenants.Scope

  setup do
    server = start_supervised!({Admission, name: nil, global_limit: 2, per_tenant_limit: 1})
    %{opts: [name: server]}
  end

  test "parallel conversations share tenant and node ceilings", %{opts: opts} do
    assert {:ok, first} = Admission.acquire(scope(1), opts)
    assert {:error, :capacity_limited} = Admission.acquire(scope(1), opts)
    assert {:ok, second} = Admission.acquire(scope(2), opts)
    assert {:error, :capacity_limited} = Admission.acquire(scope(3), opts)
    :ok = Admission.release(first, opts)
    assert {:ok, third} = Admission.acquire(scope(3), opts)
    :ok = Admission.release(second, opts)
    :ok = Admission.release(third, opts)
  end

  test "success, returned errors and raised failures release a permit", %{opts: opts} do
    assert :ok = Admission.with_permit(scope(1), opts, fn -> :ok end)

    assert {:error, :provider_timeout} =
             Admission.with_permit(scope(1), opts, fn -> {:error, :provider_timeout} end)

    assert_raise RuntimeError, "synthetic failure", fn ->
      Admission.with_permit(scope(1), opts, fn -> raise "synthetic failure" end)
    end

    assert :ok = Admission.with_permit(scope(1), opts, fn -> :ok end)
  end

  test "a killed wire owner cannot retain capacity", %{opts: opts} do
    parent = self()

    {pid, monitor} =
      spawn_monitor(fn ->
        {:ok, _} = Admission.acquire(scope(1), opts)
        send(parent, :wire_admitted)

        receive do
          :finish -> :ok
        end
      end)

    assert_receive :wire_admitted
    assert {:error, :capacity_limited} = Admission.acquire(scope(1), opts)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}

    result =
      Enum.reduce_while(1..50, nil, fn _, _ ->
        case Admission.acquire(scope(1), opts) do
          {:ok, ref} ->
            {:halt, {:ok, ref}}

          other ->
            Process.sleep(5)
            {:cont, other}
        end
      end)

    assert {:ok, ref} = result
    :ok = Admission.release(ref, opts)
  end

  test "an inactive scope is denied without consuming capacity", %{opts: opts} do
    assert {:error, :forbidden} = Admission.acquire(%{scope(1) | status: "disabled"}, opts)
    assert :ok = Admission.with_permit(scope(1), opts, fn -> :ok end)
  end

  test "startup inherits configured limits without per-call overrides" do
    app = :agentic_assistant_platform_ve
    original = Application.fetch_env!(app, :providers)
    on_exit(fn -> Application.put_env(app, :providers, original) end)

    Application.put_env(
      app,
      :providers,
      Keyword.put(original, :concurrency, global_limit: 1, per_tenant_limit: 1)
    )

    {:ok, server} = Admission.start_link(name: nil)
    on_exit(fn -> if Process.alive?(server), do: GenServer.stop(server) end)

    assert {:ok, ref} = Admission.acquire(scope(1), name: server)
    assert {:error, :capacity_limited} = Admission.acquire(scope(2), name: server)
    :ok = Admission.release(ref, name: server)
  end

  defp scope(id),
    do: %Scope{tenant_id: id, tenant_public_id: "ten_#{id}", status: "active", tier: "starter"}
end
