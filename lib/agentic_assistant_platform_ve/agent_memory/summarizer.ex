defmodule AgenticAssistantPlatformVe.AgentMemory.Summarizer do
  @moduledoc """
  Generates recursive AgentMemory session summaries from accepted memory and events.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.Event
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.SessionSummary, as: SessionSummaryPrompt
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempts
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary
  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Usage
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @schema_name "agent_memory.session_summary"
  @schema_version 1
  @summary_types ~w(short long current_state)
  @default_min_new_events 2
  @default_max_events 80

  def maybe_enqueue(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    if enabled?() and threshold_met?(scope, memory_session, opts) do
      AgenticAssistantPlatformVe.AgentMemory.Workers.SummarizeSessionWorker.enqueue(
        scope.tenant_id,
        memory_session.id
      )
    else
      {:skip, :threshold_not_met}
    end
  end

  def summarize(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    started_at = System.monotonic_time(:millisecond)

    result =
      with :ok <- ensure_memory_session(scope, memory_session),
           {:ok, source} <- summary_source(scope, memory_session, opts),
           {:ok, attempt} <- create_attempt(scope, memory_session, source),
           {:ok, summaries} <- persist_summaries(scope, memory_session, attempt, source),
           {:ok, attempt} <- mark_attempt_succeeded(scope, attempt, summaries, source) do
        {:ok, %{attempt: attempt, summaries: summaries}}
      end

    emit_summary_result(scope, memory_session, result, started_at)
    result
  end

  def summarize_required(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    if Keyword.get(opts, :reason) == :emergency_token_budget do
      summarize(scope, memory_session, Keyword.put(opts, :required_sync, true))
    else
      {:error, :summary_sync_reserved_for_emergency_token_budget}
    end
  end

  def threshold_met?(%Scope{} = scope, %MemorySession{} = memory_session, opts \\ []) do
    latest = latest_summary(scope, memory_session, "short")
    after_sequence = if latest, do: latest.source_end_sequence, else: nil

    count =
      scope
      |> events_after_query(memory_session, after_sequence)
      |> select([event], count(event.id))
      |> Repo.one()

    count >= min_new_events(opts)
  end

  def enabled? do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:summary, [])
    |> Keyword.get(:enabled, true)
  end

  defp summary_source(scope, memory_session, opts) do
    previous_summary = latest_summary(scope, memory_session, "short")
    after_sequence = if previous_summary, do: previous_summary.source_end_sequence, else: nil

    events =
      scope
      |> events_after_query(memory_session, after_sequence)
      |> order_by([event], asc: event.source_start_sequence, asc: event.id)
      |> limit(^max_events(opts))
      |> Repo.all()

    if events == [] do
      {:error, :no_new_events}
    else
      observations = accepted_observations(scope, memory_session, source_end_sequence(events))
      conclusions = accepted_conclusions(scope, memory_session, source_end_sequence(events))
      payload = SessionSummaryPrompt.payload(previous_summary, events, observations, conclusions)

      {:ok,
       %{
         previous_summary: previous_summary,
         events: events,
         observations: observations,
         conclusions: conclusions,
         payload: payload,
         source_start_sequence: source_start_sequence(previous_summary, events),
         source_end_sequence: source_end_sequence(events),
         source_event_ids: Enum.map(events, & &1.id),
         source_message_ids: events |> Enum.flat_map(& &1.source_message_ids) |> Enum.uniq()
       }}
    end
  end

  defp create_attempt(scope, memory_session, source) do
    ReasoningAttempts.create_started(scope, memory_session, %{
      attempt_type: "summary",
      schema_name: @schema_name,
      schema_version: @schema_version,
      schema_hash: schema_hash(),
      input_hash: SessionSummaryPrompt.input_hash(source.payload),
      expires_at: source_expiry(source),
      source_start_sequence: source.source_start_sequence,
      source_end_sequence: source.source_end_sequence,
      source_message_ids: source.source_message_ids,
      source_event_ids: source.source_event_ids,
      metadata: %{
        "task" => "session_summary",
        "summary_types" => @summary_types,
        "previous_summary_id" => source.previous_summary && source.previous_summary.id,
        "source_event_count" => length(source.events)
      }
    })
  end

  defp source_expiry(source) do
    [source.previous_summary | source.events]
    |> Enum.reject(&is_nil/1)
    |> Enum.map(& &1.expires_at)
    |> Enum.reduce(
      DateTime.add(DateTime.utc_now(:second), 30, :day),
      &AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.earliest/2
    )
  end

  defp persist_summaries(scope, memory_session, attempt, source) do
    Repo.transaction(fn ->
      AgentMemory.SourceEligibility.lock!(scope, memory_session, [
        source.previous_summary | source.events ++ source.observations ++ source.conclusions
      ])

      @summary_types
      |> Enum.reduce_while({:ok, []}, fn summary_type, {:ok, summaries} ->
        case persist_summary(scope, memory_session, attempt, source, summary_type) do
          {:ok, summary} -> {:cont, {:ok, [summary | summaries]}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
      |> case do
        {:ok, summaries} -> Enum.reverse(summaries)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp persist_summary(scope, memory_session, attempt, source, summary_type) do
    content = SessionSummaryPrompt.render(summary_type, source.payload)

    case existing_summary(scope, memory_session, summary_type, source.source_end_sequence) do
      nil ->
        supersede_current_summaries(
          scope,
          memory_session,
          summary_type,
          source.source_end_sequence
        )

        attrs = %{
          reasoning_attempt_id: attempt.id,
          summary_type: summary_type,
          status: "current",
          content_redacted: content,
          summary_token_estimate: SessionSummaryPrompt.token_estimate(content),
          source_start_sequence: source.source_start_sequence,
          source_end_sequence: source.source_end_sequence,
          source_message_ids: source.source_message_ids,
          source_event_ids: source.source_event_ids,
          privacy_class: "derived",
          retention_policy: "rolling_30d",
          expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day),
          metadata: %{"summary_contract_version" => @schema_name}
        }

        AgentMemory.create_session_summary(scope, memory_session, attrs)

      %SessionSummary{} = summary ->
        {:ok, summary}
    end
  end

  defp mark_attempt_succeeded(scope, attempt, summaries, source) do
    output = %{
      "schema_name" => @schema_name,
      "schema_version" => @schema_version,
      "summary_ids" => Enum.map(summaries, & &1.id),
      "summary_types" => Enum.map(summaries, & &1.summary_type),
      "source_start_sequence" => source.source_start_sequence,
      "source_end_sequence" => source.source_end_sequence,
      "source_event_count" => length(source.events)
    }

    {:ok, response} =
      Response.new(%{
        content: Jason.encode!(output),
        provider: "local",
        model: "deterministic",
        usage: %Usage{input_tokens: 0, output_tokens: 0},
        latency_ms: 0
      })

    ReasoningAttempts.mark_succeeded(scope, attempt, response, output)
  end

  defp latest_summary(scope, memory_session, summary_type) do
    SessionSummary
    |> where([summary], summary.tenant_id == ^scope.tenant_id)
    |> where([summary], summary.agent_memory_session_id == ^memory_session.id)
    |> where([summary], summary.summary_type == ^summary_type)
    |> where([summary], summary.status == "current")
    |> AgentMemory.SourceEligibility.eligible()
    |> order_by([summary], desc: summary.source_end_sequence, desc: summary.inserted_at)
    |> limit(1)
    |> Repo.one()
  end

  defp events_after_query(scope, memory_session, nil) do
    Event
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> where([event], event.agent_memory_session_id == ^memory_session.id)
    |> AgentMemory.SourceEligibility.eligible()
  end

  defp events_after_query(scope, memory_session, sequence) do
    scope
    |> events_after_query(memory_session, nil)
    |> where([event], event.source_end_sequence > ^sequence)
  end

  defp accepted_observations(scope, memory_session, end_sequence) do
    Observation
    |> where([observation], observation.tenant_id == ^scope.tenant_id)
    |> where([observation], observation.agent_memory_session_id == ^memory_session.id)
    |> where([observation], observation.status == "accepted")
    |> AgentMemory.SourceEligibility.eligible()
    |> where([observation], observation.source_end_sequence <= ^end_sequence)
    |> order_by([observation], asc: observation.source_end_sequence, asc: observation.id)
    |> limit(80)
    |> Repo.all()
  end

  defp accepted_conclusions(scope, memory_session, end_sequence) do
    Conclusion
    |> where([conclusion], conclusion.tenant_id == ^scope.tenant_id)
    |> where([conclusion], conclusion.agent_memory_session_id == ^memory_session.id)
    |> where([conclusion], conclusion.status == "accepted")
    |> AgentMemory.SourceEligibility.eligible()
    |> where([conclusion], conclusion.source_end_sequence <= ^end_sequence)
    |> order_by([conclusion], asc: conclusion.source_end_sequence, asc: conclusion.id)
    |> limit(80)
    |> Repo.all()
  end

  defp supersede_current_summaries(scope, memory_session, summary_type, source_end_sequence) do
    SessionSummary
    |> where([summary], summary.tenant_id == ^scope.tenant_id)
    |> where([summary], summary.agent_memory_session_id == ^memory_session.id)
    |> where([summary], summary.summary_type == ^summary_type)
    |> where([summary], summary.status == "current")
    |> where([summary], summary.source_end_sequence < ^source_end_sequence)
    |> Repo.update_all(set: [status: "superseded", updated_at: DateTime.utc_now(:second)])
  end

  defp existing_summary(scope, memory_session, summary_type, source_end_sequence) do
    Repo.get_by(SessionSummary,
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      summary_type: summary_type,
      source_end_sequence: source_end_sequence
    )
  end

  defp source_start_sequence(%SessionSummary{source_start_sequence: start_sequence}, _events),
    do: start_sequence

  defp source_start_sequence(_previous_summary, events) do
    events
    |> Enum.map(& &1.source_start_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.min()
  end

  defp source_end_sequence(events) do
    events
    |> Enum.map(& &1.source_end_sequence)
    |> Enum.reject(&is_nil/1)
    |> Enum.max()
  end

  defp ensure_memory_session(%Scope{} = scope, %MemorySession{tenant_id: tenant_id}) do
    if tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp schema_hash, do: :crypto.hash(:sha256, @schema_name)

  defp min_new_events(opts) do
    opts
    |> Keyword.get(:min_new_events)
    |> positive_integer(config_value(:async_min_events, @default_min_new_events))
  end

  defp max_events(opts) do
    opts
    |> Keyword.get(:max_events)
    |> positive_integer(config_value(:max_events, @default_max_events))
  end

  defp config_value(key, default) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:agent_memory, [])
    |> Keyword.get(:summary, [])
    |> Keyword.get(key, default)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp emit_summary_result(
         scope,
         memory_session,
         {:ok, %{attempt: attempt, summaries: summaries}},
         started_at
       ) do
    duration_ms = duration_ms(started_at)

    metadata =
      attempt_metadata(scope, attempt, memory_session)
      |> Map.merge(%{
        status: "succeeded",
        summary_count: length(summaries),
        summary_token_estimate:
          summaries |> Enum.map(&(&1.summary_token_estimate || 0)) |> Enum.sum(),
        latency_ms: duration_ms
      })

    MemoryTelemetry.execute(
      [:summary, :stop],
      %{
        summary_count: metadata.summary_count,
        summary_token_estimate: metadata.summary_token_estimate,
        latency_ms: duration_ms
      },
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:summary], metadata,
      reference_type: "agent_memory_reasoning_attempt",
      reference_id: attempt.id,
      idempotency_key: "agent_memory_summary:#{attempt.id}:succeeded"
    )
  end

  defp emit_summary_result(scope, memory_session, {:error, :no_new_events}, _started_at) do
    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "summary",
      status: "skipped",
      reason: "no_new_events",
      source_event_count: 0,
      summary_count: 0
    }

    MemoryTelemetry.execute(
      [:summary, :skip],
      %{source_event_count: 0, summary_count: 0},
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:summary], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_summary:#{memory_session.id}:no_new_events"
    )
  end

  defp emit_summary_result(scope, memory_session, {:error, reason}, started_at) do
    duration_ms = duration_ms(started_at)

    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "summary",
      status: "failed",
      error_type: safe_error_type(reason),
      latency_ms: duration_ms
    }

    MemoryTelemetry.execute([:summary, :exception], %{latency_ms: duration_ms}, metadata)

    MemoryTelemetry.record_usage(scope, [:summary], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_summary:#{memory_session.id}:failed"
    )
  end

  defp attempt_metadata(scope, attempt, memory_session) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: memory_session.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "summary",
      memory_product: "session_summary",
      provider: attempt.provider,
      model: attempt.model,
      schema_name: attempt.schema_name,
      schema_version: attempt.schema_version,
      source_start_sequence: attempt.source_start_sequence,
      source_end_sequence: attempt.source_end_sequence,
      source_event_count: length(attempt.source_event_ids || []),
      source_message_count: length(attempt.source_message_ids || []),
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      latency_ms: attempt.latency_ms || 0
    }
  end

  defp duration_ms(started_at), do: max(System.monotonic_time(:millisecond) - started_at, 0)

  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(%{errors: _errors}), do: "changeset"
  defp safe_error_type(_reason), do: "unknown"
end
