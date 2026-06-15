defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker do
  @moduledoc """
  Persists safe AgentMemory events for completed chat turns.

  The job arguments contain only tenant and turn IDs. Raw customer text,
  provider prompts, provider responses, credentials, and headers are never
  placed in Oban args.
  """

  use Oban.Worker, queue: :agent_memory, max_attempts: 3

  @job_kind "agent_memory_ingest_turn"

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.EventBuilder
  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.DeriveMemoryWorker
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id}})
      when is_integer(tenant_id) and is_integer(turn_id) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Chat.get_turn(scope, turn_id) do
      %Turn{status: "completed"} = turn ->
        ingest_completed_turn(scope, turn)

      %Turn{} = turn ->
        emit_skip(scope, turn, "turn_not_completed")
        :ok

      nil ->
        {:cancel, "Chat turn not found"}
    end
  end

  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "chat_turn_id" => turn_id}})
      when is_integer(tenant_id) and is_integer(turn_id) do
    perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id}})
  end

  def perform(%Oban.Job{}), do: {:cancel, "AgentMemory ingestion args missing"}

  def enqueue(tenant_id, turn_id) when is_integer(tenant_id) and is_integer(turn_id) do
    %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id, "job_kind" => @job_kind}
    |> new(
      unique: [
        period: 300,
        keys: [:memory_chat_turn_id],
        states: [:available, :scheduled, :executing, :completed]
      ]
    )
    |> Oban.insert()
  end

  defp ingest_completed_turn(%Scope{} = scope, %Turn{} = turn) do
    started_at = System.monotonic_time(:millisecond)

    result =
      with {:ok, memory_session} <- AgentMemory.upsert_session(scope, turn.session),
           {:ok, shopper_peer} <-
             AgentMemory.upsert_peer(scope, EventBuilder.shopper_peer_attrs(turn)),
           {:ok, assistant_peer} <-
             AgentMemory.upsert_peer(scope, EventBuilder.assistant_peer_attrs(turn)),
           {:ok, event_attrs} <-
             EventBuilder.build_turn_events(turn,
               shopper_peer: shopper_peer,
               assistant_peer: assistant_peer
             ),
           {:ok, event_count} <- append_events(scope, memory_session, event_attrs),
           {:ok, _job_or_skip} <- enqueue_derivation(scope, memory_session) do
        {:ok, memory_session, event_count}
      end

    case result do
      {:ok, memory_session, event_count} ->
        emit_stop(scope, turn, memory_session, event_count, started_at)
        :ok

      {:error, {:unsafe_metadata, _path}} ->
        emit_failure(scope, turn, "unsafe_metadata", started_at)
        {:cancel, "AgentMemory event builder rejected unsafe metadata"}

      {:error, :turn_not_completed} ->
        emit_skip(scope, turn, "turn_not_completed")
        :ok

      {:error, :invalid_turn} ->
        emit_failure(scope, turn, "invalid_turn", started_at)
        {:cancel, "AgentMemory event builder rejected invalid turn"}

      {:error, reason} ->
        emit_failure(scope, turn, safe_error_type(reason), started_at)
        {:error, reason}
    end
  end

  defp append_events(%Scope{} = scope, memory_session, event_attrs) do
    Enum.reduce_while(event_attrs, {:ok, 0}, fn attrs, {:ok, count} ->
      case AgentMemory.append_event(scope, memory_session, attrs) do
        {:ok, _event} -> {:cont, {:ok, count + 1}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp enqueue_derivation(%Scope{} = scope, memory_session) do
    if AgenticAssistantPlatformVe.AgentMemory.Deriver.enabled?() do
      DeriveMemoryWorker.enqueue(scope.tenant_id, memory_session.id)
    else
      {:ok, :disabled}
    end
  end

  defp emit_stop(scope, turn, memory_session, event_count, started_at) do
    duration_ms = duration_ms(started_at)

    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: turn.chat_session_id,
      agent_memory_session_id: memory_session.id,
      operation: "ingest",
      job_kind: @job_kind,
      status: "succeeded",
      event_count: event_count,
      latency_ms: duration_ms
    }

    MemoryTelemetry.execute(
      [:ingest, :stop],
      %{duration_ms: duration_ms, event_count: event_count},
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:ingest], metadata,
      reference_id: memory_session.id,
      idempotency_key: "agent_memory_ingest:#{turn.id}:succeeded"
    )
  end

  defp emit_skip(scope, turn, reason) do
    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: turn.chat_session_id,
      operation: "ingest",
      job_kind: @job_kind,
      status: "skipped",
      reason: reason,
      event_count: 0
    }

    MemoryTelemetry.execute([:ingest, :skip], %{event_count: 0}, metadata)

    MemoryTelemetry.record_usage(scope, [:ingest], metadata,
      reference_type: "chat_turn",
      reference_id: turn.id,
      idempotency_key: "agent_memory_ingest:#{turn.id}:skipped"
    )
  end

  defp emit_failure(scope, turn, error_type, started_at) do
    duration_ms = duration_ms(started_at)

    metadata = %{
      tenant_id: scope.tenant_id,
      chat_session_id: turn.chat_session_id,
      operation: "ingest",
      job_kind: @job_kind,
      status: "failed",
      error_type: error_type,
      latency_ms: duration_ms
    }

    MemoryTelemetry.execute([:ingest, :exception], %{duration_ms: duration_ms}, metadata)

    MemoryTelemetry.record_usage(scope, [:ingest], metadata,
      reference_type: "chat_turn",
      reference_id: turn.id,
      idempotency_key: "agent_memory_ingest:#{turn.id}:failed"
    )
  end

  defp duration_ms(started_at), do: max(System.monotonic_time(:millisecond) - started_at, 0)

  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(%{errors: _errors}), do: "changeset"
  defp safe_error_type(_reason), do: "unknown"
end
