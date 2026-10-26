defmodule AgenticAssistantPlatformVe.Providers.ActualModelReceiptTest do
  use ExUnit.Case, async: false
  import AgenticAssistantPlatformVe.ProviderTransportFixture
  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  test "OAuth buffered Responses retains explicit creation model when completion omits it" do
    bypass = Bypass.open()
    owner = self()
    Bypass.expect_once(bypass, fn conn -> sse(conn, oauth_frames("gpt-6.1-sol-reported")) end)

    opts =
      options(bypass, :openai_codex)
      |> Keyword.put(:on_reported_model, &send(owner, {:actual_model, &1}))

    assert {:ok, _} = Model.invoke(model(:openai_codex), [Message.user("Synthetic")], opts)
    assert_receive {:actual_model, "gpt-6.1-sol-reported"}
  end

  test "OAuth actual model is observed before immediate consumer halt without invented counters" do
    bypass = Bypass.open()
    owner = self()
    Bypass.expect_once(bypass, fn conn -> sse(conn, oauth_frames("gpt-6.1-sol-reported")) end)

    opts =
      options(bypass, :openai_codex)
      |> Keyword.put(:on_reported_model, &send(owner, {:actual_model, &1}))
      |> Keyword.put(:on_reported_usage, &send(owner, {:usage, &1}))

    {:ok, stream} =
      Model.stream_typed_events(model(:openai_codex), [Message.user("Synthetic")], opts)

    assert [_] = stream |> Stream.filter(&match?(%Events.Token{}, &1.event)) |> Enum.take(1)
    assert_receive {:actual_model, "gpt-6.1-sol-reported"}
    refute_receive {:usage, _}
  end

  test "missing and invalid provider model never borrow the selected model" do
    for actual <- [nil, "sk-synthetic-private", String.duplicate("a", 161)] do
      bypass = Bypass.open()
      owner = self()
      Bypass.expect_once(bypass, fn conn -> sse(conn, oauth_frames(actual)) end)

      opts =
        options(bypass, :openai_codex)
        |> Keyword.put(:on_reported_model, &send(owner, {:unexpected_model, &1}))

      assert {:ok, _} = Model.invoke(model(:openai_codex), [Message.user("Synthetic")], opts)
      refute_receive {:unexpected_model, _}
    end
  end

  test "actual-model receipt storage failure suppresses tokens and completion" do
    bypass = Bypass.open()
    Bypass.expect_once(bypass, fn conn -> sse(conn, oauth_frames("gpt-6.1-sol-reported")) end)

    opts =
      options(bypass, :openai_codex)
      |> Keyword.put(:on_reported_model, fn _ -> {:error, :storage_unavailable} end)

    {:ok, stream} =
      Model.stream_typed_events(model(:openai_codex), [Message.user("Synthetic")], opts)

    events = Enum.map(stream, & &1.event)

    assert [%Events.Error{error: :accounting_unavailable}] =
             Enum.filter(events, &match?(%Events.Error{}, &1))

    refute Enum.any?(events, &(match?(%Events.Token{}, &1) or match?(%Events.Done{}, &1)))
  end

  defp oauth_frames(actual) do
    response = %{"id" => "fixture-response", "status" => "in_progress", "output" => []}
    response = if actual, do: Map.put(response, "model", actual), else: response

    [
      %{"type" => "response.created", "response" => response},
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
          "output" => [
            %{
              "id" => "message-one",
              "type" => "message",
              "role" => "assistant",
              "status" => "completed",
              "content" => [%{"type" => "output_text", "text" => "Hola", "annotations" => []}]
            }
          ]
        }
      }
    ]
  end
end
