defmodule AgenticAssistantPlatformVe.Providers.UsageBoundaryTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message

  test "lost-argument telemetry omits untrusted tool names and IDs" do
    bypass = Bypass.open()
    owner = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:req_llm, :tool_call_args_lost],
        fn _, _, metadata, _ -> send(owner, {:lost_args, metadata}) end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    Bypass.expect_once(bypass, fn conn ->
      sse(conn, [
        frame(%{
          "tool_calls" => [
            %{
              "index" => 0,
              "id" => "synthetic-private-id",
              "type" => "function",
              "function" => %{"name" => "synthetic-private-name", "arguments" => "{"}
            }
          ]
        }),
        frame(
          %{"tool_calls" => [%{"index" => 0, "function" => %{"arguments" => "broken"}}]},
          "tool_calls"
        )
      ])
    end)

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Hi")], options(bypass))

    assert [%{event: %BeamWeaver.Stream.Events.Error{}}] =
             Enum.filter(stream, &match?(%{event: %BeamWeaver.Stream.Events.Error{}}, &1))

    assert_receive {:lost_args, metadata}
    refute inspect(metadata) =~ "synthetic-private-"
    assert metadata.reason in [:json_decode_error, :missing_fragments]
  end

  for mode <- [:invoke, :stream_typed_events] do
    @mode mode
    test "#{mode} telemetry retains counters without provider detail payloads" do
      bypass = Bypass.open()
      owner = self()
      handler = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach_many(
          handler,
          [[:req_llm, :request, :stop], [:req_llm, :token_usage]],
          fn event, measurements, metadata, _ ->
            send(owner, {:usage_event, event, measurements, metadata})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler) end)

      poisoned = %{
        "prompt_tokens" => 12,
        "completion_tokens" => 3,
        "total_tokens" => 15,
        "input_tokens_details" => %{"private_debug" => "synthetic-private-input"},
        "output_tokens_details" => %{
          "private_debug" => "synthetic-private-output",
          "reasoning_tokens" => "synthetic-private-counter"
        }
      }

      Bypass.expect_once(bypass, fn conn ->
        if @mode == :invoke do
          json(conn, Map.put(completion(), "usage", poisoned))
        else
          sse(conn, [Map.put(frame(%{"content" => "Hola"}, "stop"), "usage", poisoned)])
        end
      end)

      assert {:ok, result} = apply(Model, @mode, [model(), [Message.user("Hi")], options(bypass)])
      if @mode == :stream_typed_events, do: Enum.to_list(result)
      port = bypass.port

      assert_receive {:usage_event, [:req_llm, :request, :stop], measurements,
                      %{server: %{port: ^port}} = metadata},
                     1_000

      usage = metadata.usage[:tokens] || metadata.usage
      assert usage.input_tokens == 12
      assert usage.output_tokens == 3
      assert metadata.http_status == 200
      refute inspect({measurements, metadata}) =~ "synthetic-private-"
      request_id = metadata.request_id

      assert_receive {:usage_event, [:req_llm, :token_usage], token_measurements,
                      %{request_id: ^request_id} = token_metadata},
                     1_000

      refute inspect({token_measurements, token_metadata}) =~ "synthetic-private-"
    end
  end
end
