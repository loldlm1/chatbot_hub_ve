defmodule AgenticAssistantPlatformVe.AdminOperations.OperationsOverview do
  @moduledoc "Native aggregate operations, catalog, retention and queue health."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health, as: EmbeddingHealth
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  alias AgenticAssistantPlatformVe.Usage.Analytics
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters, as: AnalyticsFilters
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters
  alias Oban.Job

  def load(opts \\ []) when is_list(opts),
    do: load(Filters.default(Keyword.get(opts, :today, Date.utc_today())), opts)

  def load(%Filters{} = filters, opts) do
    analytics_filters = %AnalyticsFilters{
      date_from: filters.date_from,
      date_to: filters.date_to,
      tenant_id: filters.tenant_id
    }

    tenants =
      from(t in Tenant,
        order_by: [asc: t.name, asc: t.id],
        select: %{id: t.id, public_id: t.public_id, name: t.name, status: t.status}
      )
      |> Repo.all(log: false)

    from_at = DateTime.new!(filters.date_from, ~T[00:00:00], "Etc/UTC")
    before = DateTime.new!(Date.add(filters.date_to, 1), ~T[00:00:00], "Etc/UTC")

    counts =
      from(d in subquery(Dispatches.owned_query(:global)),
        where: d.sent_at >= ^from_at and d.sent_at < ^before,
        group_by: d.tenant_id,
        select:
          {d.tenant_id,
           %{
             sends: count(d.id),
             failed: filter(count(d.id), not is_nil(d.outcome) and d.outcome != "completed")
           }}
      )
      |> Repo.all(log: false)
      |> Map.new()

    rows =
      tenants
      |> Enum.filter(&(is_nil(filters.tenant_id) or &1.id == filters.tenant_id))
      |> Enum.map(fn t ->
        stats = Map.get(counts, t.id, %{sends: 0, failed: 0})

        health =
          cond do
            t.status != "active" -> :attention
            stats.failed > 0 -> :attention
            stats.sends == 0 -> :unknown
            true -> :healthy
          end

        Map.merge(t, %{health: health, sends: stats.sends, failed: stats.failed})
      end)
      |> Enum.filter(&(is_nil(filters.health) or to_string(&1.health) == filters.health))

    analytics =
      Analytics.global(
        analytics_filters,
        if(filters.health, do: [tenant_ids: Enum.map(rows, & &1.id)], else: [])
      )

    queue = queue_state()

    %{
      generated_at: Keyword.get(opts, :now, DateTime.utc_now(:second)),
      filters: filters,
      analytics: analytics,
      tenants: Enum.take(rows, 20),
      tenant_count: length(rows),
      filter_options: %{tenants: tenants},
      queue_state: queue,
      retention_backlog:
        Retention.backlog(if(filters.tenant_id, do: [tenant_id: filters.tenant_id], else: [])),
      embedding_runtime: EmbeddingHealth.runtime_summary(),
      overall_health:
        if(queue.failure_count > 0 or Enum.any?(rows, &(&1.health == :attention)),
          do: :attention,
          else:
            if(rows != [] and Enum.all?(rows, &(&1.health == :healthy)),
              do: :healthy,
              else: :unknown
            )
        ),
      data_state: analytics.data_state
    }
  end

  @spec job_counts() :: [map()]
  def job_counts do
    Job
    |> group_by([job], [job.queue, job.state])
    |> order_by([job], asc: job.queue, asc: job.state)
    |> select([job], %{queue: job.queue, state: job.state, count: count(job.id)})
    |> Repo.all()
  end

  @spec recent_failed_jobs(pos_integer()) :: [map()]
  def recent_failed_jobs(limit \\ 10) do
    Job
    |> where([job], job.state in ["retryable", "cancelled", "discarded"])
    |> order_by([job], desc: job.attempted_at, desc: job.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&safe_job/1)
  end

  defp queue_state do
    counts = job_counts()

    failure_count =
      counts
      |> Enum.filter(&(&1.state in ["retryable", "cancelled", "discarded"]))
      |> Enum.reduce(0, &(&1.count + &2))

    active_count =
      counts
      |> Enum.filter(&(&1.state in ["available", "scheduled", "executing", "retryable"]))
      |> Enum.reduce(0, &(&1.count + &2))

    %{
      counts: counts,
      failure_count: failure_count,
      active_count: active_count,
      state: if(failure_count > 0, do: :degraded, else: :healthy)
    }
  end

  defp safe_job(job),
    do:
      Map.take(job, [
        :id,
        :queue,
        :worker,
        :state,
        :attempt,
        :max_attempts,
        :inserted_at,
        :attempted_at
      ])
end
