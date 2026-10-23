defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Necesito bombas disponibles")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "reasoning-attempts:#{message.id}",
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

    %{
      scope: scope,
      chat_session: chat_session,
      message: message,
      memory_session: memory_session,
      event: event
    }
  end

  test "supports dream attempts in schema and database constraint", context do
    assert {:ok, %ReasoningAttempt{} = attempt} =
             ReasoningAttempts.create_started(context.scope, context.memory_session, %{
               attempt_type: "dream",
               schema_name: "agent_memory.dream",
               schema_version: 1,
               schema_hash: hash("schema"),
               input_hash: hash("input"),
               source_start_sequence: context.message.sequence,
               source_end_sequence: context.message.sequence,
               source_message_ids: [context.message.id],
               source_event_ids: [context.event.id],
               retention_policy: "audit_30d",
               expires_at: future()
             })

    assert attempt.attempt_type == "dream"
    assert attempt.status == "started"
  end

  test "marks attempts succeeded with sanitized output and no raw metadata", context do
    assert {:ok, attempt} =
             ReasoningAttempts.create_started(context.scope, context.memory_session, %{
               input_hash: hash("safe redacted input"),
               source_start_sequence: context.message.sequence,
               source_end_sequence: context.message.sequence,
               source_message_ids: [context.message.id],
               source_event_ids: [context.event.id],
               metadata: %{
                 "source_event_count" => 1,
                 "raw_prompt" => "private prompt",
                 "provider_response" => "private response"
               }
             })

    response =
      response_fixture(%{
        usage: %Usage{input_tokens: 30, output_tokens: 12},
        latency_ms: 14
      })

    sanitized_output = %{
      "schema_name" => "agent_memory.memory_derivation",
      "schema_version" => 1,
      "observations" => [
        %{
          "content" => "User stated a redacted request.",
          "source_event_ids" => [context.event.id],
          "source_message_ids" => [context.message.id]
        }
      ]
    }

    assert {:ok, succeeded} =
             ReasoningAttempts.mark_succeeded(
               context.scope,
               attempt,
               response,
               sanitized_output,
               metadata: %{"raw_response" => "secret", "candidate_observation_count" => 1}
             )

    assert succeeded.status == "succeeded"
    assert succeeded.provider == "fake"
    assert succeeded.model == "fake:test"
    assert succeeded.input_tokens == 30
    assert succeeded.output_tokens == 12
    assert succeeded.latency_ms == 14
    assert succeeded.sanitized_output == sanitized_output
    assert is_binary(succeeded.output_hash)
    assert succeeded.metadata["source_event_count"] == 1
    assert succeeded.metadata["candidate_observation_count"] == 1

    refute inspect(succeeded.metadata) =~ "private prompt"
    refute inspect(succeeded.metadata) =~ "private response"
    refute inspect(succeeded.metadata) =~ "secret"
  end

  test "redacts sensitive values under allowed metadata keys", context do
    long_status = String.duplicate("safe-", 150)

    assert {:ok, attempt} =
             ReasoningAttempts.create_started(context.scope, context.memory_session, %{
               input_hash: hash("safe redacted input"),
               source_start_sequence: context.message.sequence,
               source_end_sequence: context.message.sequence,
               source_message_ids: [context.message.id],
               source_event_ids: [context.event.id],
               metadata: %{
                 "status" => "started Bearer abcdefghijklmnop",
                 "workflow_phase" => long_status,
                 "route_candidate_models" =>
                   Enum.map(1..60, &"model-#{&1}-aapv_wgt_secret_token"),
                 "nested" => %{
                   "selected_model" => "model Bearer nestedsecrettoken",
                   "raw_response" => "private response"
                 },
                 "hidden_reasoning" => "private chain of thought",
                 "reasoning" => %{"content" => "private reasoning"}
               }
             })

    assert attempt.metadata["status"] == "started [TOKEN]"
    assert String.length(attempt.metadata["workflow_phase"]) == 500
    assert length(attempt.metadata["route_candidate_models"]) == 50
    assert Enum.all?(attempt.metadata["route_candidate_models"], &String.contains?(&1, "[TOKEN]"))
    assert attempt.metadata["nested"]["selected_model"] == "model [TOKEN]"
    refute Map.has_key?(attempt.metadata["nested"], "raw_response")
    refute Map.has_key?(attempt.metadata, "hidden_reasoning")
    refute Map.has_key?(attempt.metadata, "reasoning")
    refute inspect(attempt.metadata) =~ "private"
    refute inspect(attempt.metadata) =~ "secret_token"
    refute inspect(attempt.metadata) =~ "nestedsecrettoken"
  end

  test "does not list cross-tenant attempts", context do
    other_scope = scope_fixture()

    assert {:ok, _attempt} =
             ReasoningAttempts.create_started(context.scope, context.memory_session, %{
               input_hash: hash("input"),
               source_start_sequence: context.message.sequence,
               source_end_sequence: context.message.sequence,
               source_message_ids: [context.message.id],
               source_event_ids: [context.event.id]
             })

    assert {:error, :not_found} =
             ReasoningAttempts.list_for_session(other_scope, context.memory_session)
  end

  defp response_fixture(attrs) do
    attrs =
      Enum.into(attrs, %{
        content: "{}",
        provider: "fake",
        model: "fake:test",
        usage: %Usage{input_tokens: 0, output_tokens: 0},
        latency_ms: 0
      })

    {:ok, response} = Response.new(attrs)
    response
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
