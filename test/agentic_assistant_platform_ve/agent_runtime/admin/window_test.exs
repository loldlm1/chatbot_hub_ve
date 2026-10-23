defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.WindowTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Window
  alias BeamWeaver.Agent.ModelRequest
  alias BeamWeaver.Core.Message

  test "fits older complete exchanges while retaining latest user, exact tool pair and authoritative state" do
    old_call =
      Message.assistant("",
        tool_calls: [%{id: "old", name: "get_resource", args: %{"id" => "prod_old"}}]
      )

    old_result = Message.tool(String.duplicate("old facts ", 3000), tool_call_id: "old")
    current_user = Message.user("Keep the exact new task")

    call =
      Message.assistant("",
        tool_calls: [
          %{
            id: "current",
            name: "get_resource",
            args: %{"resource" => "products", "id" => "prod_current"}
          }
        ]
      )

    result = Message.tool("Current verified zero and false", tool_call_id: "current")

    state = %{
      approval_digest: "authoritative-digest",
      messages: [old_call, old_result, current_user, call, result]
    }

    request = %ModelRequest{
      system_message: Message.system("Server policy"),
      state: state,
      messages: [
        Message.user(String.duplicate("old user ", 2000)),
        old_call,
        old_result,
        current_user,
        call,
        result
      ]
    }

    assert {:ok, fitted} = Window.wrap_model_call(nil, request, fn fitted -> {:ok, fitted} end)
    assert fitted.state == state
    assert current_user in fitted.messages
    assert call in fitted.messages and result in fitted.messages
    refute old_call in fitted.messages
    refute old_result in fitted.messages
    assert ModelRequest.system_prompt(fitted) =~ "omitted"
  end

  test "an oversized current user request returns bounded unavailable without calling the model" do
    request = %ModelRequest{messages: [Message.user(String.duplicate("x", 30_000))]}

    assert {:error, :input_limit} =
             Window.wrap_model_call(nil, request, fn _ ->
               flunk("oversized request dispatched")
             end)
  end
end
