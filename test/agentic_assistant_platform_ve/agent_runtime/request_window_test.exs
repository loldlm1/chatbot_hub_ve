defmodule AgenticAssistantPlatformVe.AgentRuntime.RequestWindowTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.RequestWindow
  alias BeamWeaver.Agent.ModelRequest
  alias BeamWeaver.Core.Message

  test "old transcript is dropped before protected memory and current user; durable state is unchanged" do
    memory = Message.system("Accepted scoped fact", metadata: %{native_memory: true})
    user = Message.user("Where are the red shoes?")

    messages = [
      memory,
      Message.user(String.duplicate("old", 3_000)),
      Message.assistant("old answer"),
      user
    ]

    request =
      ModelRequest.new(
        messages: messages,
        system_prompt: "Immutable instructions",
        state: %{messages: messages}
      )

    assert {:ok, edited} = RequestWindow.fit(request)
    assert edited.messages == [memory, user]
    assert edited.system_message == request.system_message
    assert request.state.messages == messages
    assert edited.state == request.state
  end

  test "catalog compaction preserves exact references, false, zero, null and call pairing" do
    reference = Ecto.UUID.generate()

    product = %{
      "reference" => reference,
      "price" => "0.00",
      "reference_price" => nil,
      "in_stock" => false,
      "description_excerpt" => String.duplicate("verbose", 2_000)
    }

    user = Message.user("Find shoes")

    call =
      Message.assistant("",
        tool_calls: [%{id: "call1", name: "catalog_search", args: %{"query" => "shoes"}}]
      )

    tool = Message.tool(Jason.encode!(%{"products" => [product]}), tool_call_id: "call1")
    request = ModelRequest.new(messages: [user, call, tool], system_prompt: "Instructions")
    assert {:ok, edited} = RequestWindow.fit(request)
    assert [^user, ^call, compacted] = edited.messages
    assert compacted.tool_call_id == "call1"

    assert %{
             "products" => [
               %{
                 "reference" => ^reference,
                 "price" => "0.00",
                 "reference_price" => nil,
                 "in_stock" => false
               }
             ]
           } = Jason.decode!(Message.text(compacted))

    assert request.messages == [user, call, tool]
  end

  test "oversized protected Unicode or JSON-escaped input stops before handler dispatch" do
    for input <- [String.duplicate("界", 3_000), String.duplicate("\"", 4_000)] do
      request = ModelRequest.new(messages: [Message.user(input)], system_prompt: "Instructions")

      handler = fn _ ->
        send(self(), :dispatched)
        {:ok, :unexpected}
      end

      assert {:error, :input_limit} = RequestWindow.wrap_model_call(nil, request, handler)
      refute_received :dispatched
    end
  end
end
