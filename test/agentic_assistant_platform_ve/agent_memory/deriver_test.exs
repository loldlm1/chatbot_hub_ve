defmodule AgenticAssistantPlatformVe.AgentMemory.DeriverTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Deriver
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  defmodule InvalidJsonThenDerivationProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      case Process.get(:deriver_invalid_json_seen?) do
        true ->
          Response.new(%{
            content: Jason.encode!(valid_output(request)),
            provider: "fake",
            model: request.model,
            usage: Usage.new(%{input_tokens: 14, output_tokens: 9}),
            latency_ms: 1
          })

        _other ->
          Process.put(:deriver_invalid_json_seen?, true)

          Response.new(%{
            content: "{invalid-json",
            provider: "fake",
            model: request.model,
            usage: Usage.new(%{input_tokens: 12, output_tokens: 3}),
            latency_ms: 1
          })
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}

    defp valid_output(request) do
      [event_ref] = request.metadata["memory_event_refs"]

      %{
        "observations" => [
          %{
            "observation_type" => "user_stated",
            "level" => "explicit",
            "content" => "User stated: #{event_ref["content_redacted"]}",
            "confidence" => "high",
            "source_event_ids" => [event_ref["event_id"]],
            "source_message_ids" => event_ref["source_message_ids"],
            "source_start_sequence" => event_ref["source_start_sequence"],
            "source_end_sequence" => event_ref["source_end_sequence"]
          }
        ],
        "assistant_commitments" => [],
        "negative_findings" => [],
        "candidate_conclusions" => [],
        "peer_card_entries" => [],
        "contradictions" => []
      }
    end
  end

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Mi correo ana@example.com busca bombas")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "deriver:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    %{scope: scope, memory_session: memory_session, message: message, event: event}
  end

  test "retries invalid derivation JSON inside the attempt runtime", context do
    Process.delete(:deriver_invalid_json_seen?)

    assert {:ok, %ReasoningAttempt{} = attempt} =
             Deriver.derive(context.scope, context.memory_session,
               provider: :fake,
               provider_module: InvalidJsonThenDerivationProvider,
               model: "fake:test",
               llm_response_retry_budget: 1
             )

    assert attempt.status == "succeeded"
    assert attempt.schema_name == MemoryDerivationContract.schema_name()
    assert attempt.metadata["retry_policy"] == "structured_contract_retry"
    assert attempt.metadata["candidate_observation_count"] == 1
    assert [%{"observation_type" => "user_stated"}] = attempt.sanitized_output["observations"]
    refute inspect(attempt) =~ "ana@example.com"

    assert [succeeded, failed] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session,
               attempt_type: "memory_derivation"
             )

    assert succeeded.id == attempt.id
    assert failed.status == "failed"
    assert failed.metadata["contract_failure"] == "invalid_json"
    assert failed.metadata["response_retry_decision"] == "route_retry"
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
