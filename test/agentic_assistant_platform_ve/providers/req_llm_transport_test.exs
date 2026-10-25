defmodule AgenticAssistantPlatformVe.Providers.ReqLLMTransportTest do
  use ExUnit.Case, async: false

  import AgenticAssistantPlatformVe.ProviderTransportFixture
  import ExUnit.CaptureLog

  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.ChatModel
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  for provider <- [:openai, :openrouter] do
    @provider provider
    test "#{provider} streams real deltas and exactly one successful terminal event" do
      bypass = Bypass.open()

      Bypass.expect_once(bypass, fn conn ->
        sse(conn, [frame(%{"content" => "Ho"}), frame(%{"content" => "la"}, "stop")])
      end)

      assert {:ok, stream} =
               ChatModel.stream_typed_events(
                 model(@provider),
                 [Message.user("Hi")],
                 options(bypass, @provider)
               )

      events = Enum.map(stream, & &1.event)

      assert [%Events.Token{text: "Ho"}, %Events.Token{text: "la"}] =
               Enum.filter(events, &match?(%Events.Token{}, &1))

      assert [%Events.Done{result: answer}] = Enum.filter(events, &match?(%Events.Done{}, &1))
      assert Message.text(answer) == "Hola"
      refute Enum.any?(events, &match?(%Events.Error{}, &1))
    end

    test "#{provider} never retries rate-limited invoke or stream requests" do
      for mode <- [:invoke, :stream_typed_events] do
        bypass = Bypass.open()

        Bypass.expect_once(bypass, fn conn ->
          json(conn, %{"error" => %{"message" => "synthetic-sensitive-body"}}, 429)
        end)

        case apply(Model, mode, [
               model(@provider),
               [Message.user("Hi")],
               options(bypass, @provider)
             ]) do
          {:ok, stream} when mode == :stream_typed_events ->
            assert [%Events.Error{error: :rate_limited}] = Enum.map(stream, & &1.event)

          result ->
            assert result == {:error, :rate_limited}
        end
      end
    end
  end

  test "truncated and malformed streams fail without a successful terminal result" do
    for frames <- [
          [frame(%{"content" => "partial"})],
          [%{"malformed" => "synthetic-sensitive-body"}],
          [%{"choices" => [nil], "private" => "synthetic-sensitive-body"}]
        ] do
      bypass = Bypass.open()
      Bypass.expect_once(bypass, fn conn -> sse(conn, frames, false) end)

      assert {:ok, stream} =
               Model.stream_typed_events(model(), [Message.user("Hi")], options(bypass))

      events = Enum.map(stream, & &1.event)
      assert [%Events.Error{}] = Enum.filter(events, &match?(%Events.Error{}, &1))
      refute Enum.any?(events, &match?(%Events.Done{}, &1))
      refute inspect(events) =~ "synthetic-sensitive-body"
    end
  end

  test "an expired deadline and cancellation prevent dispatch" do
    for guard <- [
          [deadline: System.monotonic_time(:millisecond) - 1],
          [cancelled?: fn -> true end]
        ] do
      bypass = Bypass.open()
      opts = Keyword.merge(options(bypass), guard)
      assert {:error, reason} = Model.invoke(model(), [Message.user("Hi")], opts)
      assert reason in [:deadline_exceeded, :cancelled]
    end
  end

  test "request exception telemetry excludes raw provider response secrets" do
    bypass = Bypass.open()
    parent = self()
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:req_llm, :request, :exception],
        fn _event, _measurements, metadata, _ ->
          if get_in(metadata, [:server, :port]) == bypass.port,
            do: send(parent, {:provider_exception, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("x-private-debug", "synthetic-private-header")
      |> json(%{"error" => %{"message" => "synthetic-private-error-body"}}, 503)
    end)

    {:ok, stream} =
      Model.stream_typed_events(model(), [Message.user("private-input")], options(bypass))

    assert [%Events.Error{}] = Enum.map(stream, & &1.event)
    assert_receive {:provider_exception, metadata}, 1_000
    refute inspect(metadata) =~ "synthetic-private-"
    refute inspect(metadata) =~ "private-input"
  end

  test "provider failure logs preserve a safe diagnostic without raw bodies" do
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      json(conn, %{"error" => %{"message" => "synthetic-sensitive-body"}}, 503)
    end)

    log =
      capture_log(fn ->
        assert {:ok, stream} =
                 Model.stream_typed_events(
                   model(),
                   [Message.user("private-input")],
                   options(bypass)
                 )

        assert [%Events.Error{}] = Enum.map(stream, & &1.event)
      end)

    refute log =~ "synthetic-sensitive-body"
    refute log =~ "synthetic-api-secret"
    refute log =~ "private-input"
    assert log =~ "Provider library diagnostic; payload omitted"
  end

  test "OAuth uses an explicit token and account with the actual Responses stream shape" do
    bypass = Bypass.open()

    Bypass.expect_once(bypass, "POST", "/v1/codex/responses", fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer synthetic-oauth-secret"]
      assert Plug.Conn.get_req_header(conn, "chatgpt-account-id") == ["synthetic-account"]

      sse(conn, [
        %{
          "type" => "response.created",
          "response" => %{"id" => "fixture-response", "status" => "in_progress", "output" => []}
        },
        %{
          "type" => "response.output_text.delta",
          "item_id" => "message-one",
          "output_index" => 0,
          "content_index" => 0,
          "delta" => "Hola"
        },
        %{
          "type" => "response.completed",
          "response" => %{
            "id" => "fixture-response",
            "status" => "completed",
            "model" => "gpt-4.1-mini",
            "output" => [],
            "usage" => %{"input_tokens" => 12, "output_tokens" => 3, "total_tokens" => 15}
          }
        }
      ])
    end)

    assert {:ok, stream} =
             Model.stream_typed_events(
               model(:openai_codex),
               [Message.user("Hi")],
               options(bypass, :openai_codex)
             )

    events = Enum.map(stream, & &1.event)
    assert [%Events.Token{text: "Hola"}] = Enum.filter(events, &match?(%Events.Token{}, &1))
    assert [%Events.Done{result: answer}] = Enum.filter(events, &match?(%Events.Done{}, &1))
    assert answer.usage_metadata.input_tokens == 12
    assert answer.response_metadata.provider == :openai_codex
  end

  test "split tool arguments retain their ID and malformed arguments cannot become an empty map" do
    for {suffix, valid?} <- [{~s(:"lamp"}), true}, {"broken", false}] do
      bypass = Bypass.open()

      Bypass.expect_once(bypass, fn conn ->
        sse(conn, [
          frame(%{
            "tool_calls" => [
              %{
                "index" => 0,
                "id" => "call-split",
                "type" => "function",
                "function" => %{"name" => "search_products", "arguments" => ~s({"q")}
              }
            ]
          }),
          frame(
            %{"tool_calls" => [%{"index" => 0, "function" => %{"arguments" => suffix}}]},
            "tool_calls"
          )
        ])
      end)

      assert {:ok, stream} =
               Model.stream_typed_events(model(), [Message.user("Search")], options(bypass))

      events = Enum.map(stream, & &1.event)

      if valid? do
        assert [%Events.Done{result: answer}] = Enum.filter(events, &match?(%Events.Done{}, &1))
        assert [%{id: "call-split", args: %{"q" => "lamp"}}] = answer.tool_calls
        for %Events.ToolCallChunk{chunk: chunk} <- events, do: assert(is_binary(chunk.args))
      else
        assert [%Events.Error{error: :invalid_provider_response}] =
                 Enum.filter(events, &match?(%Events.Error{}, &1))

        refute Enum.any?(events, &match?(%Events.Done{}, &1))
      end
    end
  end

  test "cancellation while waiting for a frame suppresses its late text and terminal success" do
    bypass = Bypass.open()
    parent = self()
    cancelled = :atomics.new(1, [])

    Bypass.expect_once(bypass, fn conn ->
      conn =
        conn
        |> Plug.Conn.put_resp_content_type("text/event-stream")
        |> Plug.Conn.send_chunked(200)

      {:ok, conn} =
        Plug.Conn.chunk(conn, "data: " <> Jason.encode!(frame(%{"content" => "first"})) <> "\n\n")

      send(parent, {:stream_handler, self()})

      receive do
        :release ->
          case Plug.Conn.chunk(
                 conn,
                 "data: " <>
                   Jason.encode!(frame(%{"content" => "late"}, "stop")) <> "\n\ndata: [DONE]\n\n"
               ) do
            {:ok, conn} -> conn
            {:error, :closed} -> conn
          end
      after
        2_000 -> conn
      end
    end)

    opts =
      Keyword.merge(options(bypass),
        cancelled?: fn -> :atomics.get(cancelled, 1) == 1 end,
        timeout: 2_000
      )

    task =
      Task.async(fn ->
        {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Hi")], opts)

        Enum.map(stream, fn envelope ->
          if match?(%Events.Token{text: "first"}, envelope.event), do: send(parent, :first_token)
          envelope.event
        end)
      end)

    assert_receive {:stream_handler, handler}, 2_000
    assert_receive :first_token, 2_000
    :atomics.put(cancelled, 1, 1)
    send(handler, :release)
    events = Task.await(task, 3_000)
    assert [%Events.Error{error: :cancelled}] = Enum.filter(events, &match?(%Events.Error{}, &1))
    refute Enum.any?(events, &match?(%Events.Token{text: "late"}, &1))
    refute Enum.any?(events, &match?(%Events.Done{}, &1))
  end
end
