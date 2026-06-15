defmodule AgenticAssistantPlatformVe.AdminOperations.OperationsOverview do
  @moduledoc """
  Global, aggregate-only read model for the admin operations landing page.

  All rows are bounded presentation data. Raw messages, prompts, provider
  payloads, credentials, and unfiltered metadata are excluded.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health, as: EmbeddingHealth
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Usage.DailyRollup
  alias Oban.Job

  @recent_limit 10
  @tenant_limit 12

  defstruct tenants: %{},
            api_keys: %{},
            catalog_products: %{},
            sync_runs: %{},
            rag_chunks: %{},
            embedding_runtime: %{},
            chat_sessions: %{},
            llm_attempts: %{},
            usage_rollups: %{},
            retention_backlog: %{},
            jobs: [],
            recent_failed_jobs: [],
            filters: nil,
            generated_at: nil,
            window: %{},
            overall_health: :unknown,
            metrics: %{},
            trends: [],
            alerts: [],
            affected_tenants: [],
            affected_tenant_count: 0,
            recent_events: [],
            queue_state: %{},
            dependencies: [],
            filter_options: %{},
            data_state: :empty,
            coverage: %{scope: :global, raw_content: :excluded}

  @type t :: %__MODULE__{}

  @spec load(keyword()) :: t()
  def load(opts \\ []) when is_list(opts) do
    today = Keyword.get(opts, :today, Date.utc_today())
    load(Filters.default(today), opts)
  end

  @spec load(Filters.t(), keyword()) :: t()
  def load(%Filters{} = filters, opts) when is_list(opts) do
    generated_at = Keyword.get(opts, :now, DateTime.utc_now(:second))
    all_tenants = tenant_rows()
    scoped_tenants = filter_tenant(all_tenants, filters.tenant_id)
    tenant_stats = attempt_stats_by_tenant(filters)
    recovery_stats = recovery_stats_by_tenant(filters)

    classified_tenants =
      Enum.map(scoped_tenants, fn tenant ->
        present_tenant(
          tenant,
          Map.get(tenant_stats, tenant.id, empty_attempt_stats()),
          Map.get(recovery_stats, tenant.id, empty_recovery_stats())
        )
      end)

    selected_tenants = filter_classified_tenants(classified_tenants, filters)
    selected_tenant_ids = Enum.map(selected_tenants, & &1.tenant_id)
    metrics = aggregate_metrics(selected_tenants)
    queue_state = queue_state()
    embedding_runtime = EmbeddingHealth.runtime_summary()
    retention_backlog = retention_backlog(filters)
    coverage = coverage(filters, metrics)
    dependencies = dependencies(embedding_runtime, queue_state, coverage)
    alerts = alerts(selected_tenants, metrics, queue_state, retention_backlog, dependencies)
    overall_health = overall_health(selected_tenants, alerts)

    %__MODULE__{
      tenants: count_by(Tenant, :status),
      api_keys: count_by(ApiKey, :status),
      catalog_products: count_by(ProductDocument, :catalog_status),
      sync_runs: count_by(SyncRun, :status),
      rag_chunks: count_by(Chunk, :embedding_status),
      embedding_runtime: embedding_runtime,
      chat_sessions: count_by(Session, :status),
      llm_attempts: count_by(Attempt, :status),
      usage_rollups: count_by(DailyRollup, :source),
      retention_backlog: retention_backlog,
      jobs: queue_state.counts,
      recent_failed_jobs: recent_failed_jobs(5),
      filters: filters,
      generated_at: generated_at,
      window: window(filters),
      overall_health: overall_health,
      metrics: metrics,
      trends: daily_trends(filters, selected_tenant_ids),
      alerts: alerts,
      affected_tenants: Enum.take(selected_tenants, @tenant_limit),
      affected_tenant_count: length(selected_tenants),
      recent_events: recent_failure_events(filters, selected_tenant_ids),
      queue_state: queue_state,
      dependencies: dependencies,
      filter_options: %{tenants: all_tenants},
      data_state:
        data_state(all_tenants, selected_tenants, filters, dependencies, overall_health),
      coverage: coverage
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

  defp tenant_rows do
    Tenant
    |> order_by([tenant], asc: tenant.name, asc: tenant.id)
    |> select([tenant], %{
      id: tenant.id,
      name: tenant.name,
      public_id: tenant.public_id,
      status: tenant.status,
      tier: tenant.tier
    })
    |> Repo.all()
  end

  defp filter_tenant(tenants, nil), do: tenants
  defp filter_tenant(tenants, tenant_id), do: Enum.filter(tenants, &(&1.id == tenant_id))

  defp attempt_stats_by_tenant(filters) do
    filters
    |> base_attempt_query()
    |> group_by([attempt], attempt.tenant_id)
    |> select([attempt], %{
      tenant_id: attempt.tenant_id,
      attempt_count: count(attempt.id),
      succeeded_attempt_count:
        fragment("sum(CASE WHEN ? = 'succeeded' THEN 1 ELSE 0 END)", attempt.status),
      failed_attempt_count:
        fragment("sum(CASE WHEN ? = 'failed' THEN 1 ELSE 0 END)", attempt.status),
      active_attempt_count:
        fragment(
          "sum(CASE WHEN ? IN ('started', 'retrying') THEN 1 ELSE 0 END)",
          attempt.status
        ),
      input_tokens: coalesce(sum(attempt.input_tokens), 0),
      output_tokens: coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0),
      provider_actual_cost_micros: coalesce(sum(attempt.provider_actual_cost_micros), 0),
      token_covered_attempts:
        fragment(
          "sum(CASE WHEN ? IS NOT NULL AND ? IS NOT NULL THEN 1 ELSE 0 END)",
          attempt.input_tokens,
          attempt.output_tokens
        ),
      actual_cost_covered_attempts:
        fragment(
          "sum(CASE WHEN ? IS NOT NULL THEN 1 ELSE 0 END)",
          attempt.provider_actual_cost_micros
        )
    })
    |> Repo.all()
    |> Map.new(&{&1.tenant_id, &1})
  end

  defp recovery_stats_by_tenant(filters) do
    session_states =
      filters
      |> base_attempt_query()
      |> group_by([attempt], [attempt.tenant_id, attempt.chat_session_id])
      |> select([attempt], %{
        tenant_id: attempt.tenant_id,
        chat_session_id: attempt.chat_session_id,
        failed_count: fragment("sum(CASE WHEN ? = 'failed' THEN 1 ELSE 0 END)", attempt.status),
        succeeded_count:
          fragment("sum(CASE WHEN ? = 'succeeded' THEN 1 ELSE 0 END)", attempt.status)
      })

    session_states
    |> subquery()
    |> then(fn states ->
      from(state in states,
        group_by: state.tenant_id,
        select: %{
          tenant_id: state.tenant_id,
          recovered_sessions:
            fragment(
              "sum(CASE WHEN ? > 0 AND ? > 0 THEN 1 ELSE 0 END)",
              state.failed_count,
              state.succeeded_count
            ),
          unrecovered_sessions:
            fragment(
              "sum(CASE WHEN ? > 0 AND ? = 0 THEN 1 ELSE 0 END)",
              state.failed_count,
              state.succeeded_count
            )
        }
      )
    end)
    |> Repo.all()
    |> Map.new(&{&1.tenant_id, &1})
  end

  defp base_attempt_query(filters) do
    {from_at, to_before} = window_datetimes(filters)

    Attempt
    |> where([attempt], attempt.inserted_at >= ^from_at)
    |> where([attempt], attempt.inserted_at < ^to_before)
    |> maybe_filter_attempt_tenant(filters.tenant_id)
  end

  defp maybe_filter_attempt_tenant(query, nil), do: query

  defp maybe_filter_attempt_tenant(query, tenant_id),
    do: where(query, [row], row.tenant_id == ^tenant_id)

  defp present_tenant(tenant, attempt_stats, recovery_stats) do
    health = tenant_health(tenant.status, attempt_stats, recovery_stats)
    recovery = recovery_state(attempt_stats, recovery_stats)

    %{
      tenant_id: tenant.id,
      tenant_name: tenant.name,
      tenant_public_id: tenant.public_id,
      tenant_status: tenant.status,
      tenant_tier: tenant.tier,
      health: health,
      recovery: recovery,
      attempt_count: attempt_stats.attempt_count,
      succeeded_attempt_count: attempt_stats.succeeded_attempt_count,
      failed_attempt_count: attempt_stats.failed_attempt_count,
      active_attempt_count: attempt_stats.active_attempt_count,
      recovered_sessions: recovery_stats.recovered_sessions,
      unrecovered_sessions: recovery_stats.unrecovered_sessions,
      input_tokens: attempt_stats.input_tokens,
      output_tokens: attempt_stats.output_tokens,
      estimated_cost_micros: attempt_stats.estimated_cost_micros,
      provider_actual_cost_micros: attempt_stats.provider_actual_cost_micros,
      token_covered_attempts: attempt_stats.token_covered_attempts,
      actual_cost_covered_attempts: attempt_stats.actual_cost_covered_attempts
    }
  end

  defp tenant_health(_status, _stats, %{unrecovered_sessions: count}) when count > 0,
    do: :critical

  defp tenant_health(status, _stats, _recovery) when status != "active", do: :attention

  defp tenant_health(_status, %{failed_attempt_count: count}, _recovery) when count > 0,
    do: :attention

  defp tenant_health(_status, %{attempt_count: 0}, _recovery), do: :unknown
  defp tenant_health(_status, _stats, _recovery), do: :healthy

  defp recovery_state(%{failed_attempt_count: 0}, _recovery), do: :no_failures

  defp recovery_state(_stats, %{recovered_sessions: recovered, unrecovered_sessions: unrecovered})
       when recovered > 0 and unrecovered > 0,
       do: :mixed

  defp recovery_state(_stats, %{unrecovered_sessions: unrecovered}) when unrecovered > 0,
    do: :unrecovered

  defp recovery_state(_stats, %{recovered_sessions: recovered}) when recovered > 0,
    do: :recovered

  defp recovery_state(_stats, _recovery), do: :no_failures

  defp filter_classified_tenants(tenants, filters) do
    tenants
    |> Enum.filter(fn tenant ->
      is_nil(filters.health) or Atom.to_string(tenant.health) == filters.health
    end)
    |> Enum.filter(fn tenant ->
      is_nil(filters.recovery) or Atom.to_string(tenant.recovery) == filters.recovery
    end)
    |> Enum.sort_by(fn tenant ->
      {health_rank(tenant.health), -tenant.unrecovered_sessions, -tenant.failed_attempt_count,
       String.downcase(tenant.tenant_name)}
    end)
  end

  defp health_rank(:critical), do: 0
  defp health_rank(:attention), do: 1
  defp health_rank(:unknown), do: 2
  defp health_rank(:healthy), do: 3

  defp aggregate_metrics(tenants) do
    Enum.reduce(
      tenants,
      %{
        tenant_count: 0,
        healthy_tenant_count: 0,
        attention_tenant_count: 0,
        critical_tenant_count: 0,
        unknown_tenant_count: 0,
        attempt_count: 0,
        succeeded_attempt_count: 0,
        failed_attempt_count: 0,
        active_attempt_count: 0,
        recovered_sessions: 0,
        unrecovered_sessions: 0,
        input_tokens: 0,
        output_tokens: 0,
        estimated_cost_micros: 0,
        provider_actual_cost_micros: 0,
        token_covered_attempts: 0,
        actual_cost_covered_attempts: 0
      },
      fn tenant, totals ->
        totals
        |> Map.update!(:tenant_count, &(&1 + 1))
        |> Map.update!(health_count_key(tenant.health), &(&1 + 1))
        |> add_metric(:attempt_count, tenant)
        |> add_metric(:succeeded_attempt_count, tenant)
        |> add_metric(:failed_attempt_count, tenant)
        |> add_metric(:active_attempt_count, tenant)
        |> add_metric(:recovered_sessions, tenant)
        |> add_metric(:unrecovered_sessions, tenant)
        |> add_metric(:input_tokens, tenant)
        |> add_metric(:output_tokens, tenant)
        |> add_metric(:estimated_cost_micros, tenant)
        |> add_metric(:provider_actual_cost_micros, tenant)
        |> add_metric(:token_covered_attempts, tenant)
        |> add_metric(:actual_cost_covered_attempts, tenant)
      end
    )
  end

  defp health_count_key(:healthy), do: :healthy_tenant_count
  defp health_count_key(:attention), do: :attention_tenant_count
  defp health_count_key(:critical), do: :critical_tenant_count
  defp health_count_key(:unknown), do: :unknown_tenant_count

  defp add_metric(totals, key, tenant),
    do: Map.update!(totals, key, &(&1 + Map.fetch!(tenant, key)))

  defp daily_trends(_filters, []), do: []

  defp daily_trends(filters, tenant_ids) do
    rows =
      filters
      |> base_attempt_query()
      |> where([attempt], attempt.tenant_id in ^tenant_ids)
      |> group_by([attempt], fragment("date(?)", attempt.inserted_at))
      |> order_by([attempt], asc: fragment("date(?)", attempt.inserted_at))
      |> select([attempt], %{
        date: type(fragment("date(?)", attempt.inserted_at), :date),
        attempt_count: count(attempt.id),
        failed_attempt_count:
          fragment("sum(CASE WHEN ? = 'failed' THEN 1 ELSE 0 END)", attempt.status),
        estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
      })
      |> Repo.all()
      |> Map.new(&{&1.date, &1})

    Date.range(filters.date_from, filters.date_to)
    |> Enum.map(fn date ->
      Map.get(rows, date, %{
        date: date,
        attempt_count: 0,
        failed_attempt_count: 0,
        estimated_cost_micros: 0
      })
    end)
  end

  defp recent_failure_events(_filters, []), do: []

  defp recent_failure_events(filters, tenant_ids) do
    events =
      filters
      |> base_attempt_query()
      |> where([attempt], attempt.tenant_id in ^tenant_ids)
      |> where([attempt], attempt.status == "failed")
      |> join(:inner, [attempt], tenant in Tenant, on: tenant.id == attempt.tenant_id)
      |> join(:inner, [attempt, _tenant], session in Session,
        on:
          session.tenant_id == attempt.tenant_id and
            session.id == attempt.chat_session_id
      )
      |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
      |> limit(^@recent_limit)
      |> select([attempt, tenant, session], %{
        attempt_id: attempt.id,
        tenant_id: tenant.id,
        tenant_name: tenant.name,
        tenant_public_id: tenant.public_id,
        session_public_id: session.public_id,
        workflow_phase: fragment("coalesce(?->>'workflow_phase', 'unknown')", attempt.metadata),
        route_id: fragment("?->>'route_id'", attempt.metadata),
        model: attempt.model,
        status: attempt.status,
        error_type: attempt.error_type,
        failure_category: fragment("?->>'failure_category'", attempt.metadata),
        contract_failure: fragment("?->>'contract_failure'", attempt.metadata),
        strict_schema_failure_category:
          fragment("?->>'strict_schema_failure_category'", attempt.metadata),
        response_retry_decision: fragment("?->>'response_retry_decision'", attempt.metadata),
        ordered_route_exhausted: fragment("?->>'ordered_route_exhausted'", attempt.metadata),
        terminal_failure_reason: fragment("?->>'terminal_failure_reason'", attempt.metadata),
        provider_correlation: fragment("?->'provider_correlation'", attempt.metadata),
        user_message_id: attempt.user_message_id,
        inserted_at: attempt.inserted_at
      })
      |> Repo.all()

    recovery_attempts = recovery_attempts(events, filters)

    Enum.map(events, fn event ->
      recovered = recovered_after?(event, recovery_attempts)

      event
      |> Map.put(:recovered, recovered)
      |> Map.put(:diagnosis, FailureDiagnosis.diagnose(event, recovered: recovered))
      |> Map.delete(:user_message_id)
    end)
  end

  defp recovery_attempts([], _filters), do: []

  defp recovery_attempts(events, _filters) do
    session_public_ids = Enum.map(events, & &1.session_public_id)
    tenant_ids = Enum.map(events, & &1.tenant_id)

    Attempt
    |> where([attempt], attempt.status == "succeeded")
    |> where([attempt], attempt.tenant_id in ^tenant_ids)
    |> join(:inner, [attempt], session in Session,
      on:
        session.tenant_id == attempt.tenant_id and
          session.id == attempt.chat_session_id
    )
    |> where([_attempt, session], session.public_id in ^session_public_ids)
    |> select([attempt, session], %{
      attempt_id: attempt.id,
      session_public_id: session.public_id,
      user_message_id: attempt.user_message_id,
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
  end

  defp recovered_after?(event, recovery_attempts) do
    Enum.any?(recovery_attempts, fn recovery ->
      recovery.session_public_id == event.session_public_id and
        recovery.user_message_id == event.user_message_id and
        later_attempt?(recovery, event)
    end)
  end

  defp later_attempt?(candidate, event) do
    case DateTime.compare(candidate.inserted_at, event.inserted_at) do
      :gt -> true
      :eq -> candidate.attempt_id > event.attempt_id
      :lt -> false
    end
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

  defp retention_backlog(%Filters{tenant_id: tenant_id}) when is_integer(tenant_id),
    do: Retention.backlog(tenant_id: tenant_id)

  defp retention_backlog(_filters), do: Retention.backlog()

  defp coverage(filters, metrics) do
    token_state = coverage_state(metrics.token_covered_attempts, metrics.attempt_count)

    actual_cost_state =
      coverage_state(metrics.actual_cost_covered_attempts, metrics.attempt_count)

    %{
      scope: if(filters.tenant_id, do: :tenant, else: :global),
      raw_content: :excluded,
      window: window(filters),
      attempts: %{source: :stored_attempt_snapshots, state: :available},
      tokens: %{
        state: token_state,
        covered_attempts: metrics.token_covered_attempts,
        total_attempts: metrics.attempt_count
      },
      provider_actual_cost: %{
        state: actual_cost_state,
        covered_attempts: metrics.actual_cost_covered_attempts,
        total_attempts: metrics.attempt_count
      },
      queue: %{scope: :global, tenant_filter_applied: false},
      embedding_runtime: %{scope: :global, tenant_filter_applied: false}
    }
  end

  defp coverage_state(_covered, 0), do: :empty
  defp coverage_state(covered, total) when covered >= total, do: :complete
  defp coverage_state(_covered, _total), do: :partial

  defp dependencies(embedding_runtime, queue_state, coverage) do
    embedding_state =
      cond do
        not embedding_runtime.semantic_expected -> :not_expected
        embedding_runtime.serving_running -> :healthy
        true -> :degraded
      end

    [
      %{
        key: :embedding_runtime,
        label: "Embedding runtime",
        state: embedding_state,
        detail:
          if(embedding_state == :degraded,
            do: "Semantic embeddings are expected but the serving process is not running.",
            else: "Global embedding runtime state."
          )
      },
      %{
        key: :queue,
        label: "Durable jobs",
        state: queue_state.state,
        detail: "Global Oban queue state; tenant filters do not narrow this dependency."
      },
      %{
        key: :provider_actual_cost,
        label: "Provider actual cost",
        state: coverage.provider_actual_cost.state,
        detail:
          "#{coverage.provider_actual_cost.covered_attempts}/#{coverage.provider_actual_cost.total_attempts} attempts include provider-actual cost."
      }
    ]
  end

  defp alerts(tenants, metrics, queue_state, retention_backlog, dependencies) do
    []
    |> maybe_add_alert(
      metrics.unrecovered_sessions > 0,
      %{
        key: :unrecovered_failures,
        severity: :failed,
        title: "Unrecovered LLM failures",
        message:
          "#{metrics.unrecovered_sessions} sessions have failed attempts without a stored success in the selected window.",
        target: first_tenant_target(tenants, :critical)
      }
    )
    |> maybe_add_alert(
      metrics.recovered_sessions > 0,
      %{
        key: :recovered_failures,
        severity: :warning,
        title: "Recovered provider failures",
        message:
          "#{metrics.recovered_sessions} sessions contain both failed and succeeded attempts in the selected window.",
        target: first_recovery_target(tenants)
      }
    )
    |> maybe_add_alert(
      queue_state.failure_count > 0,
      %{
        key: :queue_failures,
        severity: :warning,
        title: "Durable jobs need review",
        message:
          "#{queue_state.failure_count} retryable, cancelled, or discarded jobs are currently recorded.",
        target: %{type: :jobs}
      }
    )
    |> maybe_add_alert(
      retention_total(retention_backlog) > 0,
      %{
        key: :retention_backlog,
        severity: :warning,
        title: "Retention backlog is pending",
        message:
          "#{retention_total(retention_backlog)} expired bounded records are awaiting pruning.",
        target: %{type: :jobs}
      }
    )
    |> maybe_add_alert(
      Enum.any?(dependencies, &(&1.key == :embedding_runtime and &1.state == :degraded)),
      %{
        key: :embedding_runtime,
        severity: :failed,
        title: "Embedding runtime is degraded",
        message: "Semantic embeddings are configured but the serving process is unavailable.",
        target: nil
      }
    )
    |> maybe_add_alert(
      metrics.attempt_count > 0 and
        Enum.any?(dependencies, &(&1.key == :provider_actual_cost and &1.state == :partial)),
      %{
        key: :partial_cost_coverage,
        severity: :info,
        title: "Provider cost coverage is partial",
        message:
          "Estimated cost remains available; provider-actual cost is shown only where recorded.",
        target: %{type: :economics}
      }
    )
    |> case do
      [] ->
        [
          %{
            key: :healthy,
            severity: :healthy,
            title: "No priority operational issues",
            message: "No failed attempts or degraded monitored dependencies were found.",
            target: nil
          }
        ]

      rows ->
        rows
    end
  end

  defp maybe_add_alert(alerts, true, alert), do: alerts ++ [alert]
  defp maybe_add_alert(alerts, false, _alert), do: alerts

  defp first_tenant_target(tenants, health) do
    tenants
    |> Enum.find(&(&1.health == health))
    |> tenant_target()
  end

  defp first_recovery_target(tenants) do
    tenants
    |> Enum.find(&(&1.recovery in [:recovered, :mixed]))
    |> tenant_target()
  end

  defp tenant_target(nil), do: nil
  defp tenant_target(tenant), do: %{type: :tenant_llm_operations, tenant_id: tenant.tenant_id}

  defp overall_health([], alerts) do
    cond do
      Enum.any?(alerts, &(&1.severity == :failed)) -> :critical
      Enum.any?(alerts, &(&1.severity == :warning)) -> :attention
      true -> :unknown
    end
  end

  defp overall_health(tenants, alerts) do
    cond do
      Enum.any?(alerts, &(&1.severity == :failed)) -> :critical
      Enum.any?(tenants, &(&1.health == :attention)) -> :attention
      Enum.any?(alerts, &(&1.severity == :warning)) -> :attention
      Enum.all?(tenants, &(&1.health == :unknown)) -> :unknown
      true -> :healthy
    end
  end

  defp data_state([], _selected, _filters, dependencies, health) do
    if health in [:critical, :attention] or Enum.any?(dependencies, &(&1.state == :degraded)) do
      :degraded
    else
      :empty
    end
  end

  defp data_state(_all, [], filters, _dependencies, _health) do
    if Filters.active?(filters), do: :filtered_empty, else: :empty
  end

  defp data_state(_all, tenants, _filters, dependencies, _health) do
    health_states = tenants |> Enum.map(& &1.health) |> Enum.uniq()

    cond do
      Enum.any?(dependencies, &(&1.state == :degraded)) -> :degraded
      length(health_states) > 1 -> :mixed
      true -> :ready
    end
  end

  defp window(filters) do
    %{
      from: filters.date_from,
      to: filters.date_to,
      days: Date.diff(filters.date_to, filters.date_from) + 1,
      timezone: "UTC"
    }
  end

  defp window_datetimes(filters) do
    from_at = DateTime.new!(filters.date_from, ~T[00:00:00], "Etc/UTC")
    to_before = DateTime.new!(Date.add(filters.date_to, 1), ~T[00:00:00], "Etc/UTC")
    {from_at, to_before}
  end

  defp empty_attempt_stats do
    %{
      attempt_count: 0,
      succeeded_attempt_count: 0,
      failed_attempt_count: 0,
      active_attempt_count: 0,
      input_tokens: 0,
      output_tokens: 0,
      estimated_cost_micros: 0,
      provider_actual_cost_micros: 0,
      token_covered_attempts: 0,
      actual_cost_covered_attempts: 0
    }
  end

  defp empty_recovery_stats, do: %{recovered_sessions: 0, unrecovered_sessions: 0}

  defp retention_total(backlog) do
    backlog.expired_messages + backlog.stale_sessions + backlog.expired_workflow_state_snapshots
  end

  defp count_by(schema, field) do
    schema
    |> group_by([record], field(record, ^field))
    |> select([record], {field(record, ^field), count(record.id)})
    |> Repo.all()
    |> Map.new(fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp safe_job(%Job{} = job) do
    %{
      id: job.id,
      queue: job.queue,
      worker: job.worker,
      state: job.state,
      attempt: job.attempt,
      max_attempts: job.max_attempts,
      inserted_at: job.inserted_at,
      attempted_at: job.attempted_at,
      errors: Enum.map(job.errors || [], &safe_job_error/1)
    }
  end

  defp safe_job_error(error) when is_map(error) do
    %{
      "at" => Map.get(error, "at") || Map.get(error, :at),
      "attempt" => Map.get(error, "attempt") || Map.get(error, :attempt),
      "error" => safe_error_text(Map.get(error, "error") || Map.get(error, :error))
    }
  end

  defp safe_job_error(error), do: %{"error" => safe_error_text(inspect(error))}
  defp safe_error_text(nil), do: nil

  defp safe_error_text(error) when is_binary(error) do
    error
    |> String.replace(~r/(aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+)/, "[REDACTED_TOKEN]")
    |> String.replace(~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i, "\\1[REDACTED]")
    |> String.slice(0, 500)
  end

  defp safe_error_text(error), do: error |> inspect() |> safe_error_text()
end
