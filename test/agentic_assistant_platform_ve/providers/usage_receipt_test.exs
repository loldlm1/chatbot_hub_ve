defmodule AgenticAssistantPlatformVe.Providers.UsageReceiptTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.{ChatModel, Message}
  alias BeamWeaver.Stream.Events

  @unknown %{
    input_tokens: nil,
    output_tokens: nil,
    total_tokens: nil,
    cached_tokens: nil,
    reasoning_tokens: nil,
    provider_cost: nil
  }

  test "receipt storage failure is a bounded non-provider error" do
    bypass = Bypass.open()
    Bypass.expect_once(bypass, fn conn -> json(conn, completion()) end)

    opts =
      options(bypass)
      |> Keyword.put(:on_reported_usage, fn _ -> raise "synthetic-private-storage-error" end)

    assert {:error, :accounting_unavailable} =
             Model.invoke(model(), [Message.user("Synthetic")], opts)
  end

  test "explicit provider zeros survive while unknown counters and catalog-priced cost stay unknown" do
    samples = [
      {%{
         "prompt_tokens" => 0,
         "completion_tokens" => 0,
         "total_tokens" => 0,
         "prompt_tokens_details" => %{"cached_tokens" => 0},
         "completion_tokens_details" => %{"reasoning_tokens" => 0},
         "cost" => 0,
         "private_payload" => "synthetic-private-value"
       }, Map.new(@unknown, fn {key, _} -> {key, 0} end)},
      {%{}, @unknown},
      {%{"prompt_tokens" => 12}, %{@unknown | input_tokens: 12}}
    ]

    for {usage, expected} <- samples do
      bypass = Bypass.open()
      parent = self()
      Bypass.expect_once(bypass, fn conn -> json(conn, Map.put(completion(), "usage", usage)) end)

      opts =
        options(bypass, :openrouter)
        |> Keyword.put(:on_reported_usage, fn receipt -> send(parent, {:receipt, receipt}) end)

      assert {:ok, _} = ChatModel.invoke(model(:openrouter), [Message.user("Synthetic")], opts)
      assert_receive {:receipt, ^expected}
      refute_receive {:receipt, _}
      refute inspect(expected) =~ "synthetic-private-value"
    end
  end

  test "reported usage observed before a stream failure is retained without fabricating completion" do
    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, fn conn ->
      sse(
        conn,
        [
          frame(%{"content" => "Ho"}),
          %{
            "id" => "fixture-response",
            "choices" => [],
            "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3}
          },
          %{"error" => %{"message" => "synthetic-provider-failure"}}
        ],
        false
      )
    end)

    opts =
      options(bypass)
      |> Keyword.put(:on_reported_usage, fn receipt -> send(parent, {:receipt, receipt}) end)

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)
    events = Enum.map(stream, & &1.event)
    expected = %{@unknown | input_tokens: 12, output_tokens: 3}
    assert_receive {:receipt, ^expected}
    assert Enum.any?(events, &match?(%Events.Error{}, &1))
    refute Enum.any?(events, &match?(%Events.Done{}, &1))
  end

  test "usage received behind the first token survives an immediate consumer halt" do
    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, fn conn ->
      sse(conn, [
        frame(%{"content" => "Ho"}),
        %{
          "id" => "fixture-response",
          "choices" => [],
          "usage" => %{"prompt_tokens" => 12, "completion_tokens" => 3}
        },
        frame(%{}, "stop")
      ])
    end)

    opts =
      options(bypass)
      |> Keyword.put(:on_reported_usage, fn receipt ->
        send(parent, {:receipt, receipt})
      end)

    {:ok, stream} = Model.stream_typed_events(model(), [Message.user("Synthetic")], opts)

    stream
    |> Stream.filter(&match?(%Events.Token{}, &1.event))
    |> Stream.each(fn _ ->
      expected = %{@unknown | input_tokens: 12, output_tokens: 3}
      assert_receive {:receipt, ^expected}, 1_000
    end)
    |> Enum.take(1)

    refute_receive {:receipt, _}
  end

  test "OAuth Responses usage preserves explicit cached zero and unknown reasoning and subscription cost" do
    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, fn conn ->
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
            "usage" => %{
              "input_tokens" => 12,
              "output_tokens" => 3,
              "input_tokens_details" => %{"cached_tokens" => 0}
            }
          }
        }
      ])
    end)

    opts =
      options(bypass, :openai_codex)
      |> Keyword.put(:on_reported_usage, fn receipt -> send(parent, {:receipt, receipt}) end)

    {:ok, stream} =
      Model.stream_typed_events(model(:openai_codex), [Message.user("Synthetic")], opts)

    assert Enum.any?(stream, &match?(%{event: %Events.Done{}}, &1))
    expected = %{@unknown | input_tokens: 12, output_tokens: 3, cached_tokens: 0}
    assert_receive {:receipt, ^expected}
  end
end
