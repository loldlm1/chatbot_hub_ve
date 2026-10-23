defmodule AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer do
  @moduledoc "Bounded native conversation discovery without loading any message content."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Chat.{Session, Turn}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  alias AgenticAssistantPlatformVe.AdminOperations.Filters

  def list(%Scope{} = scope, %Filters{} = filters) do
    rows = Repo.all(build_query(scope, filters), log: false)

    %{
      rows: Enum.take(rows, filters.page_size),
      filters: filters,
      page: %{
        number: filters.page,
        size: filters.page_size,
        has_more: length(rows) > filters.page_size
      },
      data_state: if(rows == [], do: :empty, else: :available)
    }
  end

  defp build_query(%Scope{} = scope, %Filters{} = f) do
    stats =
      from(d in subquery(Dispatches.owned_query({:tenant, scope.tenant_id})),
        group_by: d.chat_session_id,
        select: %{
          session_id: d.chat_session_id,
          sends: count(d.id),
          input_tokens: type(sum(d.input_tokens), :integer),
          output_tokens: type(sum(d.output_tokens), :integer),
          input_coverage: count(d.input_tokens),
          output_coverage: count(d.output_tokens),
          cost: type(sum(d.provider_actual_cost_micros), :integer),
          cost_coverage: count(d.provider_actual_cost_micros),
          latency: avg(d.latency_ms)
        }
      )

    turns =
      from(t in Turn,
        where: t.tenant_id == ^scope.tenant_id,
        group_by: t.chat_session_id,
        select: %{
          session_id: t.chat_session_id,
          turns: count(t.id),
          completed: filter(count(t.id), t.status == "completed"),
          failed: filter(count(t.id), t.status == "failed"),
          cancelled: filter(count(t.id), t.status == "cancelled"),
          active: filter(count(t.id), t.status in ["queued", "running", "cancelling"])
        }
      )

    query =
      from(s in Session,
        where: s.tenant_id == ^scope.tenant_id,
        left_join: d in subquery(stats),
        on: d.session_id == s.id,
        left_join: t in subquery(turns),
        on: t.session_id == s.id,
        select: %{
          session_public_id: s.public_id,
          session_status: s.status,
          last_activity_at: s.last_seen_at,
          turn_count: coalesce(t.turns, 0),
          completed_turns: coalesce(t.completed, 0),
          failed_turns: coalesce(t.failed, 0),
          cancelled_turns: coalesce(t.cancelled, 0),
          active_turns: coalesce(t.active, 0),
          dispatch_count: coalesce(d.sends, 0),
          known_input_tokens: d.input_tokens,
          known_output_tokens: d.output_tokens,
          known_cost_micros: d.cost,
          input_coverage: coalesce(d.input_coverage, 0),
          output_coverage: coalesce(d.output_coverage, 0),
          cost_coverage: coalesce(d.cost_coverage, 0)
        }
      )

    query =
      Enum.reduce([{:session_public_id, :public_id}, {:session_status, :status}], query, fn {key,
                                                                                             field},
                                                                                            q ->
        case Map.get(f, key) do
          nil -> q
          value -> where(q, [s], field(s, ^field) == ^value)
        end
      end)

    query =
      if f.date_from,
        do:
          where(
            query,
            [s],
            s.last_seen_at >= ^DateTime.new!(f.date_from, ~T[00:00:00], "Etc/UTC")
          ),
        else: query

    query =
      if f.date_to,
        do:
          where(
            query,
            [s],
            s.last_seen_at < ^DateTime.new!(Date.add(f.date_to, 1), ~T[00:00:00], "Etc/UTC")
          ),
        else: query

    query =
      if f.model do
        matched =
          from(d in subquery(Dispatches.owned_query({:tenant, scope.tenant_id})),
            where: d.model == ^f.model,
            select: d.chat_session_id
          )

        where(query, [s], s.id in subquery(matched))
      else
        query
      end

    query =
      case f.outcome do
        "succeeded" ->
          where(query, [_, _, t], t.completed > 0 and t.failed == 0 and t.active == 0)

        "failed" ->
          where(query, [_, _, t], t.failed > 0)

        "cancelled" ->
          where(query, [_, _, t], t.cancelled > 0)

        "unknown" ->
          where(query, [_, _, t], is_nil(t.turns) or t.turns == 0)

        "active" ->
          where(query, [_, _, t], t.active > 0)

        _ ->
          query
      end

    query =
      case f.sort do
        "oldest" -> order_by(query, [s], asc: s.last_seen_at, asc: s.id)
        _ -> order_by(query, [s], desc: s.last_seen_at, desc: s.id)
      end

    query |> offset(^((max(f.page, 1) - 1) * f.page_size)) |> limit(^(f.page_size + 1))
  end
end
