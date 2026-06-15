defmodule AgenticAssistantPlatformVe.AgentMemory.AcceptanceTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Acceptance
  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  @fixture_path "test/support/fixtures/agent_memory/phase_48_eval_cases.json"

  defmodule InvalidShapeThenValidationProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      [candidate_ref] = request.metadata["memory_validation_candidate_refs"]

      [%{"source_event_ids" => source_event_ids, "source_message_ids" => source_message_ids}] =
        request.metadata["memory_validation_candidates"]

      output =
        case Process.get(:validation_invalid_shape_seen?) do
          true ->
            %{
              "decisions" => [
                %{
                  "candidate_ref" => candidate_ref,
                  "status" => "supported",
                  "risk_category" => "current_intent",
                  "reason" => "supported_by_cited_events",
                  "source_event_ids" => source_event_ids,
                  "source_message_ids" => source_message_ids
                }
              ]
            }

          _other ->
            Process.put(:validation_invalid_shape_seen?, true)

            %{
              "decisions" => [
                %{
                  "candidate_ref" => candidate_ref,
                  "status" => "supported"
                }
              ]
            }
        end

      Response.new(%{
        content: Jason.encode!(output),
        provider: "fake",
        model: request.model,
        usage: Usage.new(%{input_tokens: 20, output_tokens: 8}),
        latency_ms: 1
      })
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Necesito una llave de paso")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "acceptance:#{message.id}",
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

  test "promotes semantically supported candidates into accepted memory products", context do
    output =
      empty_output()
      |> Map.put("observations", [
        observation_candidate(context, "User wants a llave de paso with token aapv_wgt_SECRET123")
      ])
      |> Map.put("assistant_commitments", [
        common_candidate(
          context,
          "Assistant committed to compare compatible llave de paso options."
        )
      ])
      |> Map.put("candidate_conclusions", [
        conclusion_candidate(
          context,
          "Current intent is reviewing compatible llave de paso options."
        )
      ])
      |> Map.put("peer_card_entries", [
        peer_card_candidate(context, "Prefers practical plumbing options.")
      ])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)

    assert {:ok, result} =
             Acceptance.accept_derivation_attempt(
               context.scope,
               context.memory_session,
               derivation_attempt
             )

    assert %ReasoningAttempt{} = result.validation_attempt
    assert result.validation_attempt.attempt_type == "memory_validation"
    assert result.validation_attempt.status == "succeeded"
    assert result.validation_attempt.sanitized_output["accepted_count"] == 4
    assert result.validation_attempt.sanitized_output["rejected_count"] == 0
    refute inspect(result.validation_attempt.sanitized_output) =~ "aapv_wgt_SECRET123"

    observations =
      AgentMemory.list_observations(context.scope, context.memory_session, status: "accepted")

    assert length(observations) == 2

    assert Enum.any?(observations, fn observation ->
             observation.level == "explicit" and observation.content =~ "[TOKEN]" and
               observation.confidence == "high" and
               observation.source_event_ids == [context.event.id] and
               observation.retention_policy == "rolling_30d"
           end)

    assert [conclusion] =
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )

    assert conclusion.conclusion_type == "current_state"
    assert conclusion.reasoning_attempt_id == result.validation_attempt.id
    assert conclusion.source_message_ids == [context.message.id]

    assert Enum.any?(result.accepted, &match?(%{type: :peer_card}, &1))
  end

  test "quarantines hallucinated school-supply drift from the plumbing fixture", context do
    fixture = Fixture.load_file!(@fixture_path)
    eval_case = Fixture.case_by_id!(fixture, "plumbing_follow_up_list_reference")

    [%{"value" => unsupported_value}] =
      get_in(eval_case, ["expectations", "rejected_memory_patches"])

    output =
      empty_output()
      |> Map.put("candidate_conclusions", [
        conclusion_candidate(context, "Conversation goal: #{unsupported_value}")
      ])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)

    assert {:ok, result} =
             Acceptance.accept_derivation_attempt(
               context.scope,
               context.memory_session,
               derivation_attempt
             )

    assert result.accepted == []

    assert [%{"decision_status" => "unsupported", "semantic_reason" => "unsupported_topic_drift"}] =
             result.validation_attempt.sanitized_output["rejected_candidates"]

    assert [] =
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )

    refute inspect(result.validation_attempt.sanitized_output) =~ unsupported_value
  end

  test "quarantines ambiguous candidates instead of injecting them", context do
    output =
      empty_output()
      |> Map.put("observations", [
        observation_candidate(context, "Ambiguous current intent from unclear source")
      ])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)

    assert {:ok, result} =
             Acceptance.accept_derivation_attempt(
               context.scope,
               context.memory_session,
               derivation_attempt
             )

    assert result.accepted == []

    assert [%{"decision_status" => "ambiguous", "semantic_reason" => "ambiguous_source_support"}] =
             result.validation_attempt.sanitized_output["rejected_candidates"]

    assert [] =
             AgentMemory.list_observations(context.scope, context.memory_session,
               status: "accepted"
             )
  end

  test "retries invalid semantic validation shape before promoting candidates", context do
    Process.delete(:validation_invalid_shape_seen?)

    output =
      empty_output()
      |> Map.put("candidate_conclusions", [
        conclusion_candidate(context, "Current intent is finding a llave de paso.")
      ])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)

    assert {:ok, result} =
             Acceptance.accept_derivation_attempt(
               context.scope,
               context.memory_session,
               derivation_attempt,
               provider: :fake,
               provider_module: InvalidShapeThenValidationProvider,
               model: "fake:test",
               llm_response_retry_budget: 1
             )

    assert [_accepted] = result.accepted
    assert result.validation_attempt.status == "succeeded"
    assert result.validation_attempt.metadata["retry_policy"] == "structured_contract_retry"
    assert result.validation_attempt.sanitized_output["accepted_count"] == 1

    assert [succeeded, failed] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session,
               attempt_type: "memory_validation"
             )

    assert succeeded.id == result.validation_attempt.id
    assert failed.status == "failed"
    assert failed.metadata["contract_failure"] == "invalid_shape"
    assert failed.metadata["response_retry_decision"] == "route_retry"

    assert [_conclusion] =
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )
  end

  test "rejects cross-tenant acceptance", context do
    output =
      empty_output()
      |> Map.put("observations", [observation_candidate(context, "User wants a llave de paso")])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)
    other_scope = scope_fixture()

    assert {:error, :not_found} =
             Acceptance.accept_derivation_attempt(
               other_scope,
               context.memory_session,
               derivation_attempt
             )

    assert [] =
             AgentMemory.list_observations(context.scope, context.memory_session,
               status: "accepted"
             )
  end

  defp derivation_attempt_fixture(context, output) do
    {:ok, attempt} =
      ReasoningAttempts.create_started(context.scope, context.memory_session, %{
        attempt_type: "memory_derivation",
        schema_name: "agent_memory.memory_derivation",
        schema_version: 1,
        schema_hash: hash("derivation schema"),
        input_hash: hash("derivation input"),
        source_start_sequence: context.message.sequence,
        source_end_sequence: context.message.sequence,
        source_message_ids: [context.message.id],
        source_event_ids: [context.event.id]
      })

    ReasoningAttempts.mark_succeeded(context.scope, attempt, response_fixture(output), output)
  end

  defp response_fixture(output) do
    {:ok, response} =
      Response.new(%{
        content: Jason.encode!(output),
        provider: "fake",
        model: "fake:test",
        usage: %Usage{input_tokens: 30, output_tokens: 12},
        latency_ms: 0
      })

    response
  end

  defp empty_output do
    %{
      "observations" => [],
      "assistant_commitments" => [],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => []
    }
  end

  defp observation_candidate(context, content) do
    context
    |> common_candidate(content)
    |> Map.put("observation_type", "user_stated")
    |> Map.put("level", "explicit")
  end

  defp conclusion_candidate(context, content) do
    context
    |> common_candidate(content)
    |> Map.put("conclusion_type", "current_state")
  end

  defp peer_card_candidate(context, content) do
    context
    |> common_candidate(content)
    |> Map.put("entry_type", "preference")
  end

  defp common_candidate(context, content) do
    %{
      "content" => content,
      "confidence" => "high",
      "source_event_ids" => [context.event.id],
      "source_message_ids" => [context.message.id],
      "source_start_sequence" => context.message.sequence,
      "source_end_sequence" => context.message.sequence
    }
  end

  defp hash(value), do: :crypto.hash(:sha256, value)
  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
