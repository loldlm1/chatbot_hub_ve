defmodule AgenticAssistantPlatformVe.Usage.Analytics do
  @moduledoc "Content-free native dispatch analytics, bounded to 31 UTC days."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters

  def global(%Filters{} = filters, opts \\ []), do: load(:global, filters, opts)

  def tenant(%Scope{} = scope, %Filters{} = filters),
    do:
      load({:tenant, scope.tenant_id}, %{
        filters
        | tenant_id: scope.tenant_id,
          fixed_tenant?: true
      })

  defp load(owner, filters, opts \\ []) do
    unless match?(%Date{}, filters.date_from) and match?(%Date{}, filters.date_to) and
             Date.diff(filters.date_to, filters.date_from) in 0..30,
           do: raise(ArgumentError, "analytics window must be at most 31 days")

    from_at = DateTime.new!(filters.date_from, ~T[00:00:00], "Etc/UTC")
    before = DateTime.new!(Date.add(filters.date_to, 1), ~T[00:00:00], "Etc/UTC")

    query =
      from(d in subquery(Dispatches.owned_query(owner)),
        where: d.sent_at >= ^from_at and d.sent_at < ^before
      )

    query =
      Enum.reduce([:tenant_id, :model, :profile, :purpose, :provider, :outcome], query, fn key,
                                                                                           query ->
        case Map.get(filters, key) do
          nil -> query
          value -> where(query, [d], field(d, ^key) == ^value)
        end
      end)

    query =
      case Keyword.fetch(opts, :tenant_ids) do
        {:ok, ids} -> where(query, [d], d.tenant_id in ^ids)
        :error -> query
      end

    summary =
      from(d in query,
        select: %{
          dispatch_count: count(d.id),
          completed_dispatches: filter(count(d.id), d.outcome == "completed"),
          failed_dispatches:
            filter(count(d.id), not is_nil(d.outcome) and d.outcome != "completed"),
          active_dispatches: filter(count(d.id), is_nil(d.outcome)),
          retries: filter(count(d.id), d.attempt > 1),
          unresolved_accounting: filter(count(d.id), d.accounting_status in ["unknown"]),
          input_tokens: type(sum(d.input_tokens), :integer),
          output_tokens: type(sum(d.output_tokens), :integer),
          provider_actual_cost_micros: type(sum(d.provider_actual_cost_micros), :integer),
          input_dispatches: count(d.input_tokens),
          output_dispatches: count(d.output_tokens),
          cost_dispatches: count(d.provider_actual_cost_micros),
          latency_dispatches: count(d.latency_ms),
          latency_p50_ms:
            fragment("percentile_disc(0.5) WITHIN GROUP (ORDER BY ?)", d.latency_ms),
          latency_p95_ms:
            fragment("percentile_disc(0.95) WITHIN GROUP (ORDER BY ?)", d.latency_ms)
        }
      )
      |> Repo.one!(log: false)

    turns =
      from(d in query,
        join: t in Turn,
        on:
          t.id == d.chat_turn_id and
            fragment("? IS NOT DISTINCT FROM ?", t.tenant_id, d.tenant_id) and
            fragment("? IS NOT DISTINCT FROM ?", t.organization_id, d.organization_id),
        select: %{
          completed_turns: filter(count(t.id, :distinct), t.status == "completed"),
          failed_turns: filter(count(t.id, :distinct), t.status == "failed"),
          cancelled_turns: filter(count(t.id, :distinct), t.status == "cancelled")
        }
      )
      |> Repo.one!(log: false)

    trends =
      from(d in query,
        group_by: fragment("?::date", d.sent_at),
        order_by: fragment("?::date", d.sent_at),
        select: %{
          date: fragment("?::date", d.sent_at),
          dispatch_count: count(d.id),
          provider_actual_cost_micros: type(sum(d.provider_actual_cost_micros), :integer),
          cost_dispatches: count(d.provider_actual_cost_micros)
        }
      )
      |> Repo.all(log: false)

    dimensions =
      Map.new([:provider, :model, :profile, :purpose, :outcome], fn key ->
        rows =
          from(d in query,
            group_by: field(d, ^key),
            order_by: [desc: count(d.id)],
            limit: 20,
            select: %{
              value: field(d, ^key),
              dispatch_count: count(d.id),
              cost_dispatches: count(d.provider_actual_cost_micros),
              provider_actual_cost_micros: type(sum(d.provider_actual_cost_micros), :integer)
            }
          )
          |> Repo.all(log: false)

        {key, rows}
      end)

    issues =
      from(d in query,
        left_join: t in Turn,
        on:
          t.id == d.chat_turn_id and
            fragment("? IS NOT DISTINCT FROM ?", t.tenant_id, d.tenant_id) and
            fragment("? IS NOT DISTINCT FROM ?", t.organization_id, d.organization_id),
        where: not is_nil(d.outcome) and d.outcome != "completed",
        order_by: [desc: d.sent_at, desc: d.id],
        limit: 12,
        select: %{
          id: d.id,
          tenant_id: d.tenant_id,
          run_id: d.run_id,
          turn_public_id: t.public_id,
          model: d.model,
          provider: d.provider,
          outcome: d.outcome,
          accounting_status: d.accounting_status,
          sent_at: d.sent_at
        }
      )
      |> Repo.all(log: false)

    %{
      contract: "native_agent_analytics_v1",
      scope: if(owner == :global, do: :global, else: :tenant),
      tenant_id: if(owner == :global, do: nil, else: elem(owner, 1)),
      filters: filters,
      window: %{date_from: filters.date_from, date_to: filters.date_to},
      summary: Map.merge(summary, turns),
      trends: trends,
      dimensions: dimensions,
      recent_issues: issues,
      coverage:
        Map.take(summary, [
          :dispatch_count,
          :input_dispatches,
          :output_dispatches,
          :cost_dispatches,
          :latency_dispatches
        ]),
      data_state: if(summary.dispatch_count == 0, do: :empty, else: :available),
      raw_content_available?: false
    }
  end
end
