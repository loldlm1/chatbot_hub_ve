defmodule AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker do
  @moduledoc """
  Prunes expired AgentMemory short-retention records.

  Pruning is tenant scoped and only deletes records with an explicit
  `expires_at` at or before the job timestamp. Durable memory without an
  expiration remains untouched.
  """

  use Oban.Worker, queue: :usage, max_attempts: 3

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Telemetry, as: MemoryTelemetry
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @job_kind "agent_memory_prune"

  @impl Oban.Worker
  def perform(%Oban.Job{id: job_id, args: args}) do
    now = prune_at(args)

    args
    |> tenant_scopes()
    |> Enum.each(&prune_scope(&1, now, job_id))

    :ok
  end

  def enqueue(args \\ %{}) do
    args
    |> Map.put_new("job_kind", @job_kind)
    |> new()
    |> Oban.insert()
  end

  defp tenant_scopes(%{"tenant_id" => tenant_id}) when is_integer(tenant_id) do
    tenant_id
    |> Tenants.get_tenant!()
    |> Tenants.scope_for_tenant()
    |> List.wrap()
  end

  defp tenant_scopes(_args) do
    Tenants.list_tenants()
    |> Enum.map(&Tenants.scope_for_tenant/1)
  end

  defp prune_scope(%Scope{} = scope, now, job_id) do
    started_at = System.monotonic_time(:millisecond)
    counts = AgentMemory.prune_expired(scope, now)
    pruned_count = counts |> Map.values() |> Enum.sum()
    duration_ms = max(System.monotonic_time(:millisecond) - started_at, 0)

    metadata =
      %{
        tenant_id: scope.tenant_id,
        operation: "prune",
        job_kind: @job_kind,
        job_id: job_id,
        queue: "usage",
        status: "succeeded",
        event_count: counts.events,
        observation_count: counts.observations,
        conclusion_count: counts.conclusions,
        peer_card_count: counts.peer_cards,
        summary_count: counts.session_summaries,
        context_manifest_count: counts.context_manifests,
        reasoning_attempt_count: counts.reasoning_attempts,
        pruned_count: pruned_count,
        latency_ms: duration_ms
      }

    MemoryTelemetry.execute(
      [:prune, :stop],
      %{pruned_count: pruned_count, latency_ms: duration_ms},
      metadata
    )

    MemoryTelemetry.record_usage(scope, [:prune], metadata,
      reference_type: "tenant",
      reference_id: scope.tenant_id,
      idempotency_key: prune_idempotency_key(scope, now, job_id)
    )
  end

  defp prune_at(%{"now" => value}) when is_binary(value), do: parse_datetime(value)
  defp prune_at(%{"prune_at" => value}) when is_binary(value), do: parse_datetime(value)
  defp prune_at(_args), do: DateTime.utc_now(:second)

  defp parse_datetime(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> DateTime.truncate(datetime, :second)
      {:error, _reason} -> DateTime.utc_now(:second)
    end
  end

  defp prune_idempotency_key(scope, now, nil) do
    "agent_memory_prune:#{scope.tenant_id}:#{DateTime.to_iso8601(now)}"
  end

  defp prune_idempotency_key(scope, _now, job_id) do
    "agent_memory_prune:#{scope.tenant_id}:#{job_id}"
  end
end
