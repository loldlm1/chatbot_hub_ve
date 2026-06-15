defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.StreamParserTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.StreamParser
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.StreamEvent

  test "ignores comments, parses deltas, and emits final usage" do
    request = request_fixture()
    parser = StreamParser.new(request)

    chunk = """
    : OPENROUTER PROCESSING

    data: {"id":"gen_1","model":"openai/gpt-oss-120b","choices":[{"delta":{"content":"Hola "}}]}

    data: {"id":"gen_1","model":"openai/gpt-oss-120b","choices":[{"delta":{"content":"mundo"}}],"usage":{"prompt_tokens":10,"completion_tokens":2,"total_tokens":12,"cost":"0.000012","prompt_tokens_details":{"cached_tokens":3},"completion_tokens_details":{"reasoning_tokens":4}}}

    data: [DONE]

    """

    assert {events, parser} = StreamParser.parse(parser, chunk)
    assert Enum.map(events, & &1.type) == [:started, :delta, :delta, :completed]
    assert Enum.map(Enum.filter(events, &(&1.type == :delta)), & &1.content) == ["Hola ", "mundo"]

    assert %StreamEvent{type: :completed, response: response} = List.last(events)
    assert response.content == "Hola mundo"
    assert response.usage.input_tokens == 10
    assert response.usage.output_tokens == 2
    assert response.usage.provider_actual_cost_micros == 12
    assert response.usage.metadata["usage_source"] == "openrouter_response"
    assert response.usage.metadata["provider_usage_total_tokens"] == 12
    assert response.usage.metadata["provider_usage_cost"] == "0.000012"
    assert response.usage.metadata["cached_tokens"] == 3
    assert response.usage.metadata["reasoning_tokens"] == 4
    assert response.metadata["provider_correlation"]["generation_id"] == "gen_1"
    assert parser.done?
  end

  test "parses mid-stream errors safely" do
    parser = StreamParser.new(request_fixture())

    assert {[event], parser} =
             StreamParser.parse(
               parser,
               ~s(data: {"error":{"code":"server_error","message":"Provider disconnected"},"choices":[{"finish_reason":"error"}]}\n\n)
             )

    assert event.type == :failed
    assert event.error.type == :provider_unavailable
    assert event.error.message == "Provider disconnected"
    assert parser.failed?
  end

  test "removes tool arguments from streamed tool progress metadata" do
    parser = StreamParser.new(request_fixture())

    chunk =
      ~s(data: {"choices":[{"delta":{"tool_calls":[{"id":"call_1","type":"function","function":{"name":"search_products","arguments":"{\\"query\\":\\"martillo\\"}"}}]}}]}\n\n)

    assert {events, _parser} = StreamParser.parse(parser, chunk)
    assert Enum.map(events, & &1.type) == [:started, :tool_call_delta]

    assert %{
             "tool_calls" => [
               %{
                 "id" => "call_1",
                 "type" => "function",
                 "function" => %{"name" => "search_products"}
               }
             ]
           } = List.last(events).metadata
  end

  test "buffers structured output deltas until the final response is complete" do
    request =
      Request.new!(scope_fixture(), %{
        session_public_id: "chat_sess_public",
        model: "openai/gpt-oss-120b",
        messages: [Message.new!(:user, "Hola")],
        metadata: %{"response_format" => %{"type" => "json_schema"}}
      })

    parser = StreamParser.new(request)

    chunk = """
    data: {"choices":[{"delta":{"content":"{\\"answer_text\\":\\"Hola\\",\\"card_mode\\":\\"none\\",\\"selected_products\\":[]}"}}]}

    data: [DONE]

    """

    assert {events, _parser} = StreamParser.parse(parser, chunk)
    assert Enum.map(events, & &1.type) == [:started, :completed]
    assert List.last(events).response.content =~ "\"answer_text\":\"Hola\""
  end

  defp request_fixture do
    Request.new!(scope_fixture(), %{
      session_public_id: "chat_sess_public",
      model: "openai/gpt-oss-120b",
      messages: [Message.new!(:user, "Hola")]
    })
  end
end
