defmodule AgenticAssistantPlatformVe.Assistant.PolicyTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.{ExecutionGuard, Policy}
  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Agent.{ModelRequest, ModelResponse, ToolCallRequest}
  alias BeamWeaver.Core.{Error, Message}
  alias BeamWeaver.Core.Messages.ToolCall

  setup do
    scope = scope_fixture()

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: Ecto.UUID.generate(),
      provider: :openai,
      model: "fixture"
    }

    {:ok, guard} = ExecutionGuard.open(scope, [model])
    on_exit(fn -> ExecutionGuard.close(guard) end)
    %{scope: scope, guard: guard}
  end

  test "the whole batch is validated before a round or any sibling tool can start", ctx do
    good = call("call_good")

    invalid = [
      %{good | id: nil},
      %{good | id: "unsafe/id"},
      %{good | id: String.duplicate("x", 65)},
      %{good | name: "checkout"},
      %{good | args: %{"query" => "zapatos", "url" => "https://untrusted.example"}}
    ]

    batches = Enum.map(invalid, &[good, &1]) ++ [[good, good]]

    for batch <- batches do
      handler = fn _ ->
        {:ok,
         %ModelResponse{messages: [%Message{role: :assistant, content: "", tool_calls: batch}]}}
      end

      assert {:error, %Error{type: :invalid_tool_call}} =
               Policy.wrap_model_call(policy(ctx), %ModelRequest{}, handler)

      assert ExecutionGuard.snapshot(ctx.guard).tool_rounds == 0
    end
  end

  test "four tool rounds are authoritative and the fifth batch fails before routing", ctx do
    handler = fn _ ->
      {:ok,
       %ModelResponse{
         messages: [%Message{role: :assistant, content: "", tool_calls: [call("call_good")]}]
       }}
    end

    for _ <- 1..4,
        do: assert({:ok, _} = Policy.wrap_model_call(policy(ctx), %ModelRequest{}, handler))

    assert {:error, %Error{type: :tool_round_limit}} =
             Policy.wrap_model_call(policy(ctx), %ModelRequest{}, handler)

    assert ExecutionGuard.snapshot(ctx.guard).tool_rounds == 4
  end

  test "cancelled scope cannot enter a model handler and tool result policy cannot be softened into another tool round",
       ctx do
    request = %ToolCallRequest{tool_call: call("call_good")}
    oversized = %Message{role: :tool, content: String.duplicate("x", 16_385)}

    assert {:beam_weaver_graph_error, %Error{type: :output_limit}} =
             catch_throw(Policy.wrap_tool_call(policy(ctx), request, fn _ -> oversized end))

    ExecutionGuard.cancel(ctx.guard)

    assert {:error, %Error{type: :cancelled}} =
             Policy.wrap_model_call(policy(ctx), %ModelRequest{}, fn _ ->
               flunk("model entered after cancellation")
             end)
  end

  defp policy(ctx), do: struct!(Policy, scope: ctx.scope, guard: ctx.guard)
  defp call(id), do: %ToolCall{id: id, name: "search_products", args: %{"query" => "zapatos"}}
end
