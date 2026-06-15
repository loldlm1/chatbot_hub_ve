defmodule AgenticAssistantPlatformVe.LLM.AttemptIOAuditsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudit
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  test "captures request, response, and terminal attempt outcome with tenant scoping" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "answer"}
      })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_request(scope, attempt, %{
               "messages" => [%{"role" => "user", "content" => "ana@example.com"}],
               "api_key" => "sk-secret"
             })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_response(
               scope,
               attempt,
               %{
                 "id" => "gen_123",
                 "model" => "openai/gpt-oss-120b",
                 "choices" => [
                   %{"finish_reason" => "stop", "message" => %{"content" => "Hola"}}
                 ],
                 "provider_responses" => [
                   %{
                     "provider_name" => "novita/fp4",
                     "endpoint_id" => "endpoint-1",
                     "model_permaslug" => "openai/gpt-oss-120b",
                     "status" => 200
                   }
                 ]
               },
               provider_http_status: 200
             )

    {:ok, %{message: assistant_message}} =
      Chat.append_assistant_message(scope, session, "Hola", metadata: %{provider: "openrouter"})

    response = %Response{
      content: "Hola",
      provider: "openrouter",
      model: "openai/gpt-oss-120b",
      latency_ms: 123,
      usage: Usage.new(%{input_tokens: 11, output_tokens: 4, estimated_cost_micros: 15}),
      metadata: %{"finish_reason" => "stop"}
    }

    assert {:ok, _attempt} = Attempts.mark_succeeded(scope, attempt, response, assistant_message)
    assert {:ok, audit} = AttemptIOAudits.get_for_attempt(scope, attempt.id)

    refute Map.has_key?(audit.request_json_redacted, "api_key")
    refute Map.has_key?(audit.request_json_redacted, "messages")
    assert audit.request_json_redacted["message_count"] == 1
    assert audit.request_json_redacted["message_roles"] == %{"user" => 1}
    assert audit.response_json_redacted["choice_count"] == 1
    assert audit.response_json_redacted["finish_reasons"] == ["stop"]
    refute Map.has_key?(audit.response_json_redacted, "id")
    assert audit.openrouter_provider_name == "novita/fp4"
    assert audit.provider_http_status == 200
    assert audit.attempt_status == "succeeded"
    assert audit.input_tokens == 11
    assert audit.output_tokens == 4
    assert audit.estimated_cost_micros == 15

    assert {:error, :not_found} = AttemptIOAudits.get_for_attempt(other_scope, attempt.id)
  end

  test "prunes expired attempt I/O audits" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "planner"}
      })

    {:ok, audit} =
      AttemptIOAudits.capture_request(scope, attempt, %{"model" => "openai/gpt-oss-120b"})

    audit
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :day))
    |> Repo.update!()

    assert {:ok, 1} = AttemptIOAudits.prune_expired()
    assert [] = Repo.all(AttemptIOAudit)
  end

  test "captures OpenRouter selected provider when provider_responses are absent" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "tool_orchestrator"}
      })

    assert {:ok, _audit} =
             AttemptIOAudits.capture_response(
               scope,
               attempt,
               %{
                 "id" => "gen_selected",
                 "provider" => "Nebius",
                 "model" => "openai/gpt-oss-120b",
                 "choices" => [
                   %{"finish_reason" => "stop", "message" => %{"content" => nil}}
                 ],
                 "openrouter_metadata" => %{
                   "endpoints" => %{
                     "available" => [
                       %{
                         "model" => "openai/gpt-oss-120b",
                         "provider" => "Nebius",
                         "selected" => true
                       }
                     ]
                   }
                 }
               },
               provider_http_status: 200
             )

    assert {:ok, audit} = AttemptIOAudits.get_for_attempt(scope, attempt.id)
    assert audit.openrouter_provider_name == "Nebius"
    assert audit.openrouter_model_permaslug == "openai/gpt-oss-120b"
    assert audit.openrouter_status == 200
  end
end
