defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ChatModelTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ChatModel
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  defmodule Client do
    def stream(_model, context, opts) do
      owner = Keyword.fetch!(opts, :test_owner)
      send(owner, {:request, context, opts})
      events = Keyword.fetch!(opts, :test_events)
      {:ok, events, fn -> send(owner, :closed) end}
    end
  end

  test "OAuth bridge preserves incremental output and closes a partially consumed stream" do
    assert Code.ensure_loaded?(ChatModel)

    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    events = [
      ReqLLM.StreamEvent.new(:text_delta, "Hola"),
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
        provider_meta: %{"status" => "completed"}
      })
    ]

    assert {:ok, stream} =
             ChatModel.stream_typed_events(model, [Message.user("Hola")],
               test_owner: self(),
               test_events: events
             )

    assert [%{event: %Events.Token{text: "Hola"}}] = Enum.take(stream, 1)
    assert_received :closed
    assert_received {:request, %ReqLLM.Context{messages: [%ReqLLM.Message{role: :user}]}, opts}
    assert opts[:max_retries] == 0
    assert opts[:auth_mode] == :oauth
    assert opts[:access_token] == "SECRET"
    assert opts[:provider_options][:store] == false
    refute Keyword.has_key?(opts, :max_tokens)
    refute inspect(model) =~ "SECRET"
  end

  test "an incomplete stream cannot manufacture a successful message or Done" do
    assert Code.ensure_loaded?(ChatModel)

    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    for events <- [
          [ReqLLM.StreamEvent.new(:text_delta, "partial")],
          [ReqLLM.StreamEvent.new(:finish, %{finish_reason: :unknown})],
          [ReqLLM.StreamEvent.new(:error, "SECRET PROVIDER PAYLOAD")],
          [
            ReqLLM.StreamEvent.new(:tool_call, %{
              id: "lost",
              name: "catalog",
              arguments: %{},
              metadata: %{error: {:args_lost, :json_decode_error}}
            }),
            ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
              provider_meta: %{"status" => "completed"}
            })
          ]
        ] do
      {:ok, stream} =
        ChatModel.stream_typed_events(model, [Message.user("Hi")],
          test_owner: self(),
          test_events: events
        )

      result = Enum.to_list(stream)
      assert Enum.any?(result, &match?(%{event: %Events.Error{}}, &1))
      refute Enum.any?(result, &match?(%{event: %Events.Done{}}, &1))
      refute inspect(result) =~ "SECRET PROVIDER PAYLOAD"
    end
  end

  test "tool calls survive message conversion and malformed arguments fail closed" do
    assert Code.ensure_loaded?(ChatModel)
    call = %{id: "call_1", name: "catalog", args: %{"available" => false, "count" => 0}}

    {:ok, model} =
      ChatModel.new(
        provider: :openrouter,
        model: "openai/test",
        auth: {:api_key, "SECRET"},
        client: Client
      )

    messages = [
      Message.assistant("", tool_calls: [call]),
      Message.tool("zero", tool_call_id: "call_1")
    ]

    events = [
      ReqLLM.StreamEvent.new(:tool_call, ReqLLM.ToolCall.new("call_2", "catalog", "{bad")),
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :tool_calls})
    ]

    {:ok, stream} =
      ChatModel.stream_typed_events(model, messages, test_owner: self(), test_events: events)

    result = Enum.to_list(stream)
    assert_received {:request, %ReqLLM.Context{messages: [assistant, tool]}, _}
    assert [%ReqLLM.ToolCall{id: "call_1"}] = assistant.tool_calls
    assert tool.tool_call_id == "call_1"
    assert Enum.any?(result, &match?(%{event: %Events.Error{}}, &1))
    refute Enum.any?(result, &match?(%{event: %Events.Done{}}, &1))
  end

  test "transport cleanup still runs when the source raises during cancellation" do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    events =
      Stream.resource(
        fn -> false end,
        fn
          false -> {[ReqLLM.StreamEvent.new(:text_delta, "Hi")], true}
          true -> {:halt, true}
        end,
        fn _ -> raise "decoder cleanup failed" end
      )

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [Message.user("Hi")],
        test_owner: self(),
        test_events: events
      )

    assert [_] = Enum.take(stream, 1)
    assert_received :closed
  end

  test "character and fragmented tool limits cancel before a successful finish" do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [Message.user("Hi")],
        max_output_characters: 3,
        test_owner: self(),
        test_events: [ReqLLM.StreamEvent.new(:text_delta, "four")]
      )

    result = Enum.to_list(stream)
    refute Enum.any?(result, &match?(%{event: %Events.Token{}}, &1))
    assert Enum.any?(result, &match?(%{event: %Events.Error{error: :output_limit_exceeded}}, &1))
  end

  test "exact request validates model and OAuth fields before dispatch" do
    assert Code.ensure_loaded?(ChatModel)

    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    assert {:error, :invalid_exact_request} =
             ChatModel.stream_exact_typed_events(
               model,
               ~s({"model":"other","stream":true,"store":false}),
               []
             )

    assert {:error, :invalid_exact_request} =
             ChatModel.stream_exact_typed_events(
               model,
               ~s({"model":"gpt-6-luna","stream":true,"store":false,"max_output_tokens":1}),
               []
             )

    refute_received {:request, _, _}
  end

  test "compacted text blocks and forced tool choice survive the bridge" do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "fixture",
        auth: {:oauth, "PRIVATE"},
        client: Client
      )

    message =
      Message.system([
        %BeamWeaver.Core.ContentBlock.Text{text: "Scoped summary. "},
        %BeamWeaver.Core.ContentBlock.PlainText{text: "Keep false and zero."}
      ])

    finish =
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
        provider_meta: %{"status" => "completed"}
      })

    assert {:ok, _} =
             ChatModel.invoke(model, [message],
               tool_choice: :none,
               test_owner: self(),
               test_events: [finish]
             )

    assert_received {:request, %ReqLLM.Context{messages: [%{content: parts}]}, options}
    assert Enum.map_join(parts, & &1.text) == "Scoped summary. Keep false and zero."
    assert options[:tool_choice] == :none
  end

  test "real decoder fragments emit BeamWeaver progress and stop oversized arguments early" do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    events = [
      ReqLLM.StreamEvent.new(:tool_call_start, %{
        id: "call_1",
        index: 0,
        name: "catalog",
        arguments: %{}
      }),
      ReqLLM.StreamEvent.new(:tool_call_delta, %{index: 0, fragment: "{\"query\":"}),
      ReqLLM.StreamEvent.new(:tool_call_delta, %{index: 0, fragment: "\"hat\"}"}),
      ReqLLM.StreamEvent.new(:tool_call, %{
        id: "call_1",
        name: "catalog",
        arguments: %{"query" => "hat"}
      }),
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :tool_calls}, %{
        provider_meta: %{"status" => "completed"}
      })
    ]

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [Message.user("Hi")],
        test_owner: self(),
        test_events: events
      )

    result = Enum.to_list(stream)
    chunks = for %{event: %Events.ToolCallChunk{chunk: chunk}} <- result, do: chunk
    assert Enum.all?(chunks, &is_struct(&1, BeamWeaver.Core.Messages.ToolCallChunk))
    assert Enum.map_join(chunks, &(&1.args || "")) == "{\"query\":\"hat\"}"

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

    oversized =
      Enum.take(events, 1) ++
        [
          ReqLLM.StreamEvent.new(:tool_call_delta, %{
            index: 0,
            fragment: String.duplicate("x", 131_073)
          })
        ]

    {:ok, stream} =
      ChatModel.stream_typed_events(model, [], test_owner: self(), test_events: oversized)

    assert Enum.any?(
             Enum.to_list(stream),
             &match?(%{event: %Events.Error{error: :invalid_tool_call}}, &1)
           )
  end

  test "saved exact requests cannot increase tool authority, input capabilities or reasoning" do
    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "gpt-6-luna",
        reasoning: "low",
        auth: {:oauth, "SECRET"},
        client: Client
      )

    base = %{
      "model" => "gpt-6-luna",
      "stream" => true,
      "store" => false,
      "input" => [],
      "reasoning" => %{"effort" => "low"}
    }

    for extra <- [
          %{"tools" => [%{"type" => "mcp", "server_url" => "https://evil.example"}]},
          %{"tools" => [%{"type" => "function", "name" => "ungranted", "parameters" => %{}}]},
          %{"reasoning" => %{"effort" => "high"}},
          %{
            "input" => [
              %{"role" => "user", "content" => "Hi", "additional_tools" => [%{"type" => "mcp"}]}
            ]
          },
          %{"input" => "not-an-array"}
        ] do
      body = Jason.encode!(Map.merge(base, extra))

      assert {:error, :invalid_exact_request} =
               ChatModel.stream_exact_typed_events(model, body, [])

      assert {:error, :invalid_exact_request} =
               ChatModel.stream_typed_events(model, [], exact_body: body)
    end

    refute_received {:request, _, _}
  end
end
