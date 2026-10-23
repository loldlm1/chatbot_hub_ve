defmodule AgenticAssistantPlatformVe.AgentRuntime.TraceProjection do
  @moduledoc "Content-free run/task/approval/provider projections for first-party monitoring."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Run, RunEvent, TraceContent}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approval, Effect}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Dispatch, Reservation}

  def summary(run) do
    Map.take(run, [
      :id,
      :parent_id,
      :root_id,
      :profile,
      :purpose,
      :status,
      :inserted_at,
      :updated_at,
      :provider_calls,
      :tool_calls,
      :child_count,
      :terminal_reason
    ])
    |> Map.put(:duration_ms, max(DateTime.diff(run.updated_at, run.inserted_at, :millisecond), 0))
  end

  def detail(run, child_query) do
    now = DateTime.utc_now()

    children =
      Repo.all(
        from(r in child_query,
          where: r.parent_id == ^run.id,
          order_by: [asc: r.inserted_at],
          limit: 2
        ),
        log: false
      )

    ids = [run.id | Enum.map(children, & &1.id)]

    available =
      Repo.all(
        from(c in TraceContent,
          join: r in Run,
          on: r.id == c.run_id,
          where: c.run_id in ^ids and c.expires_at > ^now and r.content_expires_at > ^now,
          select: c.event_id
        ),
        log: false
      )
      |> MapSet.new()

    events =
      Repo.all(
        from(e in RunEvent,
          where: e.run_id in ^ids,
          order_by: [asc: e.inserted_at, asc: e.id],
          limit: 500
        ),
        log: false
      )
      |> Enum.map(fn e ->
        %{
          id: e.id,
          run_id: e.run_id,
          sequence: e.sequence,
          kind: e.kind,
          data: e.data,
          at: e.inserted_at,
          content_available: MapSet.member?(available, e.id)
        }
      end)

    dispatches =
      Repo.all(
        from(d in Dispatch,
          left_join: a in Reservation,
          on: a.dispatch_id == d.id,
          where: d.root_id == ^run.root_id,
          order_by: [asc: d.inserted_at],
          limit: 48,
          select: %{
            id: d.id,
            run_id: d.run_id,
            provider: d.provider,
            model: d.model,
            reasoning: d.reasoning,
            status: d.status,
            outcome: d.outcome,
            input_tokens: d.input_tokens,
            output_tokens: d.output_tokens,
            usage_source: d.usage_source,
            latency_ms: d.latency_ms,
            reserved_micros: a.reserved_micros,
            actual_micros: a.actual_micros,
            allowance_status: a.status
          }
        ),
        log: false
      )

    approvals =
      Repo.all(
        from(a in Approval,
          where: a.run_id in ^ids,
          order_by: [asc: a.inserted_at],
          limit: 40,
          select: %{id: a.id, run_id: a.run_id, status: a.status, expires_at: a.expires_at}
        ),
        log: false
      )

    effects =
      Repo.all(
        from(e in Effect,
          where: e.run_id in ^ids,
          order_by: [asc: e.inserted_at],
          limit: 40,
          select: %{
            id: e.id,
            run_id: e.run_id,
            status: e.status,
            evidence_source: e.evidence_source
          }
        ),
        log: false
      )

    %{
      run: summary(run),
      children: Enum.map(children, &summary/1),
      events: events,
      dispatches: dispatches,
      approvals: approvals,
      effects: effects
    }
  end
end
