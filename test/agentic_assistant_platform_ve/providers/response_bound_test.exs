defmodule AgenticAssistantPlatformVe.Providers.ResponseBoundTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "sync visible output obeys its smaller semantic byte limit" do
    bypass = Bypass.open()
    Bypass.expect_once(bypass, fn conn -> json(conn, completion(String.duplicate("x", 256))) end)
    opts = Keyword.put(options(bypass), :max_output_bytes, 64)
    assert {:error, :output_limit} = Model.invoke(model(), [Message.user("Synthetic")], opts)
  end

  for kind <- [:text, :tool_arguments] do
    @kind kind
    test "sync raw-body bound rejects oversized #{@kind} before native response decoding" do
      bypass = Bypass.open()
      large = String.duplicate("synthetic-private-payload", 400)

      Bypass.expect_once(bypass, fn conn ->
        body =
          case @kind do
            :text ->
              completion(large)

            :tool_arguments ->
              completion(nil, [
                %{
                  "id" => "call-one",
                  "type" => "function",
                  "function" => %{
                    "name" => "search_products",
                    "arguments" => Jason.encode!(%{"q" => large})
                  }
                }
              ])
          end

        json(conn, body)
      end)

      assert {:error, :output_limit} =
               Model.invoke(
                 model(),
                 [Message.user("Synthetic")],
                 Keyword.put(options(bypass), :max_response_bytes, 1_024)
               )
    end
  end

  for kind <- [:reasoning, :tool_arguments, :http_error] do
    @kind kind
    test "stream raw-body bound covers #{@kind} without retry or successful terminal" do
      bypass = Bypass.open()
      large = String.duplicate("synthetic-private-payload", 400)

      Bypass.expect_once(bypass, fn conn ->
        case @kind do
          :reasoning ->
            sse(conn, [
              frame(%{"reasoning_content" => large}),
              frame(%{"content" => "Hola"}, "stop")
            ])

          :tool_arguments ->
            sse(conn, [
              frame(%{
                "tool_calls" => [
                  %{
                    "index" => 0,
                    "id" => "call-one",
                    "type" => "function",
                    "function" => %{"name" => "search_products", "arguments" => large}
                  }
                ]
              }),
              frame(%{}, "tool_calls")
            ])

          :http_error ->
            json(conn, %{"error" => %{"message" => large}}, 429)
        end
      end)

      {:ok, stream} =
        Model.stream_typed_events(
          model(),
          [Message.user("Synthetic")],
          Keyword.put(options(bypass), :max_response_bytes, 1_024)
        )

      events = Enum.map(stream, & &1.event)

      assert [%Events.Error{error: :output_limit}] =
               Enum.filter(events, &match?(%Events.Error{}, &1))

      refute Enum.any?(events, &match?(%Events.Done{}, &1))
      refute inspect(events) =~ "synthetic-private-payload"
    end
  end
end
