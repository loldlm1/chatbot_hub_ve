defmodule AgenticAssistantPlatformVe.Providers.OutcomeGuardTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "durable chat denials retain their classification with zero HTTP", _ctx do
    bypass = Bypass.open()

    for reason <- [
          :event_unavailable,
          :stale_attempt,
          :stale_conversation,
          :session_expired,
          :session_closed
        ] do
      opts = options(bypass) ++ [execution_check: fn -> {:error, reason} end]
      assert {:error, ^reason} = Model.invoke(model(), [Message.user("Synthetic")], opts)
      assert {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)

      assert [%BeamWeaver.Stream.Envelope{event: %Events.Error{error: ^reason}}] =
               Enum.to_list(stream)
    end
  end

  test "sync output cannot complete when cancellation wins the outcome boundary" do
    bypass = Bypass.open()
    Bypass.expect_once(bypass, &json(&1, completion()))
    flag = start_supervised!({Agent, fn -> false end})

    opts =
      options(bypass) ++
        [
          cancelled?: fn -> Agent.get(flag, & &1) end,
          on_request_outcome: fn
            :completed, _ -> Agent.update(flag, fn _ -> true end)
            _, _ -> :ok
          end
        ]

    assert {:error, :cancelled} = Model.invoke(model(), [Message.user("Synthetic")], opts)
  end

  test "stream output cannot emit Done when cancellation wins the outcome boundary" do
    bypass = Bypass.open()
    Bypass.expect_once(bypass, fn conn -> sse(conn, [frame(%{"content" => "Hola"}, "stop")]) end)
    flag = start_supervised!({Agent, fn -> false end})

    opts =
      options(bypass) ++
        [
          cancelled?: fn -> Agent.get(flag, & &1) end,
          on_request_outcome: fn
            :completed, _ -> Agent.update(flag, fn _ -> true end)
            _, _ -> :ok
          end
        ]

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)
    events = Enum.map(stream, & &1.event)
    assert Enum.any?(events, &match?(%Events.Error{error: :cancelled}, &1))
    refute Enum.any?(events, &match?(%Events.Done{}, &1))
  end

  test "an explicitly cancelled sync request records cancellation rather than failure" do
    bypass = Bypass.open()
    parent = self()

    opts =
      options(bypass) ++
        [
          cancelled?: fn -> true end,
          on_request_outcome: fn status, reason ->
            send(parent, {:outcome, status, reason})
            :ok
          end
        ]

    assert {:error, :cancelled} = Model.invoke(model(), [Message.user("Synthetic")], opts)
    assert_receive {:outcome, :cancelled, :cancelled}
  end
end
