defmodule AgenticAssistantPlatformVe.Providers.ConnectionDispatchTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Credentials, Model}
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "invoke and streaming recheck a disabled generation after resolution and before any wire request" do
    for mode <- [:invoke, :stream_typed_events] do
      scope = scope_fixture()

      {:ok, connection} =
        Providers.connect(
          scope,
          %{role: "primary", auth_mode: "api_key", model: "gpt-fixture"},
          %{api_key: "synthetic-private-transport-secret"}
        )

      model = %Model{
        tenant_id: scope.tenant_id,
        connection_id: connection.id,
        provider: :openai,
        model: "gpt-fixture"
      }

      owner = self()
      bypass = Bypass.open()

      Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
        send(owner, :unexpected_dispatch)
        Plug.Conn.resp(conn, 503, "synthetic-body")
      end)

      opts = [
        trace: false,
        timeout: 5000,
        resolve_connection: fn model ->
          with {:ok, resolved} <- Credentials.resolve(model) do
            # The trusted fixture resolver uses the existing transport endpoint
            # seam while preserving Resolved's actual generation guard.
            {:ok, Map.put(resolved, :base_url, "http://127.0.0.1:#{bypass.port}/v1")}
          end
        end,
        before_dispatch: fn _ ->
          {:ok, _} = Providers.set_enabled(scope, connection.id, false)
          :ok
        end
      ]

      case apply(Model, mode, [model, [Message.user("synthetic input")], opts]) do
        {:ok, stream} when mode == :stream_typed_events ->
          assert [%Events.Error{}] = Enum.map(stream, & &1.event)

        result ->
          assert result == {:error, :provider_unavailable}
      end

      refute_received :unexpected_dispatch
    end
  end

  test "the supervised stream task rechecks generation after construction and before dispatch" do
    scope = scope_fixture()

    {:ok, connection} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-fixture"}, %{
        api_key: "synthetic-private-transport-secret"
      })

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai,
      model: "gpt-fixture"
    }

    owner = self()
    bypass = Bypass.open()

    Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
      send(owner, :unexpected_dispatch)
      Plug.Conn.resp(conn, 503, "synthetic-body")
    end)

    opts = [
      trace: false,
      timeout: 5000,
      resolve_connection: fn model ->
        with {:ok, resolved} <- Credentials.resolve(model),
             do: {:ok, Map.put(resolved, :base_url, "http://127.0.0.1:#{bypass.port}/v1")}
      end,
      before_wire: fn ->
        send(owner, {:at_wire, self()})

        receive do
          :release -> :ok
        after
          5000 -> {:error, :deadline_exceeded}
        end
      end
    ]

    task =
      Task.async(fn ->
        {:ok, stream} = Model.stream_typed_events(model, [Message.user("synthetic input")], opts)
        Enum.map(stream, & &1.event)
      end)

    try do
      assert_receive {:at_wire, wire_task}, 5000
      refute wire_task == task.pid
      assert {:ok, _} = Providers.set_enabled(scope, connection.id, false)
      send(wire_task, :release)
      assert [%Events.Error{}] = Task.await(task, 5000)
      refute_received :unexpected_dispatch
    after
      if Process.alive?(task.pid), do: Task.shutdown(task, :brutal_kill)
    end
  end
end
