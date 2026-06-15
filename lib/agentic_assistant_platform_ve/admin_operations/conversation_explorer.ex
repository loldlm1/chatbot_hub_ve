defmodule AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer do
  @moduledoc """
  Tenant-scoped, aggregate-only conversation list read model.

  The query intentionally excludes message bodies, provider payloads, session
  metadata, anonymous references, and error details.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.AdminOperations.Filters.Cursor
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  defmodule Row do
    @moduledoc false

    defstruct [
      :session_public_id,
      :session_status,
      :outcome,
      :recovered,
      :turn_count,
      :attempt_count,
      :failure_count,
      :diagnosis,
      :last_activity_at,
      :average_latency_ms,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros
    ]
  end

  defmodule Page do
    @moduledoc false

    defstruct [:number, :size, :has_more, :next_cursor]
  end

  defstruct rows: [],
            filters: %Filters{},
            page: nil,
            data_state: :empty,
            coverage: %{
              scope: :tenant,
              raw_content: :excluded,
              diagnosis: :derived_when_available
            }

  @type t :: %__MODULE__{}

  @spec list(Scope.t(), Filters.t()) :: t()
  # sobelow_skip ["SQL.Query"]
  def list(%Scope{} = scope, %Filters{} = filters) do
    fetched_rows = Repo.all(query(scope, filters))
    has_more = length(fetched_rows) > filters.page_size
    selected_rows = Enum.take(fetched_rows, filters.page_size)
    rows = Enum.map(selected_rows, &to_row/1)

    %__MODULE__{
      rows: rows,
      filters: filters,
      page: %Page{
        number: filters.page,
        size: filters.page_size,
        has_more: has_more,
        next_cursor: next_cursor(selected_rows, has_more)
      },
      data_state: data_state(rows, filters)
    }
  end

  @doc false
  @spec query(Scope.t(), Filters.t()) :: Ecto.Query.t()
  def query(%Scope{} = scope, %Filters{} = filters) do
    attempts = attempt_stats_query(scope)
    latest_failures = latest_failure_query(scope)
    matching_attempts = matching_attempts_query(scope, filters)
    turns = turn_stats_query(scope)

    Session
    |> where([session], session.tenant_id == ^scope.tenant_id)
    |> apply_session_filters(filters)
    |> join(:left, [session], turn_stats in subquery(turns),
      on:
        turn_stats.tenant_id == session.tenant_id and
          turn_stats.chat_session_id == session.id
    )
    |> join(:left, [session, _turn_stats], attempt_stats in subquery(attempts),
      on:
        attempt_stats.tenant_id == session.tenant_id and
          attempt_stats.chat_session_id == session.id
    )
    |> join(
      :left,
      [session, _turn_stats, _attempt_stats],
      matching_attempt in subquery(matching_attempts),
      on:
        matching_attempt.tenant_id == session.tenant_id and
          matching_attempt.chat_session_id == session.id
    )
    |> join(
      :left,
      [session, _turn_stats, _attempt_stats, _matching_attempt],
      latest_failure in subquery(latest_failures),
      on:
        latest_failure.tenant_id == session.tenant_id and
          latest_failure.chat_session_id == session.id
    )
    |> apply_date_filters(filters)
    |> apply_attempt_presence_filter(filters)
    |> apply_outcome_filter(filters)
    |> apply_metric_filters(filters)
    |> apply_cursor(filters)
    |> apply_sort(filters)
    |> apply_pagination(filters)
    |> select([session, turn_stats, attempt_stats, _matching_attempt, latest_failure], %{
      session_id: session.id,
      session_public_id: session.public_id,
      session_status: session.status,
      last_activity_at: session.last_seen_at,
      turn_count: fragment("COALESCE(?, 0)", turn_stats.turn_count),
      completed_turn_count: fragment("COALESCE(?, 0)", turn_stats.completed_turn_count),
      failed_turn_count: fragment("COALESCE(?, 0)", turn_stats.failed_turn_count),
      cancelled_turn_count: fragment("COALESCE(?, 0)", turn_stats.cancelled_turn_count),
      attempt_count: fragment("COALESCE(?, 0)", attempt_stats.attempt_count),
      failed_attempt_count: fragment("COALESCE(?, 0)", attempt_stats.failed_attempt_count),
      succeeded_attempt_count: fragment("COALESCE(?, 0)", attempt_stats.succeeded_attempt_count),
      average_latency_ms: attempt_stats.average_latency_ms,
      input_tokens: fragment("COALESCE(?, 0)", attempt_stats.input_tokens),
      output_tokens: fragment("COALESCE(?, 0)", attempt_stats.output_tokens),
      estimated_cost_micros: fragment("COALESCE(?, 0)", attempt_stats.estimated_cost_micros),
      failure_status: latest_failure.status,
      failure_error_type: latest_failure.error_type,
      failure_category: latest_failure.failure_category,
      contract_failure: latest_failure.contract_failure,
      strict_schema_failure_category: latest_failure.strict_schema_failure_category,
      failure_workflow_phase: latest_failure.workflow_phase,
      response_retry_decision: latest_failure.response_retry_decision,
      ordered_route_exhausted: latest_failure.ordered_route_exhausted,
      terminal_failure_reason: latest_failure.terminal_failure_reason,
      provider_correlation: latest_failure.provider_correlation,
      failure_recovered: latest_failure.recovered
    })
  end

  defp turn_stats_query(%Scope{} = scope) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id)
    |> group_by([turn], [turn.tenant_id, turn.chat_session_id])
    |> select([turn], %{
      tenant_id: turn.tenant_id,
      chat_session_id: turn.chat_session_id,
      turn_count: count(turn.id),
      completed_turn_count:
        fragment("SUM(CASE WHEN ? = 'completed' THEN 1 ELSE 0 END)", turn.status),
      failed_turn_count: fragment("SUM(CASE WHEN ? = 'failed' THEN 1 ELSE 0 END)", turn.status),
      cancelled_turn_count:
        fragment("SUM(CASE WHEN ? = 'cancelled' THEN 1 ELSE 0 END)", turn.status)
    })
  end

  defp attempt_stats_query(%Scope{} = scope) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> group_by([attempt], [attempt.tenant_id, attempt.chat_session_id])
    |> select([attempt], %{
      tenant_id: attempt.tenant_id,
      chat_session_id: attempt.chat_session_id,
      attempt_count: count(attempt.id),
      failed_attempt_count:
        fragment(
          "SUM(CASE WHEN ? IN ('failed', 'retrying') THEN 1 ELSE 0 END)",
          attempt.status
        ),
      succeeded_attempt_count:
        fragment("SUM(CASE WHEN ? = 'succeeded' THEN 1 ELSE 0 END)", attempt.status),
      average_latency_ms: avg(attempt.latency_ms),
      input_tokens: sum(attempt.input_tokens),
      output_tokens: sum(attempt.output_tokens),
      estimated_cost_micros: sum(attempt.estimated_cost_micros)
    })
  end

  defp latest_failure_query(%Scope{} = scope) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id and attempt.status == "failed")
    |> order_by(
      [attempt],
      asc: attempt.tenant_id,
      asc: attempt.chat_session_id,
      desc: attempt.inserted_at,
      desc: attempt.id
    )
    |> distinct([attempt], [attempt.tenant_id, attempt.chat_session_id])
    |> select([attempt], %{
      tenant_id: attempt.tenant_id,
      chat_session_id: attempt.chat_session_id,
      status: attempt.status,
      error_type: attempt.error_type,
      failure_category: fragment("?->>'failure_category'", attempt.metadata),
      contract_failure: fragment("?->>'contract_failure'", attempt.metadata),
      strict_schema_failure_category:
        fragment("?->>'strict_schema_failure_category'", attempt.metadata),
      workflow_phase: fragment("?->>'workflow_phase'", attempt.metadata),
      response_retry_decision: fragment("?->>'response_retry_decision'", attempt.metadata),
      ordered_route_exhausted: fragment("?->>'ordered_route_exhausted'", attempt.metadata),
      terminal_failure_reason: fragment("?->>'terminal_failure_reason'", attempt.metadata),
      provider_correlation: fragment("?->'provider_correlation'", attempt.metadata),
      recovered:
        fragment(
          """
          EXISTS (
            SELECT 1
            FROM llm_attempts AS recovery
            WHERE recovery.tenant_id = ?
              AND recovery.chat_session_id = ?
              AND recovery.user_message_id = ?
              AND recovery.status = 'succeeded'
              AND (
                recovery.inserted_at > ?
                OR (recovery.inserted_at = ? AND recovery.id > ?)
              )
          )
          """,
          attempt.tenant_id,
          attempt.chat_session_id,
          attempt.user_message_id,
          attempt.inserted_at,
          attempt.inserted_at,
          attempt.id
        )
    })
  end

  defp matching_attempts_query(%Scope{} = scope, %Filters{} = filters) do
    query =
      Attempt
      |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
      |> select([attempt], %{
        tenant_id: attempt.tenant_id,
        chat_session_id: attempt.chat_session_id
      })
      |> distinct(true)

    if Filters.attempt_filters?(filters) do
      apply_attempt_filters(query, filters)
    else
      where(query, [attempt], false)
    end
  end

  defp apply_attempt_filters(query, %Filters{} = filters) do
    query
    |> maybe_where(filters.phase, fn query, phase ->
      where(query, [attempt], fragment("?->>'workflow_phase' = ?", attempt.metadata, ^phase))
    end)
    |> maybe_where(filters.route, fn query, route ->
      where(
        query,
        [attempt],
        fragment(
          "COALESCE(?->>'route_id', ?->>'route', ?->>'requested_route') = ?",
          attempt.metadata,
          attempt.metadata,
          attempt.metadata,
          ^route
        )
      )
    end)
    |> maybe_where(filters.model, fn query, model ->
      where(query, [attempt], attempt.model == ^model)
    end)
    |> maybe_where(filters.diagnosis, fn query, diagnosis ->
      where(
        query,
        [attempt],
        fragment(
          "COALESCE(?->>'diagnosis', ?->>'failure_category') = ?",
          attempt.metadata,
          attempt.metadata,
          ^diagnosis
        )
      )
    end)
  end

  defp apply_date_filters(query, %Filters{} = filters) do
    query
    |> maybe_where(filters.date_from, fn query, date ->
      where(query, [session], session.last_seen_at >= ^beginning_of_day(date))
    end)
    |> maybe_where(filters.date_to, fn query, date ->
      where(query, [session], session.last_seen_at < ^beginning_of_next_day(date))
    end)
  end

  defp apply_session_filters(query, %Filters{} = filters) do
    query
    |> maybe_where(filters.session_public_id, fn query, public_id ->
      where(query, [session], session.public_id == ^public_id)
    end)
    |> maybe_where(filters.session_status, fn query, status ->
      where(query, [session], session.status == ^status)
    end)
  end

  defp apply_attempt_presence_filter(query, %Filters{} = filters) do
    if Filters.attempt_filters?(filters) do
      where(
        query,
        [_session, _turn_stats, _attempt_stats, matching_attempt],
        not is_nil(matching_attempt.chat_session_id)
      )
    else
      query
    end
  end

  defp apply_outcome_filter(query, %Filters{outcome: nil}), do: query

  defp apply_outcome_filter(query, %Filters{outcome: "recovered"}) do
    where(
      query,
      [_session, _turn_stats, attempt_stats],
      fragment("COALESCE(?, 0) > 0", attempt_stats.failed_attempt_count) and
        fragment("COALESCE(?, 0) > 0", attempt_stats.succeeded_attempt_count)
    )
  end

  defp apply_outcome_filter(query, %Filters{outcome: "failed"}) do
    where(
      query,
      [_session, turn_stats, attempt_stats],
      (fragment("COALESCE(?, 0) > 0", turn_stats.failed_turn_count) or
         fragment("COALESCE(?, 0) > 0", attempt_stats.failed_attempt_count)) and
        fragment("COALESCE(?, 0) = 0", attempt_stats.succeeded_attempt_count)
    )
  end

  defp apply_outcome_filter(query, %Filters{outcome: "succeeded"}) do
    where(
      query,
      [_session, turn_stats, attempt_stats],
      (fragment("COALESCE(?, 0) > 0", turn_stats.completed_turn_count) or
         fragment("COALESCE(?, 0) > 0", attempt_stats.succeeded_attempt_count)) and
        fragment("COALESCE(?, 0) = 0", attempt_stats.failed_attempt_count)
    )
  end

  defp apply_outcome_filter(query, %Filters{outcome: "active"}) do
    where(query, [session], session.status == "active")
  end

  defp apply_outcome_filter(query, %Filters{outcome: "cancelled"}) do
    where(
      query,
      [_session, turn_stats],
      fragment("COALESCE(?, 0) > 0", turn_stats.cancelled_turn_count)
    )
  end

  defp apply_outcome_filter(query, %Filters{outcome: "unknown"}) do
    where(
      query,
      [_session, turn_stats, attempt_stats],
      fragment("COALESCE(?, 0) = 0", turn_stats.turn_count) and
        fragment("COALESCE(?, 0) = 0", attempt_stats.attempt_count)
    )
  end

  defp apply_metric_filters(query, %Filters{} = filters) do
    query
    |> maybe_where(filters.min_tokens, fn query, minimum ->
      where(
        query,
        [_session, _turn_stats, attempt_stats],
        fragment(
          "COALESCE(?, 0) + COALESCE(?, 0) >= ?",
          attempt_stats.input_tokens,
          attempt_stats.output_tokens,
          ^minimum
        )
      )
    end)
    |> maybe_where(filters.max_tokens, fn query, maximum ->
      where(
        query,
        [_session, _turn_stats, attempt_stats],
        fragment(
          "COALESCE(?, 0) + COALESCE(?, 0) <= ?",
          attempt_stats.input_tokens,
          attempt_stats.output_tokens,
          ^maximum
        )
      )
    end)
    |> maybe_where(filters.min_cost_micros, fn query, minimum ->
      where(
        query,
        [_session, _turn_stats, attempt_stats],
        fragment("COALESCE(?, 0) >= ?", attempt_stats.estimated_cost_micros, ^minimum)
      )
    end)
    |> maybe_where(filters.max_cost_micros, fn query, maximum ->
      where(
        query,
        [_session, _turn_stats, attempt_stats],
        fragment("COALESCE(?, 0) <= ?", attempt_stats.estimated_cost_micros, ^maximum)
      )
    end)
  end

  defp apply_cursor(query, %Filters{cursor: nil}), do: query

  defp apply_cursor(query, %Filters{
         cursor: %Cursor{occurred_at: occurred_at, id: id},
         sort: "oldest"
       }) do
    where(
      query,
      [session],
      session.last_seen_at > ^occurred_at or
        (session.last_seen_at == ^occurred_at and session.id > ^id)
    )
  end

  defp apply_cursor(query, %Filters{
         cursor: %Cursor{occurred_at: occurred_at, id: id}
       }) do
    where(
      query,
      [session],
      session.last_seen_at < ^occurred_at or
        (session.last_seen_at == ^occurred_at and session.id < ^id)
    )
  end

  defp apply_sort(query, %Filters{sort: "oldest"}) do
    order_by(query, [session], asc: session.last_seen_at, asc: session.id)
  end

  defp apply_sort(query, %Filters{sort: "latency_desc"}) do
    order_by(
      query,
      [session, _turn_stats, attempt_stats],
      desc_nulls_last: attempt_stats.average_latency_ms,
      desc: session.last_seen_at,
      desc: session.id
    )
  end

  defp apply_sort(query, %Filters{sort: "tokens_desc"}) do
    order_by(
      query,
      [session, _turn_stats, attempt_stats],
      desc:
        fragment(
          "COALESCE(?, 0) + COALESCE(?, 0)",
          attempt_stats.input_tokens,
          attempt_stats.output_tokens
        ),
      desc: session.last_seen_at,
      desc: session.id
    )
  end

  defp apply_sort(query, %Filters{sort: "cost_desc"}) do
    order_by(
      query,
      [session, _turn_stats, attempt_stats],
      desc_nulls_last: attempt_stats.estimated_cost_micros,
      desc: session.last_seen_at,
      desc: session.id
    )
  end

  defp apply_sort(query, %Filters{}) do
    order_by(query, [session], desc: session.last_seen_at, desc: session.id)
  end

  defp apply_pagination(query, %Filters{cursor: %Cursor{}, page_size: page_size}) do
    limit(query, ^(page_size + 1))
  end

  defp apply_pagination(query, %Filters{page: page, page_size: page_size}) do
    query
    |> offset(^((page - 1) * page_size))
    |> limit(^(page_size + 1))
  end

  defp maybe_where(query, nil, _fun), do: query
  defp maybe_where(query, value, fun), do: fun.(query, value)

  defp beginning_of_day(%Date{} = date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")

  defp beginning_of_next_day(%Date{} = date) do
    date
    |> Date.add(1)
    |> beginning_of_day()
  end

  defp to_row(row) do
    failure_count = row.failed_turn_count + row.failed_attempt_count
    recovered = row.failure_recovered || false

    %Row{
      session_public_id: row.session_public_id,
      session_status: row.session_status,
      outcome: outcome(row, recovered),
      recovered: recovered,
      turn_count: row.turn_count,
      attempt_count: row.attempt_count,
      failure_count: failure_count,
      diagnosis:
        FailureDiagnosis.diagnose(
          %{
            status: row.failure_status,
            error_type: row.failure_error_type,
            failure_category: row.failure_category,
            contract_failure: row.contract_failure,
            strict_schema_failure_category: row.strict_schema_failure_category,
            workflow_phase: row.failure_workflow_phase,
            response_retry_decision: row.response_retry_decision,
            ordered_route_exhausted: row.ordered_route_exhausted,
            terminal_failure_reason: row.terminal_failure_reason,
            provider_correlation: row.provider_correlation
          },
          recovered: recovered
        ),
      last_activity_at: row.last_activity_at,
      average_latency_ms: normalize_average(row.average_latency_ms),
      input_tokens: row.input_tokens,
      output_tokens: row.output_tokens,
      estimated_cost_micros: row.estimated_cost_micros
    }
  end

  defp outcome(_row, true), do: :recovered

  defp outcome(row, false) do
    cond do
      row.cancelled_turn_count > 0 -> :cancelled
      row.failed_turn_count > 0 or row.failed_attempt_count > 0 -> :failed
      row.completed_turn_count > 0 or row.succeeded_attempt_count > 0 -> :succeeded
      row.session_status == "active" -> :active
      true -> :unknown
    end
  end

  defp normalize_average(nil), do: nil
  defp normalize_average(%Decimal{} = value), do: Decimal.round(value) |> Decimal.to_integer()
  defp normalize_average(value) when is_float(value), do: round(value)
  defp normalize_average(value), do: value

  defp next_cursor([], _has_more), do: nil
  defp next_cursor(_rows, false), do: nil

  defp next_cursor(rows, true) do
    last = List.last(rows)
    Filters.encode_cursor(%Cursor{occurred_at: last.last_activity_at, id: last.session_id})
  end

  defp data_state([], filters) do
    cond do
      Filters.active?(filters) -> :filtered_empty
      filters.page > 1 or filters.cursor -> :page_empty
      true -> :empty
    end
  end

  defp data_state(_rows, _filters), do: :ready
end
