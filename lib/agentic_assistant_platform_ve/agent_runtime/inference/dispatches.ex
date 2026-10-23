defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches do
  @moduledoc "Bounded content-free diagnostics of actual native sends, scoped by execution ownership."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Run, Scope}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Dispatch, Reservation}
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.Cycle
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession

  def owned_query(owner) do
    runs = if owner == :global, do: Run, else: Scope.owned_query(Run, owner)

    from(d in Dispatch,
      as: :dispatch,
      join: r in subquery(runs),
      as: :run,
      on: r.id == d.run_id,
      join: root in Run,
      on: root.id == r.root_id,
      left_join: reservation in Reservation,
      on: reservation.dispatch_id == d.id,
      left_join: cycle in Cycle,
      on: cycle.run_id == r.id,
      left_join: memory in MemorySession,
      on: memory.id == cycle.agent_memory_session_id and memory.tenant_id == r.tenant_id,
      where: not is_nil(d.attempt),
      select: %{
        id: d.id,
        run_id: r.id,
        root_id: r.root_id,
        invocation_id: d.invocation_id,
        attempt: d.attempt,
        tenant_id: r.tenant_id,
        organization_id: r.organization_id,
        profile: r.profile,
        purpose: r.purpose,
        chat_turn_id: root.chat_turn_id,
        turn_generation: root.turn_generation,
        chat_session_id: coalesce(root.chat_session_id, memory.chat_session_id),
        provider: d.provider,
        model: d.model,
        reasoning: d.reasoning,
        background: d.background,
        accounting_status: d.status,
        outcome: d.outcome,
        sent_at: d.sent_at,
        finished_at: d.finished_at,
        input_tokens: d.input_tokens,
        output_tokens: d.output_tokens,
        usage_source: d.usage_source,
        latency_ms: d.latency_ms,
        provider_actual_cost_micros: reservation.actual_micros,
        reservation_status: reservation.status
      }
    )
  end

  def list(owner, opts \\ []) do
    limit = opts |> Keyword.get(:limit, 100) |> max(1) |> min(200)

    owned_query(owner)
    |> order_by([dispatch: d], desc: d.sent_at, desc: d.id)
    |> limit(^limit)
    |> Repo.all(log: false)
  end

  def get(owner, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %{} = row <-
           owned_query(owner) |> where([dispatch: d], d.id == ^uuid) |> Repo.one(log: false) do
      {:ok, row}
    else
      _ -> {:error, :not_found}
    end
  end
end
