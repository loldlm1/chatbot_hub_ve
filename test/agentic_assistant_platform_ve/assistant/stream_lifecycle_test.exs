defmodule AgenticAssistantPlatformVe.Assistant.StreamLifecycleTest do
  use ExUnit.Case, async: false
  alias BeamWeaver.Stream.{Envelope, Events, Mux}

  test "a normally exiting live consumer cannot orphan a working native producer or its child" do
    owner = self()

    {consumer, consumer_monitor} =
      spawn_monitor(fn ->
        producer = fn emit ->
          send(owner, {:native_producer, self()})

          child =
            Task.async(fn ->
              send(owner, {:native_child, self()})

              receive do
                :release -> :ok
              end
            end)

          emit.(%Envelope{event: %Events.Token{text: "synthetic"}})
          Task.await(child, :infinity)
        end

        Mux.stream([{:fixture, producer}], max_buffer: 4, overflow: :block)
        |> Enum.each(fn
          %Envelope{event: %Events.Token{}} -> Process.exit(self(), :normal)
          _ -> :ok
        end)
      end)

    assert_receive {:native_producer, producer}, 3_000
    assert_receive {:native_child, child}, 3_000
    producer_monitor = Process.monitor(producer)
    child_monitor = Process.monitor(child)

    try do
      assert_receive {:DOWN, ^consumer_monitor, :process, ^consumer, :normal}, 1_000
      assert_receive {:DOWN, ^producer_monitor, :process, ^producer, _}, 500
      assert_receive {:DOWN, ^child_monitor, :process, ^child, _}, 500
    after
      Process.exit(consumer, :kill)
      Process.exit(producer, :kill)
      Process.exit(child, :kill)
    end
  end
end
