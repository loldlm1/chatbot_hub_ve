defmodule AgenticAssistantPlatformVe.Providers.ModelTest do
  use ExUnit.Case, async: false

  import AgenticAssistantPlatformVe.ProviderTransportFixture

  alias AgenticAssistantPlatformVe.Providers.Model
  alias BeamWeaver.Core.ChatModel
  alias BeamWeaver.Core.Message

  test "the native model preserves roles, tool identities and usage through ReqLLM" do
    bypass = Bypass.open()
    parent = self()

    Bypass.expect_once(bypass, "POST", "/v1/chat/completions", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(parent, {:request, Jason.decode!(body)})
      json(conn, completion())
    end)

    messages = [
      Message.system("Trusted instructions"),
      Message.user("Search"),
      Message.assistant("",
        tool_calls: [%{id: "call-one", name: "search_products", args: %{"q" => "lamp"}}]
      ),
      Message.tool("A lamp", tool_call_id: "call-one", name: "search_products")
    ]

    assert {:ok, answer} = ChatModel.invoke(model(), messages, options(bypass))
    assert answer.role == :assistant
    assert Message.text(answer) == "Hola"
    assert answer.usage_metadata.input_tokens == 12
    assert answer.usage_metadata.output_tokens == 3
    assert answer.response_metadata.finish_reason == :stop

    assert_receive {:request, %{"messages" => sent}}
    assert Enum.map(sent, & &1["role"]) == ["system", "user", "assistant", "tool"]
    assert get_in(Enum.at(sent, 2), ["tool_calls", Access.at(0), "id"]) == "call-one"
    assert Enum.at(sent, 3)["tool_call_id"] == "call-one"
    refute inspect(model()) =~ "synthetic-api-secret"
  end

  test "returned tool arguments are decoded strictly with their original IDs" do
    bypass = Bypass.open()

    calls = [
      %{
        "id" => "call-two",
        "type" => "function",
        "function" => %{"name" => "search_products", "arguments" => ~s({"q":"lamp"})}
      }
    ]

    Bypass.expect_once(bypass, fn conn -> json(conn, completion(nil, calls)) end)

    assert {:ok, answer} = Model.invoke(model(), [Message.user("Search")], options(bypass))

    assert [%{id: "call-two", name: "search_products", args: %{"q" => "lamp"}}] =
             answer.tool_calls
  end

  test "a missing connection resolver cannot fall back to process environment credentials" do
    assert {:error, :provider_unavailable} =
             Model.invoke(model(:openrouter), [Message.user("Hi")], [])
  end

  test "a resolver cannot return another tenant's connection" do
    resolver = fn _ ->
      {:ok,
       %{tenant_id: 99, id: 22, provider: :openai, auth_mode: :api_key, api_key: "foreign-secret"}}
    end

    assert {:error, :forbidden} =
             Model.invoke(model(), [Message.user("Hi")], resolve_connection: resolver)
  end

  test "the facade rejects raw tracing before credentials or messages reach an exporter" do
    assert {:error, :unsafe_trace} =
             ChatModel.invoke(model(), [Message.user("private prompt")],
               trace: true,
               exporter: BeamWeaver.Tracing.Exporters.Noop
             )
  end
end
