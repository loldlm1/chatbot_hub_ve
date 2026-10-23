defmodule AgenticAssistantPlatformVe.AgentMemory.DreamerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.DreamWorker

  setup do
    Repo.delete_all(Oban.Job)

    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)
    {:ok, shopper} = shopper_peer(scope, memory_session)
    {:ok, assistant} = assistant_peer(scope)

    %{
      scope: scope,
      chat_session: chat_session,
      memory_session: memory_session,
      shopper: shopper,
      assistant: assistant
    }
  end

  test "consolidates accepted observations into idempotent conclusions and peer cards", context do
    durable =
      append_observation(context, "Prefiero opciones economicas y duraderas siempre.",
        metadata: %{"risk_category" => "durable_preference"}
      )

    transient = append_observation(context, "Ahora necesito revisar pintura blanca.")

    assert {:ok, result} = AgentMemory.dream_consolidate(context.scope, context.memory_session)

    assert %ReasoningAttempt{} = result.attempt
    assert result.attempt.attempt_type == "dream"
    assert result.attempt.status == "succeeded"
    assert result.attempt.provider == "local"
    assert result.attempt.model == "deterministic"
    assert result.attempt.sanitized_output["source_observation_ids"] == [durable.id, transient.id]
    assert result.attempt.sanitized_output["conclusion_count"] == 2
    assert result.attempt.sanitized_output["peer_card_count"] == 1

    assert Enum.map(result.conclusions, & &1.source_observation_id) == [durable.id, transient.id]
    assert [peer_card] = result.peer_cards
    assert peer_card.entry_type == "preference"
    assert peer_card.source_observation_id == durable.id
    assert peer_card.source_observation_ids == [durable.id]
    assert peer_card.content =~ "Prefiero opciones economicas"
    refute peer_card.content =~ "Ahora necesito"

    assert [_first_current, _second_current] =
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )

    assert [_peer_card] = AgentMemory.list_peer_cards(context.scope, context.shopper)

    assert {:ok, second_result} =
             AgentMemory.dream_consolidate(context.scope, context.memory_session)

    assert second_result.conclusions == []
    assert second_result.peer_cards == []

    assert length(
             AgentMemory.list_conclusions(context.scope, context.memory_session,
               status: "accepted"
             )
           ) == 2

    assert length(AgentMemory.list_peer_cards(context.scope, context.shopper)) == 1
  end

  test "is tenant scoped", context do
    append_observation(context, "Prefiero productos duraderos siempre.")
    other_scope = scope_fixture()

    assert {:error, :not_found} =
             AgentMemory.dream_consolidate(other_scope, context.memory_session)
  end

  test "worker performs consolidation without blocking chat turns", context do
    append_observation(context, "Prefiero opciones economicas siempre.")

    assert :ok =
             DreamWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => context.scope.tenant_id,
                 "agent_memory_session_id" => context.memory_session.id
               }
             })

    assert [%ReasoningAttempt{} = attempt] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session,
               attempt_type: "dream"
             )

    assert attempt.status == "succeeded"
    assert attempt.sanitized_output["peer_card_count"] == 1
  end

  test "worker schedules delayed jobs and cancels pending jobs on new activity", context do
    assert {:ok, first_job} =
             DreamWorker.enqueue(context.scope.tenant_id, context.memory_session.id,
               delay_seconds: 60
             )

    assert first_job.worker == inspect(DreamWorker)
    assert first_job.state == "scheduled"

    assert first_job.args == %{
             "tenant_id" => context.scope.tenant_id,
             "agent_memory_session_id" => context.memory_session.id,
             "job_kind" => "agent_memory_dream"
           }

    refute inspect(first_job.args) =~ context.chat_session.public_id

    assert {:ok, second_job} =
             DreamWorker.enqueue(context.scope.tenant_id, context.memory_session.id,
               delay_seconds: 120
             )

    jobs = dream_jobs()

    assert Enum.any?(jobs, &(&1.id == first_job.id and &1.state == "cancelled"))
    assert Enum.any?(jobs, &(&1.id == second_job.id and &1.state == "scheduled"))
    assert Enum.count(jobs, &(&1.state == "scheduled")) == 1
  end

  test "worker skips empty sessions", context do
    assert :ok =
             DreamWorker.perform(%Oban.Job{
               args: %{
                 "tenant_id" => context.scope.tenant_id,
                 "agent_memory_session_id" => context.memory_session.id
               }
             })

    assert [] =
             AgentMemory.list_reasoning_attempts(context.scope, context.memory_session,
               attempt_type: "dream"
             )
  end

  test "expired observations cannot become durable memory before pruning", c do
    observation =
      append_observation(c, "Expired preference",
        metadata: %{"risk_category" => "durable_preference"}
      )

    observation
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    assert {:skip, :no_accepted_observations} =
             AgentMemory.dream_consolidate(c.scope, c.memory_session)

    assert [] = AgentMemory.list_conclusions(c.scope, c.memory_session)
    assert [] = AgentMemory.list_peer_cards(c.scope, c.shopper)
  end

  defp append_observation(context, content, opts \\ []) do
    message = chat_message_fixture(context.scope, context.chat_session, content)

    {:ok, event} =
      AgentMemory.append_event(context.scope, context.memory_session, %{
        event_key: "dream:#{message.id}",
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

    {:ok, observation} =
      AgentMemory.create_observation(context.scope, context.memory_session, %{
        observer_peer_id: context.assistant.id,
        observed_peer_id: context.shopper.id,
        source_event_id: event.id,
        level: Keyword.get(opts, :level, "explicit"),
        status: "accepted",
        content: content,
        confidence: Keyword.get(opts, :confidence, "high"),
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        source_event_ids: [event.id],
        privacy_class: "derived",
        retention_policy: "rolling_30d",
        expires_at: future(),
        metadata: Keyword.get(opts, :metadata, %{})
      })

    observation
  end

  defp shopper_peer(scope, memory_session) do
    AgentMemory.upsert_peer(scope, %{
      peer_key: "shopper:#{memory_session.session_key}",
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

  defp dream_jobs do
    Oban.Job
    |> where([job], job.worker == ^inspect(DreamWorker))
    |> order_by([job], asc: job.id)
    |> Repo.all()
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
