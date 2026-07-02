defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolCallTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolCall

  test "normalizes provider-native function calls without exposing argument values" do
    assert {:ok, call} =
             ToolCall.normalize(%{
               "type" => "function_call",
               "function" => %{
                 "name" => "search_catalog",
                 "arguments" => ~s({"query":"zapatos","limit":1})
               }
             })

    assert call.name == "search_catalog"
    assert call.arguments == %{"query" => "zapatos", "limit" => 1}
    assert call.argument_field_names == ["limit", "query"]
    assert byte_size(call.argument_hash) == 64

    projection = ToolCall.safe_projection(call)
    assert projection["tool_name"] == "search_catalog"
    refute inspect(projection) =~ "zapatos"
  end

  test "normalizes internal tool selection maps" do
    assert {:ok, call} =
             ToolCall.normalize(%{
               tool: "search_products",
               arguments: %{query: "camisa", limit: 2}
             })

    assert call.name == "search_products"
    assert call.arguments == %{"query" => "camisa", "limit" => 2}
  end

  test "rejects malformed calls and invalid JSON without echoing arguments" do
    assert {:error, issue} =
             ToolCall.normalize(%{
               "function" => %{
                 "name" => "search_catalog",
                 "arguments" => ~s({"query":"private")
               }
             })

    assert issue.code == "invalid_json"
    refute inspect(issue) =~ "private"

    assert {:error, issue} = ToolCall.normalize(%{"arguments" => %{}})
    assert issue.code == "unauthorized_tool_call"
  end
end
