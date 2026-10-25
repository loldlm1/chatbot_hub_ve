defmodule AgenticAssistantPlatformVe.Providers.DispatchBoundaryTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "cancellation at the final streaming hook keeps its classification without sending" do
    bypass = Bypass.open()
    parent = self()
    checks = :atomics.new(1, [])

    Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
      send(parent, :unexpected_final_hook_request)
      sse(conn, [frame(%{"content" => "late"}, "stop")])
    end)

    opts =
      Keyword.put(options(bypass), :cancelled?, fn -> :atomics.add_get(checks, 1, 1) >= 4 end)

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Hi")], opts)
    assert [%Events.Error{error: :cancelled}] = Enum.map(stream, & &1.event)
    refute_receive :unexpected_final_hook_request
  end

  test "cancellation during admission prevents both buffered and streamed dispatch" do
    for mode <- [:invoke, :stream_typed_events] do
      bypass = Bypass.open()
      parent = self()
      cancelled = :atomics.new(1, [])

      Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
        send(parent, :unexpected_wire_request)

        if mode == :invoke,
          do: json(conn, completion()),
          else: sse(conn, [frame(%{"content" => "late"}, "stop")])
      end)

      opts =
        Keyword.merge(options(bypass),
          before_dispatch: fn _ ->
            :atomics.put(cancelled, 1, 1)
            :ok
          end,
          cancelled?: fn -> :atomics.get(cancelled, 1) == 1 end
        )

      case apply(Model, mode, [model(), [Message.user("Hi")], opts]) do
        {:ok, stream} -> assert [%Events.Error{error: :cancelled}] = Enum.map(stream, & &1.event)
        result -> assert result == {:error, :cancelled}
      end

      refute_receive :unexpected_wire_request
    end
  end

  test "OAuth rate limits issue one HTTP request in both modes" do
    for mode <- [:invoke, :stream_typed_events] do
      bypass = Bypass.open()

      Bypass.expect_once(bypass, fn conn ->
        json(conn, %{"error" => %{"message" => "synthetic-limit"}}, 429)
      end)

      case apply(Model, mode, [
             model(:openai_codex),
             [Message.user("Hi")],
             options(bypass, :openai_codex)
           ]) do
        {:ok, stream} ->
          assert [%Events.Error{error: :rate_limited}] = Enum.map(stream, & &1.event)

        result ->
          assert result == {:error, :rate_limited}
      end
    end
  end

  test "timeouts do not retry an ambiguous request" do
    for mode <- [:invoke, :stream_typed_events] do
      bypass = Bypass.open()
      parent = self()

      Bypass.expect_once(bypass, fn conn ->
        Process.flag(:trap_exit, true)
        send(parent, {:waiting_handler, self()})

        receive do
          :release -> json(conn, completion())
        after
          4_000 -> json(conn, completion())
        end
      end)

      opts = Keyword.put(options(bypass), :timeout, 2_000)

      task =
        Task.async(fn ->
          case apply(Model, mode, [model(), [Message.user("Hi")], opts]) do
            {:ok, stream} -> Enum.map(stream, & &1.event)
            result -> result
          end
        end)

      assert_receive {:waiting_handler, handler}, 2_000
      result = Task.await(task, 3_000)
      handler_monitor = Process.monitor(handler)
      send(handler, :release)
      assert_receive {:DOWN, ^handler_monitor, :process, ^handler, _reason}, 1_000

      reason =
        case result do
          {:error, reason} -> reason
          [%Events.Error{error: reason}] -> reason
        end

      assert reason in [:provider_timeout, :deadline_exceeded]
    end
  end
end
