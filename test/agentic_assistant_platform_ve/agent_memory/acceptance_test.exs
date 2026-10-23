defmodule AgenticAssistantPlatformVe.AgentMemory.AcceptanceTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Acceptance
  alias AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures, as: Native

  @fixture_path "test/support/fixtures/agent_memory/phase_48_eval_cases.json"

  setup do
    Native.enable()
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
             accept(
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
             accept(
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
             accept(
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

  test "invalid semantic validation is terminal without schema retry or promotion", context do
    output =
      empty_output()
      |> Map.put("candidate_conclusions", [
        conclusion_candidate(context, "Current intent is finding a llave de paso.")
      ])

    {:ok, derivation} = derivation_attempt_fixture(context, output)

    Application.put_env(
      :agentic_assistant_platform_ve,
      :native_memory_test_output,
      :invalid_validation
    )

    assert {:error, _} = accept(context.scope, context.memory_session, derivation)

    assert [] =
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )

    assert [%{status: "failed"}] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session,
               attempt_type: "memory_validation"
             )

    lease = Process.get(:native_memory_test_lease)

    assert Repo.get!(AgenticAssistantPlatformVe.AgentRuntime.Run, lease.run_id).provider_calls ==
             2
  end

  test "rejects cross-tenant acceptance", context do
    output =
      empty_output()
      |> Map.put("observations", [observation_candidate(context, "User wants a llave de paso")])

    {:ok, derivation_attempt} = derivation_attempt_fixture(context, output)
    other_scope = scope_fixture()

    assert {:error, :not_found} =
             accept(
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
    lease = Native.claim(context.scope, context.memory_session, output)
    Process.put(:native_memory_test_lease, lease)

    Native.with_heartbeat(lease, fn ->
      AgenticAssistantPlatformVe.AgentMemory.Deriver.derive(
        context.scope,
        context.memory_session,
        Native.opts(lease)
      )
    end)
  end

  defp accept(scope, memory, attempt) do
    lease = Process.get(:native_memory_test_lease)

    Native.with_heartbeat(lease, fn ->
      Acceptance.accept_derivation_attempt(scope, memory, attempt, Native.opts(lease))
    end)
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

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
