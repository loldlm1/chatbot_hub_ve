defmodule AgenticAssistantPlatformVe.AgentMemory.ValidatorTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Validator

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Necesito una llave de paso")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "validator:#{message.id}",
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

  test "accepts candidates with valid provenance and redacts unsafe token-like values", context do
    output =
      output_with(
        "observations",
        candidate(context, "User wants a llave de paso with token aapv_wgt_SECRET123")
      )

    assert {:ok, %{accepted: [accepted], rejected: []}} =
             Validator.validate_output(context.scope, context.memory_session, output)

    assert accepted["content"] =~ "[TOKEN]"
    refute accepted["content"] =~ "aapv_wgt_SECRET123"
    assert accepted["source_event_ids"] == [context.event.id]
    assert accepted["source_message_ids"] == [context.message.id]
    assert accepted["privacy_class"] == "derived"
    assert accepted["retention_policy"] == "rolling_30d"
    assert %DateTime{} = accepted["expires_at"]
  end

  test "rejects candidates without valid source ownership", context do
    output =
      output_with(
        "observations",
        candidate(context, "User wants a llave de paso", source_event_ids: [999_999])
      )

    assert {:ok, %{accepted: [], rejected: [rejected]}} =
             Validator.validate_output(context.scope, context.memory_session, output)

    assert rejected["candidate_ref"] == "observations:0"
    assert rejected["reason"] == "invalid_source_event"
    refute Map.has_key?(rejected, "content")
  end

  test "rejects literal none memory values", context do
    output = output_with("observations", candidate(context, "none"))

    assert {:ok, %{accepted: [], rejected: [rejected]}} =
             Validator.validate_output(context.scope, context.memory_session, output)

    assert rejected["reason"] == "literal_none"
  end

  test "rejects cross-tenant source references", context do
    other_scope = scope_fixture()
    other_chat_session = chat_session_fixture(other_scope)
    other_message = chat_message_fixture(other_scope, other_chat_session, "Otro tenant")
    {:ok, other_memory_session} = AgentMemory.upsert_session(other_scope, other_chat_session)

    {:ok, other_event} =
      AgentMemory.append_event(other_scope, other_memory_session, %{
        event_key: "validator-other:#{other_message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: other_message.content_redacted,
        source_start_sequence: other_message.sequence,
        source_end_sequence: other_message.sequence,
        source_message_ids: [other_message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    output =
      output_with(
        "observations",
        candidate(context, "Cross tenant source", source_event_ids: [other_event.id])
      )

    assert {:ok, %{accepted: [], rejected: [rejected]}} =
             Validator.validate_output(context.scope, context.memory_session, output)

    assert rejected["reason"] == "invalid_source_event"
  end

  test "each candidate's messages must belong to its own cited events", c do
    other = chat_message_fixture(c.scope, c.chat_session, "Prefiero azul")

    {:ok, event} =
      AgentMemory.append_event(c.scope, c.memory_session, %{
        event_key: "validator-pair:#{other.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: other.content_redacted,
        source_start_sequence: other.sequence,
        source_end_sequence: other.sequence,
        source_message_ids: [other.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    output =
      output_with(
        "observations",
        candidate(c, "Invalid borrowed message", source_message_ids: [other.id])
      )

    output =
      Map.put(output, "assistant_commitments", [
        Map.drop(
          candidate(c, "Second valid event",
            source_event_ids: [event.id],
            source_message_ids: [other.id]
          ),
          ["observation_type", "level"]
        )
      ])

    assert {:ok, %{accepted: [_], rejected: [rejected]}} =
             Validator.validate_output(c.scope, c.memory_session, output)

    assert rejected["reason"] == "source_message_not_cited_by_event"
  end

  test "expired source events cannot validate accepted memory", c do
    c.event
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    output = output_with("observations", candidate(c, "Expired fact"))

    assert {:ok, %{accepted: [], rejected: [%{"reason" => "invalid_source_event"}]}} =
             Validator.validate_output(c.scope, c.memory_session, output)
  end

  defp output_with(category, item) do
    %{
      "observations" => [],
      "assistant_commitments" => [],
      "negative_findings" => [],
      "candidate_conclusions" => [],
      "peer_card_entries" => [],
      "contradictions" => []
    }
    |> Map.put(category, [item])
  end

  defp candidate(context, content, opts \\ []) do
    %{
      "observation_type" => "user_stated",
      "level" => "explicit",
      "content" => content,
      "confidence" => "high",
      "source_event_ids" => Keyword.get(opts, :source_event_ids, [context.event.id]),
      "source_message_ids" => Keyword.get(opts, :source_message_ids, [context.message.id]),
      "source_start_sequence" => context.message.sequence,
      "source_end_sequence" => context.message.sequence
    }
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
