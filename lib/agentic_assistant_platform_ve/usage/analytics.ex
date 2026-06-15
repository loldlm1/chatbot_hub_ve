defmodule AgenticAssistantPlatformVe.Usage.Analytics do
  @moduledoc """
  Bounded global and tenant LLM analytics built from safe operational metadata.

  The read model never loads message content, prompt content, provider bodies,
  credentials, or unrestricted metadata. Every scan is constrained to a
  validated date window of at most 31 days.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.Chat.AttemptContextManifest
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  @recent_issue_limit 12
  @dimension_limit 20

  @earliest_reliable_dates %{
    attempts: ~D[2026-05-08],
    turns: ~D[2026-05-15],
    prompt_budget: ~D[2026-05-18],
    provider_timing: ~D[2026-05-24],
    provider_actual_cost: ~D[2026-06-01],
    memory_attribution: ~D[2026-06-03]
  }

  @type scope_kind :: :global | :tenant

  @spec global(Filters.t()) :: map()
  def global(%Filters{} = filters), do: load(:global, nil, validate_window!(filters))

  @spec tenant(Scope.t(), Filters.t()) :: map()
  def tenant(%Scope{} = scope, %Filters{} = filters) do
    filters =
      filters
      |> validate_window!()
      |> Map.merge(%{tenant_id: scope.tenant_id, fixed_tenant?: true})

    load(:tenant, scope, filters)
  end

  @spec earliest_reliable_dates() :: map()
  def earliest_reliable_dates, do: @earliest_reliable_dates

  defp load(scope_kind, scope, filters) do
    query = base_attempt_query(filters)
    summary_row = summary_row(query)
    cohorts = cohort_summary(query)
    attribution = attribution_summary(query)
    dimensions = dimensions(query, scope_kind)
    recent_issues = recent_issues(query, filters)

    %{
      contract: "llm_analytics_v1",
      scope: scope_kind,
      tenant_id: scope && scope.tenant_id,
      filters: filters,
      window: window(filters),
      summary: present_summary(summary_row, cohorts, attribution, query),
      trends: daily_trends(query, filters),
      dimensions: dimensions,
      recent_issues: recent_issues,
      coverage: coverage(summary_row, attribution, filters),
      data_state: data_state(summary_row.attempt_count, filters),
      raw_content_available?: false
    }
  end

  defp base_attempt_query(%Filters{} = filters) do
    {from_at, to_before} = window_datetimes(filters)

    Attempt
    |> where([attempt], attempt.inserted_at >= ^from_at and attempt.inserted_at < ^to_before)
    |> maybe_filter_tenant(filters.tenant_id)
    |> maybe_filter_phase(filters.phase)
    |> maybe_filter_model(filters.model)
    |> maybe_filter_route(filters.route)
    |> maybe_filter_outcome(filters.outcome)
    |> maybe_filter_diagnosis(filters.diagnosis)
  end

  defp summary_row(query) do
    query
    |> select([attempt], %{
      attempt_count: count(attempt.id),
      message_cohort_count: count(attempt.user_message_id, :distinct),
      succeeded_attempt_count: filter(count(attempt.id), attempt.status == "succeeded"),
      failed_attempt_count: filter(count(attempt.id), attempt.status == "failed"),
      retrying_attempt_count: filter(count(attempt.id), attempt.status == "retrying"),
      active_attempt_count: filter(count(attempt.id), attempt.status == "started"),
      fallback_attempt_count:
        filter(
          count(attempt.id),
          fragment(
            "CASE WHEN (?->>'ordered_route_index') ~ '^[0-9]+$' THEN (?->>'ordered_route_index')::integer ELSE 0 END > 0 OR ?->>'retry_policy' = 'ordered_route_fallback'",
            attempt.metadata,
            attempt.metadata,
            attempt.metadata
          )
        ),
      input_tokens: coalesce(sum(attempt.input_tokens), 0),
      output_tokens: coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0),
      provider_actual_cost_micros: coalesce(sum(attempt.provider_actual_cost_micros), 0),
      actual_cost_covered_attempts:
        filter(count(attempt.id), not is_nil(attempt.provider_actual_cost_micros)),
      wall_time_covered_attempts: filter(count(attempt.id), not is_nil(attempt.latency_ms)),
      wall_p50_ms:
        fragment("percentile_disc(0.50) WITHIN GROUP (ORDER BY ?)", attempt.latency_ms),
      wall_p95_ms:
        fragment("percentile_disc(0.95) WITHIN GROUP (ORDER BY ?)", attempt.latency_ms),
      provider_time_covered_attempts:
        fragment(
          "count(CASE WHEN (?->>'provider_elapsed_ms') ~ '^[0-9]+$' THEN 1 END)",
          attempt.metadata
        ),
      provider_p50_ms:
        fragment(
          "percentile_disc(0.50) WITHIN GROUP (ORDER BY CASE WHEN (?->>'provider_elapsed_ms') ~ '^[0-9]+$' THEN (?->>'provider_elapsed_ms')::bigint END)",
          attempt.metadata,
          attempt.metadata
        ),
      provider_p95_ms:
        fragment(
          "percentile_disc(0.95) WITHIN GROUP (ORDER BY CASE WHEN (?->>'provider_elapsed_ms') ~ '^[0-9]+$' THEN (?->>'provider_elapsed_ms')::bigint END)",
          attempt.metadata,
          attempt.metadata
        )
    })
    |> Repo.one!()
  end

  defp cohort_summary(query) do
    cohorts =
      query
      |> where([attempt], not is_nil(attempt.user_message_id))
      |> group_by([attempt], [attempt.tenant_id, attempt.user_message_id])
      |> select([attempt], %{
        tenant_id: attempt.tenant_id,
        user_message_id: attempt.user_message_id,
        first_pass_succeeded:
          fragment(
            "max(CASE WHEN ? = 1 AND ? = 'succeeded' THEN 1 ELSE 0 END)",
            attempt.attempt_number,
            attempt.status
          ),
        first_failure_number:
          fragment(
            "min(CASE WHEN ? IN ('failed', 'retrying') THEN ? END)",
            attempt.status,
            attempt.attempt_number
          ),
        first_success_number:
          fragment(
            "min(CASE WHEN ? = 'succeeded' THEN ? END)",
            attempt.status,
            attempt.attempt_number
          ),
        failed_count:
          fragment(
            "sum(CASE WHEN ? IN ('failed', 'retrying') THEN 1 ELSE 0 END)",
            attempt.status
          )
      })

    cohorts
    |> subquery()
    |> then(fn cohort ->
      from(row in cohort,
        select: %{
          cohort_count: count(row.user_message_id),
          first_pass_success_count:
            fragment("sum(CASE WHEN ? = 1 THEN 1 ELSE 0 END)", row.first_pass_succeeded),
          recovered_success_count:
            fragment(
              "sum(CASE WHEN ? IS NOT NULL AND ? IS NOT NULL AND ? > ? THEN 1 ELSE 0 END)",
              row.first_failure_number,
              row.first_success_number,
              row.first_success_number,
              row.first_failure_number
            ),
          terminal_failure_count:
            fragment(
              "sum(CASE WHEN ? IS NULL AND ? > 0 THEN 1 ELSE 0 END)",
              row.first_success_number,
              row.failed_count
            )
        }
      )
    end)
    |> Repo.one!()
  end

  defp attribution_summary(query) do
    query
    |> join(:left, [attempt], manifest in AttemptContextManifest,
      on:
        manifest.tenant_id == attempt.tenant_id and
          manifest.llm_attempt_id == attempt.id
    )
    |> select([attempt, manifest], %{
      attempt_count: count(attempt.id),
      manifest_covered_attempts: filter(count(attempt.id), not is_nil(manifest.id)),
      prompt_budget_covered_attempts:
        fragment(
          "count(CASE WHEN ? IS NOT NULL AND (? #>> '{prompt_window,hard_input_cap_tokens}') ~ '^[1-9][0-9]*$' THEN 1 END)",
          manifest.id,
          manifest.metadata
        ),
      prompt_budget_utilization_percent:
        fragment(
          "avg(CASE WHEN ? IS NOT NULL AND (? #>> '{prompt_window,hard_input_cap_tokens}') ~ '^[1-9][0-9]*$' THEN ? * 100.0 / ((? #>> '{prompt_window,hard_input_cap_tokens}')::numeric) END)",
          manifest.id,
          manifest.metadata,
          manifest.input_token_estimate,
          manifest.metadata
        ),
      memory_attributed_attempts:
        fragment(
          "count(CASE WHEN ? IS NOT NULL AND (? <> '{}'::jsonb OR jsonb_exists_any(?, ARRAY['agent_memory_summary', 'agent_memory_current_state', 'agent_memory_recall'])) THEN 1 END)",
          manifest.id,
          manifest.memory_snapshot,
          manifest.source_tokens
        ),
      memory_covered_attempts:
        fragment(
          "count(CASE WHEN ? IS NOT NULL AND ? >= TIMESTAMP '2026-06-03 00:00:00' THEN 1 END)",
          manifest.id,
          manifest.inserted_at
        )
    })
    |> Repo.one!()
  end

  defp present_summary(row, cohorts, attribution, query) do
    cohort_count = cohorts.cohort_count || 0
    first_pass_success_count = cohorts.first_pass_success_count || 0
    recovered_success_count = cohorts.recovered_success_count || 0
    terminal_failure_count = cohorts.terminal_failure_count || 0

    %{
      turn_count: filtered_turn_count(query),
      attempt_count: row.attempt_count,
      message_cohort_count: cohort_count,
      succeeded_attempt_count: row.succeeded_attempt_count,
      failed_attempt_count: row.failed_attempt_count,
      retrying_attempt_count: row.retrying_attempt_count,
      active_attempt_count: row.active_attempt_count,
      first_pass_success_count: first_pass_success_count,
      first_pass_success_percent: percentage(first_pass_success_count, cohort_count),
      recovered_success_count: recovered_success_count,
      recovered_success_percent:
        percentage(
          recovered_success_count,
          max(cohort_count - first_pass_success_count, 0)
        ),
      terminal_failure_count: terminal_failure_count,
      fallback_attempt_count: row.fallback_attempt_count,
      input_tokens: decimal(row.input_tokens),
      output_tokens: decimal(row.output_tokens),
      estimated_cost_micros: decimal(row.estimated_cost_micros),
      provider_actual_cost_micros: decimal(row.provider_actual_cost_micros),
      wall_p50_ms: integer(row.wall_p50_ms),
      wall_p95_ms: integer(row.wall_p95_ms),
      provider_p50_ms: integer(row.provider_p50_ms),
      provider_p95_ms: integer(row.provider_p95_ms),
      prompt_budget_utilization_percent:
        decimal_or_nil(attribution.prompt_budget_utilization_percent),
      prompt_budget_covered_attempts: attribution.prompt_budget_covered_attempts,
      memory_attributed_attempts: attribution.memory_attributed_attempts
    }
  end

  defp filtered_turn_count(query) do
    attempt_messages =
      query
      |> where([attempt], not is_nil(attempt.user_message_id))
      |> distinct([attempt], [attempt.tenant_id, attempt.user_message_id])
      |> select([attempt], %{
        tenant_id: attempt.tenant_id,
        user_message_id: attempt.user_message_id
      })

    Turn
    |> join(:inner, [turn], attempt in subquery(attempt_messages),
      on:
        attempt.tenant_id == turn.tenant_id and
          attempt.user_message_id == turn.user_message_id
    )
    |> Repo.aggregate(:count, :id)
  end

  defmacrop provider_failure_expression(attempt) do
    quote do
      fragment(
        """
        ? IN ('rate_limited', 'timeout', 'provider_timeout', 'provider_error', 'provider_unavailable', 'temporary_unavailable', 'capacity_limited')
        OR COALESCE(?->>'failure_category', '') IN ('rate_limited', 'provider_timeout', 'receive_timeout', 'transport_timeout', 'provider_408', 'provider_error', 'provider_unavailable', 'temporary_unavailable', 'capacity_limited')
        """,
        unquote(attempt).error_type,
        unquote(attempt).metadata
      )
    end
  end

  defmacrop workflow_failure_expression(attempt) do
    quote do
      fragment(
        """
        COALESCE(?->>'contract_failure', '') <> ''
        OR COALESCE(?->>'strict_schema_failure_category', '') <> ''
        OR COALESCE(?->>'failure_subcategory', '') <> ''
        OR COALESCE(?->>'failure_category', '') IN ('invalid_structured_output', 'structured_contract_failure', 'retry_economics', 'planner_memory_guard', 'planner_memory_guard_unavailable', 'grounding_validation')
        """,
        unquote(attempt).metadata,
        unquote(attempt).metadata,
        unquote(attempt).metadata,
        unquote(attempt).metadata
      )
    end
  end

  defmacrop retry_economics_stop_expression(attempt) do
    quote do
      fragment(
        """
        COALESCE(?->>'failure_category', '') = 'retry_economics'
        OR COALESCE(?->>'retry_economics', '') IN ('stop', 'failed_attempt_count_guard')
        """,
        unquote(attempt).metadata,
        unquote(attempt).metadata
      )
    end
  end

  defmacrop capability_gap_expression(attempt) do
    quote do
      fragment(
        """
        COALESCE(?->>'failure_subcategory', '') = 'unsupported_current_capability'
        OR COALESCE(?->>'capability_gap_recoverable', 'false') = 'true'
        OR COALESCE(?->>'capability_gap_recovered', 'false') = 'true'
        OR COALESCE(?->>'capability_gap_category', 'none') NOT IN ('', 'none', 'unavailable')
        OR COALESCE(?->>'capability_gap_recovery_reason', '') <> ''
        """,
        unquote(attempt).metadata,
        unquote(attempt).metadata,
        unquote(attempt).metadata,
        unquote(attempt).metadata,
        unquote(attempt).metadata
      )
    end
  end

  defp daily_trends(query, filters) do
    recovered_capability_gaps = daily_recovered_capability_gaps(query, filters)
    user_visible_turn_failures = daily_user_visible_turn_failures(query, filters)

    rows =
      query
      |> group_by([attempt], fragment("date(?)", attempt.inserted_at))
      |> order_by([attempt], asc: fragment("date(?)", attempt.inserted_at))
      |> select([attempt], %{
        date: type(fragment("date(?)", attempt.inserted_at), :date),
        attempts: count(attempt.id),
        succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
        failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
        provider_failures:
          filter(
            count(attempt.id),
            attempt.status in ["failed", "retrying"] and provider_failure_expression(attempt)
          ),
        workflow_failures:
          filter(
            count(attempt.id),
            attempt.status in ["failed", "retrying"] and workflow_failure_expression(attempt)
          ),
        retry_economics_stops:
          filter(count(attempt.id), retry_economics_stop_expression(attempt)),
        input_tokens: coalesce(sum(attempt.input_tokens), 0),
        output_tokens: coalesce(sum(attempt.output_tokens), 0),
        estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0),
        provider_actual_cost_micros: coalesce(sum(attempt.provider_actual_cost_micros), 0)
      })
      |> Repo.all()
      |> Map.new(fn row ->
        row =
          row
          |> Map.put(:recovered_capability_gaps, Map.get(recovered_capability_gaps, row.date, 0))
          |> Map.put(
            :user_visible_turn_failures,
            Map.get(user_visible_turn_failures, row.date, 0)
          )

        {row.date, present_trend(row)}
      end)

    Date.range(filters.date_from, filters.date_to)
    |> Enum.map(fn date ->
      Map.get(rows, date, %{
        date: date,
        attempts: 0,
        succeeded: 0,
        failed: 0,
        provider_failures: 0,
        workflow_failures: 0,
        recovered_capability_gaps: 0,
        user_visible_turn_failures: 0,
        retry_economics_stops: 0,
        input_tokens: Decimal.new(0),
        output_tokens: Decimal.new(0),
        estimated_cost_micros: Decimal.new(0),
        provider_actual_cost_micros: Decimal.new(0)
      })
    end)
  end

  defp present_trend(row) do
    row
    |> Map.update!(:input_tokens, &decimal/1)
    |> Map.update!(:output_tokens, &decimal/1)
    |> Map.update!(:estimated_cost_micros, &decimal/1)
    |> Map.update!(:provider_actual_cost_micros, &decimal/1)
  end

  defp daily_recovered_capability_gaps(query, filters) do
    {from_at, to_before} = window_datetimes(filters)

    failed_capability_gaps =
      query
      |> where([attempt], attempt.status in ["failed", "retrying"])
      |> where([attempt], capability_gap_expression(attempt))
      |> where([attempt], not is_nil(attempt.user_message_id))
      |> select([attempt], %{
        id: attempt.id,
        tenant_id: attempt.tenant_id,
        user_message_id: attempt.user_message_id,
        inserted_at: attempt.inserted_at
      })

    Attempt
    |> join(:inner, [success], failed in subquery(failed_capability_gaps),
      on:
        success.tenant_id == failed.tenant_id and
          success.user_message_id == failed.user_message_id and
          success.status == "succeeded" and
          (success.inserted_at > failed.inserted_at or
             (success.inserted_at == failed.inserted_at and success.id > failed.id))
    )
    |> where(
      [success, _failed],
      success.inserted_at >= ^from_at and success.inserted_at < ^to_before
    )
    |> group_by([_success, failed], fragment("date(?)", failed.inserted_at))
    |> select([_success, failed], {
      type(fragment("date(?)", failed.inserted_at), :date),
      count(failed.id, :distinct)
    })
    |> Repo.all()
    |> Map.new()
  end

  defp daily_user_visible_turn_failures(query, filters) do
    {from_at, to_before} = window_datetimes(filters)

    attempt_messages =
      query
      |> where([attempt], not is_nil(attempt.user_message_id))
      |> distinct([attempt], [attempt.tenant_id, attempt.user_message_id])
      |> select([attempt], %{
        tenant_id: attempt.tenant_id,
        user_message_id: attempt.user_message_id
      })

    Turn
    |> join(:inner, [turn], attempt in subquery(attempt_messages),
      on:
        attempt.tenant_id == turn.tenant_id and
          attempt.user_message_id == turn.user_message_id
    )
    |> where([turn, _attempt], turn.status == "failed")
    |> where([turn, _attempt], turn.inserted_at >= ^from_at and turn.inserted_at < ^to_before)
    |> group_by([turn, _attempt], fragment("date(?)", turn.inserted_at))
    |> select([turn, _attempt], {
      type(fragment("date(?)", turn.inserted_at), :date),
      count(turn.id, :distinct)
    })
    |> Repo.all()
    |> Map.new()
  end

  defp dimensions(query, scope_kind) do
    %{
      tenants: if(scope_kind == :global, do: tenant_dimensions(query), else: []),
      phases: grouped_dimension(query, :phase),
      models: grouped_dimension(query, :model),
      routes: grouped_dimension(query, :route),
      outcomes: grouped_dimension(query, :outcome),
      diagnoses: grouped_dimension(query, :diagnosis)
    }
  end

  defmacrop diagnosis_expression(attempt) do
    quote do
      fragment(
        """
        CASE
          WHEN ? = 'succeeded' THEN 'none'
          WHEN ? IN ('cancelled', 'superseded', 'stream_aborted', 'client_cancelled') THEN 'cancelled_or_superseded'
          WHEN ? IN ('unauthorized', 'payment_required', 'configuration_error', 'invalid_request', 'budget_exceeded', 'content_too_large', 'safety_blocked') THEN 'authorization_or_configuration'
          WHEN COALESCE(?, '') = 'unsupported_current_capability' OR COALESCE(?, 'false') = 'true' OR COALESCE(?, 'false') = 'true' OR COALESCE(?, 'none') NOT IN ('', 'none', 'unavailable') OR COALESCE(?, '') <> '' THEN 'capability_gap_routing'
          WHEN COALESCE(?, '') = 'unsupported_store_policy' OR ((COALESCE(?, '') ILIKE '%ground%' OR COALESCE(?, '') ILIKE '%ground%') AND COALESCE(?, '') = 'stop') THEN 'non_repairable_grounding'
          WHEN COALESCE(?, '') = 'retry_economics' OR COALESCE(?, '') IN ('stop', 'failed_attempt_count_guard') THEN 'retry_economics_stop'
          WHEN ? = 'rate_limited' OR ? = 'rate_limited' THEN 'provider_rate_limit'
          WHEN ? IN ('timeout', 'provider_timeout', 'receive_timeout', 'transport_timeout', 'provider_408') OR ? IN ('timeout', 'provider_timeout', 'receive_timeout', 'transport_timeout', 'provider_408') THEN 'provider_timeout'
          WHEN COALESCE(?, '') ILIKE '%ground%' OR COALESCE(?, '') ILIKE '%ground%' THEN 'grounding_validation'
          WHEN COALESCE(?, '') <> '' OR COALESCE(?, '') <> '' THEN 'structured_contract'
          WHEN COALESCE(?, '') IN ('tool', 'tool_orchestrator') OR COALESCE(?, '') ILIKE '%tool%' THEN 'tool_or_live_fact'
          WHEN COALESCE(?, '') IN ('compaction', 'memory') OR COALESCE(?, '') ILIKE '%memory%' OR COALESCE(?, '') ILIKE '%context%' THEN 'memory_or_context'
          WHEN COALESCE(?, 'false') = 'true' THEN 'route_exhausted'
          WHEN ? IN ('provider_error', 'provider_unavailable', 'temporary_unavailable', 'capacity_limited') THEN 'provider_transport'
          ELSE 'unknown'
        END
        """,
        unquote(attempt).status,
        unquote(attempt).error_type,
        unquote(attempt).error_type,
        fragment("?->>'failure_subcategory'", unquote(attempt).metadata),
        fragment("?->>'capability_gap_recoverable'", unquote(attempt).metadata),
        fragment("?->>'capability_gap_recovered'", unquote(attempt).metadata),
        fragment("?->>'capability_gap_category'", unquote(attempt).metadata),
        fragment("?->>'capability_gap_recovery_reason'", unquote(attempt).metadata),
        fragment("?->>'failure_subcategory'", unquote(attempt).metadata),
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'contract_failure'", unquote(attempt).metadata),
        fragment("?->>'retry_economics'", unquote(attempt).metadata),
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'retry_economics'", unquote(attempt).metadata),
        unquote(attempt).error_type,
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        unquote(attempt).error_type,
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'contract_failure'", unquote(attempt).metadata),
        fragment("?->>'strict_schema_failure_category'", unquote(attempt).metadata),
        fragment("?->>'contract_failure'", unquote(attempt).metadata),
        fragment("?->>'workflow_phase'", unquote(attempt).metadata),
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'workflow_phase'", unquote(attempt).metadata),
        fragment("?->>'failure_category'", unquote(attempt).metadata),
        fragment("?->>'contract_failure'", unquote(attempt).metadata),
        fragment("?->>'ordered_route_exhausted'", unquote(attempt).metadata),
        unquote(attempt).error_type
      )
    end
  end

  defp tenant_dimensions(query) do
    query
    |> join(:inner, [attempt], tenant in Tenant, on: tenant.id == attempt.tenant_id)
    |> group_by([_attempt, tenant], [tenant.id, tenant.name])
    |> select([attempt, tenant], %{
      key: tenant.id,
      label: tenant.name,
      attempts: count(attempt.id),
      succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
      failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
      tokens: coalesce(sum(attempt.input_tokens), 0) + coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
    })
    |> order_by([attempt, _tenant], desc: count(attempt.id))
    |> limit(^@dimension_limit)
    |> Repo.all()
    |> Enum.map(&present_dimension/1)
  end

  defp grouped_dimension(query, :phase) do
    query
    |> group_by(
      [attempt],
      fragment("coalesce(?->>'workflow_phase', 'unavailable')", attempt.metadata)
    )
    |> select([attempt], %{
      key: fragment("coalesce(?->>'workflow_phase', 'unavailable')", attempt.metadata),
      label: fragment("coalesce(?->>'workflow_phase', 'unavailable')", attempt.metadata),
      attempts: count(attempt.id),
      succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
      failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
      tokens: coalesce(sum(attempt.input_tokens), 0) + coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
    })
    |> dimension_rows()
  end

  defp grouped_dimension(query, :model) do
    grouped_string_dimension(query, :model)
  end

  defp grouped_dimension(query, :route) do
    query
    |> group_by([attempt], fragment("coalesce(?->>'route_id', 'unavailable')", attempt.metadata))
    |> select([attempt], %{
      key: fragment("coalesce(?->>'route_id', 'unavailable')", attempt.metadata),
      label: fragment("coalesce(?->>'route_id', 'unavailable')", attempt.metadata),
      attempts: count(attempt.id),
      succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
      failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
      tokens: coalesce(sum(attempt.input_tokens), 0) + coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
    })
    |> dimension_rows()
  end

  defp grouped_dimension(query, :outcome) do
    grouped_string_dimension(query, :status)
  end

  defp grouped_dimension(query, :diagnosis) do
    query
    |> group_by([attempt], diagnosis_expression(attempt))
    |> select([attempt], %{
      key: diagnosis_expression(attempt),
      label: diagnosis_expression(attempt),
      attempts: count(attempt.id),
      succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
      failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
      tokens: coalesce(sum(attempt.input_tokens), 0) + coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
    })
    |> dimension_rows()
  end

  defp grouped_string_dimension(query, field_name) do
    query
    |> group_by([attempt], field(attempt, ^field_name))
    |> select([attempt], %{
      key: field(attempt, ^field_name),
      label: field(attempt, ^field_name),
      attempts: count(attempt.id),
      succeeded: filter(count(attempt.id), attempt.status == "succeeded"),
      failed: filter(count(attempt.id), attempt.status in ["failed", "retrying"]),
      tokens: coalesce(sum(attempt.input_tokens), 0) + coalesce(sum(attempt.output_tokens), 0),
      estimated_cost_micros: coalesce(sum(attempt.estimated_cost_micros), 0)
    })
    |> dimension_rows()
  end

  defp dimension_rows(query) do
    query
    |> order_by([attempt], desc: count(attempt.id))
    |> limit(^@dimension_limit)
    |> Repo.all()
    |> Enum.map(&present_dimension/1)
  end

  defp present_dimension(row) do
    row
    |> Map.update!(:tokens, &decimal/1)
    |> Map.update!(:estimated_cost_micros, &decimal/1)
  end

  defp recent_issues(query, filters) do
    events =
      query
      |> where([attempt], attempt.status in ["failed", "retrying"])
      |> join(:inner, [attempt], tenant in Tenant, on: tenant.id == attempt.tenant_id)
      |> join(:inner, [attempt, _tenant], session in Session,
        on:
          session.tenant_id == attempt.tenant_id and
            session.id == attempt.chat_session_id
      )
      |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
      |> limit(^@recent_issue_limit)
      |> select([attempt, tenant, session], %{
        attempt_id: attempt.id,
        tenant_id: tenant.id,
        tenant_name: tenant.name,
        session_public_id: session.public_id,
        user_message_id: attempt.user_message_id,
        provider: attempt.provider,
        model: attempt.model,
        status: attempt.status,
        error_type: attempt.error_type,
        workflow_phase: fragment("?->>'workflow_phase'", attempt.metadata),
        route_id: fragment("?->>'route_id'", attempt.metadata),
        failure_category: fragment("?->>'failure_category'", attempt.metadata),
        failure_subcategory: fragment("?->>'failure_subcategory'", attempt.metadata),
        retry_economics: fragment("?->>'retry_economics'", attempt.metadata),
        capability_gap_recoverable:
          fragment("?->>'capability_gap_recoverable'", attempt.metadata),
        capability_gap_recovered: fragment("?->>'capability_gap_recovered'", attempt.metadata),
        capability_gap_category: fragment("?->>'capability_gap_category'", attempt.metadata),
        capability_gap_recovery_reason:
          fragment("?->>'capability_gap_recovery_reason'", attempt.metadata),
        contract_failure: fragment("?->>'contract_failure'", attempt.metadata),
        strict_schema_failure_category:
          fragment("?->>'strict_schema_failure_category'", attempt.metadata),
        response_retry_decision: fragment("?->>'response_retry_decision'", attempt.metadata),
        ordered_route_exhausted: fragment("?->>'ordered_route_exhausted'", attempt.metadata),
        terminal_failure_reason: fragment("?->>'terminal_failure_reason'", attempt.metadata),
        occurred_at: attempt.inserted_at
      })
      |> Repo.all()

    recoveries = recovery_attempts(events, filters)

    Enum.map(events, fn event ->
      recovered = recovered_after?(event, recoveries)

      event
      |> Map.put(:recovered, recovered)
      |> Map.put(:diagnosis, FailureDiagnosis.diagnose(event, recovered: recovered))
      |> Map.drop([:user_message_id])
    end)
  end

  defp recovery_attempts([], _filters), do: []

  defp recovery_attempts(events, filters) do
    {from_at, to_before} = window_datetimes(filters)
    tenant_ids = events |> Enum.map(& &1.tenant_id) |> Enum.uniq()

    message_ids =
      events |> Enum.map(& &1.user_message_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Attempt
    |> where([attempt], attempt.tenant_id in ^tenant_ids)
    |> where([attempt], attempt.user_message_id in ^message_ids)
    |> where([attempt], attempt.status == "succeeded")
    |> where([attempt], attempt.inserted_at >= ^from_at and attempt.inserted_at < ^to_before)
    |> select([attempt], %{
      attempt_id: attempt.id,
      tenant_id: attempt.tenant_id,
      user_message_id: attempt.user_message_id,
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
  end

  defp recovered_after?(event, recoveries) do
    Enum.any?(recoveries, fn recovery ->
      recovery.tenant_id == event.tenant_id and
        recovery.user_message_id == event.user_message_id and
        later?(recovery, event)
    end)
  end

  defp later?(candidate, event) do
    case DateTime.compare(candidate.inserted_at, event.occurred_at) do
      :gt -> true
      :eq -> candidate.attempt_id > event.attempt_id
      :lt -> false
    end
  end

  defp coverage(summary, attribution, filters) do
    [
      coverage_row(
        :attempt_outcomes,
        "Attempt outcomes",
        summary.attempt_count,
        summary.attempt_count,
        @earliest_reliable_dates.attempts,
        "Attempt status and retry cohorts within the selected window."
      ),
      coverage_row(
        :provider_actual_cost,
        "Provider actual cost",
        summary.actual_cost_covered_attempts,
        summary.attempt_count,
        @earliest_reliable_dates.provider_actual_cost,
        "Missing provider cost remains distinct from a recorded zero."
      ),
      coverage_row(
        :wall_time,
        "Wall time",
        summary.wall_time_covered_attempts,
        summary.attempt_count,
        @earliest_reliable_dates.attempts,
        "End-to-end attempt latency recorded by the Platform."
      ),
      coverage_row(
        :provider_time,
        "Provider time",
        summary.provider_time_covered_attempts,
        summary.attempt_count,
        @earliest_reliable_dates.provider_timing,
        "Provider-reported execution time; never substituted with wall time."
      ),
      coverage_row(
        :prompt_budget,
        "Prompt budget attribution",
        attribution.prompt_budget_covered_attempts,
        summary.attempt_count,
        @earliest_reliable_dates.prompt_budget,
        "Requires a safe manifest with a recorded hard input cap."
      ),
      coverage_row(
        :memory,
        "Memory participation",
        attribution.memory_covered_attempts,
        summary.attempt_count,
        @earliest_reliable_dates.memory_attribution,
        "Counts explicit safe memory attribution only; absence is not inferred."
      )
    ]
    |> maybe_mark_filtered_recovery(filters)
  end

  defp coverage_row(key, label, covered, total, earliest, detail) do
    %{
      key: key,
      label: label,
      covered: covered,
      total: total,
      state: coverage_state(covered, total),
      earliest_reliable_date: earliest,
      detail: detail
    }
  end

  defp maybe_mark_filtered_recovery(rows, %Filters{outcome: nil}), do: rows

  defp maybe_mark_filtered_recovery(rows, _filters) do
    rows ++
      [
        %{
          key: :recovery_filter,
          label: "Recovery cohort",
          covered: 0,
          total: 0,
          state: :partial,
          earliest_reliable_date: @earliest_reliable_dates.attempts,
          detail: "Outcome filtering narrows attempts before recovery cohorts are calculated."
        }
      ]
  end

  defp coverage_state(_covered, 0), do: :unavailable
  defp coverage_state(covered, total) when covered >= total, do: :complete
  defp coverage_state(covered, _total) when covered > 0, do: :partial
  defp coverage_state(_covered, _total), do: :unavailable

  defp data_state(0, filters) do
    if Filters.active?(filters), do: :filtered_empty, else: :empty
  end

  defp data_state(_count, _filters), do: :ready

  defp validate_window!(%Filters{} = filters) do
    days = Date.diff(filters.date_to, filters.date_from) + 1

    if days in 1..Filters.maximum_window_days() do
      filters
    else
      raise ArgumentError,
            "analytics window must contain 1 to #{Filters.maximum_window_days()} days"
    end
  end

  defp window(filters) do
    %{
      date_from: filters.date_from,
      date_to: filters.date_to,
      days: Date.diff(filters.date_to, filters.date_from) + 1,
      maximum_days: Filters.maximum_window_days(),
      timezone: "UTC"
    }
  end

  defp window_datetimes(filters) do
    {
      DateTime.new!(filters.date_from, ~T[00:00:00], "Etc/UTC"),
      filters.date_to |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
    }
  end

  defp maybe_filter_tenant(query, nil), do: query
  defp maybe_filter_tenant(query, tenant_id), do: where(query, [row], row.tenant_id == ^tenant_id)

  defp maybe_filter_phase(query, nil), do: query

  defp maybe_filter_phase(query, phase),
    do: where(query, [row], fragment("?->>'workflow_phase'", row.metadata) == ^phase)

  defp maybe_filter_model(query, nil), do: query
  defp maybe_filter_model(query, model), do: where(query, [row], row.model == ^model)

  defp maybe_filter_route(query, nil), do: query

  defp maybe_filter_route(query, route),
    do: where(query, [row], fragment("?->>'route_id'", row.metadata) == ^route)

  defp maybe_filter_outcome(query, nil), do: query
  defp maybe_filter_outcome(query, outcome), do: where(query, [row], row.status == ^outcome)

  defp maybe_filter_diagnosis(query, nil), do: query

  defp maybe_filter_diagnosis(query, diagnosis) do
    where(query, [attempt], diagnosis_expression(attempt) == ^diagnosis)
  end

  defp percentage(_numerator, 0), do: nil

  defp percentage(numerator, denominator) do
    numerator
    |> decimal()
    |> Decimal.mult(Decimal.new(100))
    |> Decimal.div(decimal(denominator))
    |> Decimal.round(1)
  end

  defp decimal(%Decimal{} = value), do: value
  defp decimal(value) when is_integer(value), do: Decimal.new(value)
  defp decimal(nil), do: Decimal.new(0)

  defp decimal(value) do
    case Decimal.cast(value) do
      {:ok, decimal} -> decimal
      :error -> Decimal.new(0)
    end
  end

  defp decimal_or_nil(nil), do: nil
  defp decimal_or_nil(value), do: value |> decimal() |> Decimal.round(1)

  defp integer(nil), do: nil
  defp integer(%Decimal{} = value), do: Decimal.to_integer(value)
  defp integer(value) when is_integer(value), do: value
end
