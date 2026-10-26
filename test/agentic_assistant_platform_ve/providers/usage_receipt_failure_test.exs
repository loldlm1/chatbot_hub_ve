defmodule AgenticAssistantPlatformVe.Providers.UsageReceiptFailureTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "stream receipt storage failure cannot become an eligible provider failure" do
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      sse(conn, [
        %{
          "id" => "fixture-response",
          "choices" => [],
          "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3}
        },
        frame(%{"content" => "Hola"}, "stop")
      ])
    end)

    opts =
      options(bypass)
      |> Keyword.put(:on_reported_usage, fn _ -> raise "synthetic-private-storage-error" end)

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)
    events = Enum.map(stream, & &1.event)

    assert [%Events.Error{error: :accounting_unavailable}] =
             Enum.filter(events, &match?(%Events.Error{}, &1))

    refute Enum.any?(events, &match?(%Events.Done{}, &1))
    refute inspect(events) =~ "synthetic-private-storage-error"
  end

  test "receipt storage failure blocks earlier tokens decoded in the same batch" do
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      sse(conn, [
        frame(%{"content" => "Hola"}),
        %{"id" => "fixture-response", "choices" => [], "usage" => %{"prompt_tokens" => 12}},
        frame(%{}, "stop")
      ])
    end)

    opts = options(bypass) |> Keyword.put(:on_reported_usage, fn _ -> {:error, :unavailable} end)
    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)
    events = Enum.map(stream, & &1.event)

    assert [%Events.Error{error: :accounting_unavailable}] =
             Enum.filter(events, &match?(%Events.Error{}, &1))

    refute Enum.any?(events, &match?(%Events.Token{}, &1))
    refute Enum.any?(events, &match?(%Events.Done{}, &1))
  end
end
