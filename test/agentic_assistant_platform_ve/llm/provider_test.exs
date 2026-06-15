defmodule AgenticAssistantPlatformVe.LLM.ProviderTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  test "message structs validate roles and content" do
    assert {:ok, %Message{role: "user", content: "Hola"}} = Message.new(:user, " Hola ")

    assert {:ok, %Message{role: "tool", content: "Hola"}} =
             Message.new(:tool, "Hola", %{tool_call_id: "call_123"})

    assert {:ok, %Message{role: "assistant", content: ""}} =
             Message.new(:assistant, "", %{
               tool_calls: [%{"id" => "call_123", "function" => %{"name" => "search_products"}}]
             })

    assert {:error, :invalid_role} = Message.new(:developer, "Hola")
    assert {:error, :empty_content} = Message.new(:user, "  ")
  end

  test "request structs require tenant scope, public session id, and LLM messages" do
    scope = scope_fixture()
    message = Message.new!(:user, "Hola")

    assert {:ok, %Request{} = request} =
             Request.new(scope, %{
               session_public_id: "chat_sess_123",
               messages: [message],
               model: "fake:test"
             })

    assert request.tenant_scope == scope
    assert request.session_public_id == "chat_sess_123"
    assert request.messages == [message]

    assert {:error, :invalid_request} =
             Request.new(scope, %{session_public_id: "", messages: [message]})
  end

  test "response and usage structs normalize safe provider metadata" do
    usage = Usage.new(%{input_tokens: 3, output_tokens: 5, estimated_cost_micros: 0})

    assert {:ok, %Response{} = response} =
             Response.new(%{
               content: "Respuesta",
               provider: "fake",
               model: "fake:test",
               usage: usage,
               metadata: %{deterministic: true}
             })

    assert response.usage.input_tokens == 3
    assert response.metadata == %{"deterministic" => true}

    assert {:ok, %Response{} = tool_response} =
             Response.new(%{
               content: "",
               provider: "fake",
               model: "fake:test",
               tool_calls: [%{"id" => "call_123"}]
             })

    assert tool_response.tool_calls == [%{"id" => "call_123"}]
  end

  test "errors are typed and redact obvious tokens from messages" do
    error = Error.timeout("Provider saw Bearer secret123456")

    assert error.type == :timeout
    assert error.retryable
    assert error.message == "Provider saw [TOKEN]"

    refute Error.retryable?(Error.invalid_request("bad"))
  end
end
