defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.NativeStreamTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ChatModel, ReqLLMClient}
  alias BeamWeaver.Stream.Events

  defmodule Server do
    import Plug.Conn
    def init(opts), do: opts

    def call(conn, opts) do
      {:ok, body, conn} = read_body(conn)
      send(opts[:owner], {:wire_request, body})

      if conn.request_path == "/error/responses" do
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(
          401,
          Jason.encode!(%{error: %{message: "PRIVATE-PROVIDER-BODY", code: "PRIVATE-CODE"}})
        )
      else
        conn = conn |> put_resp_content_type("text/event-stream") |> send_chunked(200)

        frames = [
          %{"type" => "response.output_text.delta", "delta" => "first"},
          %{
            "type" => "response.output_item.added",
            "output_index" => 0,
            "item" => %{
              "type" => "function_call",
              "id" => "fc_1",
              "call_id" => "call_1",
              "name" => "catalog",
              "arguments" => ""
            }
          },
          %{
            "type" => "response.function_call_arguments.delta",
            "output_index" => 0,
            "delta" => "{\"query\":\"hat\"}"
          },
          %{
            "type" => "response.completed",
            "response" => %{
              "id" => "resp_1",
              "status" => "completed",
              "output" => [],
              "usage" => %{"input_tokens" => 3, "output_tokens" => 4, "total_tokens" => 7}
            }
          }
        ]

        Enum.reduce_while(frames, conn, fn frame, conn ->
          Process.sleep(20)

          case chunk(conn, "event: #{frame["type"]}\ndata: #{Jason.encode!(frame)}\n\n") do
            {:ok, conn} -> {:cont, conn}
            {:error, _} -> {:halt, conn}
          end
        end)
      end
    end
  end

  defmodule LocalResponses do
    def init_stream_state(_), do: ReqLLM.Providers.OpenAI.ResponsesAPI.init_stream_state()

    def decode_stream_event(event, model, state),
      do: ReqLLM.Providers.OpenAI.ResponsesAPI.decode_stream_event(event, model, state)

    def attach_stream(model, context, opts, finch),
      do: ReqLLM.Providers.OpenAI.ResponsesAPI.attach_stream(model, context, opts, finch)
  end

  defmodule NativeClient do
    def stream(model, context, options) do
      config = options[:test_events]
      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      opts =
        options
        |> Keyword.drop([:test_owner, :test_events])
        |> Keyword.merge(
          base_url: config[:url],
          req_http_options: [
            retry: false,
            connect_options: [transport_opts: [cacertfile: config[:cert]]]
          ]
        )

      case ReqLLM.Streaming.start_stream(LocalResponses, descriptor, context, opts) do
        {:ok, response} ->
          send(options[:test_owner], {:metadata_handle, response.metadata_handle})

          events =
            response
            |> ReqLLM.StreamResponse.events()
            |> Stream.map(fn event ->
              send(options[:test_owner], {:native_event, event})
              event
            end)

          {:ok, events, fn -> ReqLLM.StreamResponse.close(response) end}

        error ->
          error
      end
    end
  end

  setup do
    tls = AgenticAssistantPlatformVe.AgentRuntime.NativeTLS.certificate!()
    on_exit(fn -> File.rm_rf!(tls.directory) end)

    server =
      start_supervised!(
        {Bandit,
         plug: {Server, owner: self()},
         scheme: :https,
         ip: {127, 0, 0, 1},
         port: 0,
         certfile: tls.cert,
         keyfile: tls.key,
         startup_log: false,
         thousand_island_options: [num_acceptors: 2]}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    %{
      cert: tls.ca,
      url: "https://localhost:#{port}/v1",
      error_url: "https://localhost:#{port}/error"
    }
  end

  test "real TLS, Finch, SSE decoder and typed bridge preserve streamed tools and terminal usage",
       ctx do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "fixture",
        auth: {:oauth, "PRIVATE"},
        client: NativeClient
      )

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [BeamWeaver.Core.Message.user("safe")],
        test_owner: self(),
        test_events: [url: ctx.url, cert: ctx.cert]
      )

    result = Enum.to_list(stream)
    assert Enum.any?(result, &match?(%{event: %Events.Token{text: "first"}}, &1))

    assert Enum.any?(
             result,
             &match?(
               %{
                 event: %Events.ToolCallChunk{chunk: %{id: "call_1", args: "{\"query\":\"hat\"}"}}
               },
               &1
             )
           )

    assert Enum.any?(
             result,
             &match?(
               %{
                 event: %Events.Done{
                   result: %{tool_calls: [%{id: "call_1", args: %{"query" => "hat"}}]}
                 }
               },
               &1
             )
           )

    assert_receive {:wire_request, body}
    assert Jason.decode!(body)["input"] != []
    assert_received {:metadata_handle, handle}
    refute Process.alive?(handle)
  end

  test "early halt closes native metadata and transport; untrusted certificates fail", ctx do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "fixture",
        auth: {:oauth, "PRIVATE"},
        client: NativeClient
      )

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [],
        test_owner: self(),
        test_events: [url: ctx.url, cert: ctx.cert]
      )

    assert [%{event: %Events.Token{text: "first"}}] = Enum.take(stream, 1)
    assert_received {:metadata_handle, handle}
    refute Process.alive?(handle)
    assert {:error, _} = Req.get(ctx.url, retry: false)
  end

  test "actual non-2xx transport returns bounded errors and logs no private body", ctx do
    log =
      capture_log(fn ->
        {:ok, model} =
          ChatModel.new(
            provider: :openai,
            model: "fixture",
            auth: {:oauth, "PRIVATE"},
            client: NativeClient
          )

        assert {:error, reason} =
                 ChatModel.invoke(model, [],
                   test_owner: self(),
                   test_events: [url: ctx.error_url, cert: ctx.cert]
                 )

        assert reason in [:provider_incomplete, :provider_stream_error, :provider_unavailable]
      end)

    refute log =~ "PRIVATE"
  end
end
