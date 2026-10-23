defmodule AgenticAssistantPlatformVe.AgentMemory.SummarizerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Summarizer
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.SummarizeSessionWorker

  setup do
    Repo.delete_all(Oban.Job)

    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, chat_session)
    {:ok, assistant} = assistant_peer(scope)

    %{
      scope: scope,
      chat_session: chat_session,
      memory_session: memory_session,
      shopper: shopper,
      assistant: assistant
    }
  end

  test "runs asynchronously when configured threshold is met", context do
    {_message1, _event1} = append_event(context, "Necesito una poceta")
    {_message2, _event2} = append_event(context, "Tambien quiero silicon")

    assert {:ok, job} = Summarizer.maybe_enqueue(context.scope, context.memory_session)

    assert job.worker == inspect(SummarizeSessionWorker)

    assert job.args == %{
             "tenant_id" => context.scope.tenant_id,
             "agent_memory_session_id" => context.memory_session.id,
             "job_kind" => "agent_memory_summarize_session"
           }

    refute inspect(job.args) =~ context.chat_session.public_id
  end

  test "reserves required synchronous summary generation for emergency token-budget paths",
       context do
    {_message, _event} = append_event(context, "Necesito una llave de paso")

    assert {:error, :summary_sync_reserved_for_emergency_token_budget} =
             AgentMemory.summarize_session_required(context.scope, context.memory_session)

    assert {:ok, result} =
             AgentMemory.summarize_session_required(context.scope, context.memory_session,
               reason: :emergency_token_budget
             )

    assert length(result.summaries) == 3
  end

  test "creates recursive short, long and current-state summaries with source ranges", context do
    {_message1, event1} = append_event(context, "Necesito una llave de paso")

    assert {:ok, first_result} =
             AgentMemory.summarize_session(context.scope, context.memory_session, max_events: 1)

    assert first_result.attempt.provider == "local"
    assert first_result.attempt.model == "deterministic"

    assert Enum.map(first_result.summaries, & &1.summary_type) == [
             "short",
             "long",
             "current_state"
           ]

    assert Enum.all?(
             first_result.summaries,
             &(&1.source_end_sequence == event1.source_end_sequence)
           )

    assert Enum.all?(first_result.summaries, &(&1.summary_token_estimate > 0))

    assert Enum.find(first_result.summaries, &(&1.summary_type == "short")).content_redacted =~
             "Referencia corta de memoria:"

    assert Enum.find(first_result.summaries, &(&1.summary_type == "current_state")).content_redacted =~
             "Referencia de estado conversacional previo:"

    refute Enum.any?(
             first_result.summaries,
             &String.starts_with?(&1.content_redacted, "Estado actual:")
           )

    {_message2, event2} = append_event(context, "Prefiero opciones economicas siempre")

    assert {:ok, second_result} =
             AgentMemory.summarize_session(context.scope, context.memory_session)

    assert Enum.all?(
             second_result.summaries,
             &(&1.source_start_sequence == event1.source_start_sequence)
           )

    assert Enum.all?(
             second_result.summaries,
             &(&1.source_end_sequence == event2.source_end_sequence)
           )

    assert Enum.all?(second_result.summaries, &(&1.status == "current"))

    summaries = AgentMemory.list_session_summaries(context.scope, context.memory_session)
    assert Enum.count(summaries, &(&1.status == "current")) == 3
    assert Enum.count(summaries, &(&1.status == "superseded")) == 3
  end

  test "worker performs summary generation without requiring chat path work", context do
    append_event(context, "Necesito una llave de paso")

    assert :ok =
             SummarizeSessionWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => context.scope.tenant_id,
                 "agent_memory_session_id" => context.memory_session.id
               }
             })

    assert length(AgentMemory.list_session_summaries(context.scope, context.memory_session)) == 3
  end

  test "expired events present before pruning cannot seed a fresh summary", c do
    {_message, event} = append_event(c, "Expired source")

    event
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    assert {:error, :no_new_events} = Summarizer.summarize(c.scope, c.memory_session)
    assert [] = AgentMemory.list_session_summaries(c.scope, c.memory_session)
  end

  test "expired accepted memory is excluded even while fresh events exist", c do
    append_event(c, "Fresh conversation")
    [observation] = AgentMemory.list_observations(c.scope, c.memory_session)

    observation
    |> Ecto.Changeset.change(
      content: "EXPIRED-MEMORY-MARKER",
      expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second)
    )
    |> Repo.update!()

    assert {:ok, result} = Summarizer.summarize(c.scope, c.memory_session)

    refute Enum.any?(
             result.summaries,
             &String.contains?(&1.content_redacted, "EXPIRED-MEMORY-MARKER")
           )
  end

  defp append_event(context, content) do
    message = chat_message_fixture(context.scope, context.chat_session, content)

    {:ok, event} =
      AgentMemory.append_event(context.scope, context.memory_session, %{
        event_key: "summary:#{message.id}",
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

    {:ok, _observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        source_event_id: event.id,
        level: "explicit",
        status: "accepted",
        content: "User stated: #{message.content_redacted}",
        confidence: "high",
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d",
        expires_at: future()
      })

    {message, event}
  end

  defp shopper_peer(scope, chat_session) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "shopper:#{chat_session.public_id}",
      peer_type: "shopper",
      display_label: "Shopper"
    })
  end

  defp assistant_peer(scope) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "assistant:default",
      peer_type: "assistant",
      display_label: "Assistant"
    })
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
