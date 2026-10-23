defmodule AgenticAssistantPlatformVe.AdminOperations.NativeDiagnostics do
  @moduledoc "Scoped, bounded native run diagnostics; no prompts, credentials or checkpoint payloads."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, AgentMemory}
  alias AgenticAssistantPlatformVe.Chat.{Session, Turn, Message}
  alias AgenticAssistantPlatformVe.AgentRuntime.MemoryExecution.Cycle
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentRuntime.Run
  alias AgenticAssistantPlatformVe.AgentRuntime.Scope, as: RunScope
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @run_fields ~w(id root_id parent_id profile profile_version purpose status terminal_reason turn_generation provider_calls tool_calls child_count inserted_at updated_at)a

  def runs(%Scope{} = scope, opts \\ []) do
    owned = RunScope.owned_query(Run, {:tenant, scope.tenant_id})

    query =
      from(r in owned,
        join: root in subquery(owned),
        on: root.id == r.root_id,
        left_join: cycle in Cycle,
        on: cycle.run_id == root.id,
        left_join: memory in MemorySession,
        on: memory.id == cycle.agent_memory_session_id and memory.tenant_id == r.tenant_id
      )

    query =
      if opts[:chat_turn_id],
        do: where(query, [_, root], root.chat_turn_id == ^opts[:chat_turn_id]),
        else: query

    query =
      if opts[:chat_session_id],
        do:
          where(
            query,
            [_, root, _, memory],
            coalesce(root.chat_session_id, memory.chat_session_id) == ^opts[:chat_session_id]
          ),
        else: query

    query
    |> order_by([r], desc: r.inserted_at, desc: r.id)
    |> limit(100)
    |> select([r], map(r, ^@run_fields))
    |> Repo.all(log: false)
  end

  def dispatches(%Scope{} = scope, opts \\ []) do
    from(d in subquery(Dispatches.owned_query({:tenant, scope.tenant_id})))
    |> filter_ids(opts)
    |> order_by([d], desc: d.sent_at, desc: d.id)
    |> limit(100)
    |> Repo.all(log: false)
  end

  def summary(%Scope{} = scope, opts \\ []) do
    query =
      from(d in subquery(Dispatches.owned_query({:tenant, scope.tenant_id}))) |> filter_ids(opts)

    from(d in query,
      select: %{
        provider_request_count: count(d.id),
        input_tokens: type(sum(d.input_tokens), :integer),
        output_tokens: type(sum(d.output_tokens), :integer),
        provider_actual_cost_micros: type(sum(d.provider_actual_cost_micros), :integer),
        input_usage_count: count(d.input_tokens),
        output_usage_count: count(d.output_tokens),
        cost_count: count(d.provider_actual_cost_micros)
      }
    )
    |> Repo.one!(log: false)
  end

  def turn_audit(%Scope{} = scope, id) when is_binary(id) do
    case Repo.one(
           from(t in Turn,
             where: t.tenant_id == ^scope.tenant_id and t.public_id == ^id,
             preload: [:session]
           ),
           log: false
         ) do
      nil ->
        {:error, :not_found}

      turn ->
        {:ok,
         %{
           turn: safe_turn(turn),
           session: safe_session(turn.session),
           transcript:
             messages(
               scope,
               turn.chat_session_id,
               turn.user_message_id,
               turn.assistant_message_id
             ),
           runs: runs(scope, chat_turn_id: turn.id),
           dispatches: dispatches(scope, chat_turn_id: turn.id),
           analytics: summary(scope, chat_turn_id: turn.id),
           current_summary: current_summary(scope, turn.session)
         }}
    end
  end

  def turn_audit(%Scope{}, _), do: {:error, :not_found}

  def chat_session_audit(%Scope{} = scope, id) when is_binary(id) do
    case Repo.one(
           from(s in Session, where: s.tenant_id == ^scope.tenant_id and s.public_id == ^id),
           log: false
         ) do
      nil ->
        {:error, :not_found}

      session ->
        turns =
          from(t in Turn,
            where: t.tenant_id == ^scope.tenant_id and t.chat_session_id == ^session.id,
            order_by: [desc: t.id],
            limit: 50
          )
          |> Repo.all(log: false)
          |> Enum.map(&safe_turn/1)

        {:ok,
         %{
           session: safe_session(session),
           transcript: messages(scope, session.id),
           turns: turns,
           runs: runs(scope, chat_session_id: session.id),
           dispatches: dispatches(scope, chat_session_id: session.id),
           analytics: summary(scope, chat_session_id: session.id),
           current_summary: current_summary(scope, session)
         }}
    end
  end

  def chat_session_audit(%Scope{}, _), do: {:error, :not_found}

  def recent_sessions(%Scope{} = scope, limit \\ 10) do
    from(s in Session,
      where: s.tenant_id == ^scope.tenant_id,
      order_by: [desc: s.last_seen_at, desc: s.id],
      limit: ^min(max(limit, 1), 100),
      select: %{id: s.public_id, status: s.status, origin: s.origin, last_seen_at: s.last_seen_at}
    )
    |> Repo.all(log: false)
  end

  defp filter_ids(query, opts) do
    Enum.reduce([:chat_turn_id, :chat_session_id], query, fn key, q ->
      case opts[key] do
        id when is_integer(id) -> where(q, [r], field(r, ^key) == ^id)
        _ -> q
      end
    end)
  end

  defp messages(scope, session_id, user_id \\ nil, assistant_id \\ nil) do
    now = DateTime.utc_now(:second)

    query =
      from(m in Message,
        where:
          m.tenant_id == ^scope.tenant_id and m.chat_session_id == ^session_id and
            m.retention_until > ^now,
        order_by: [desc: m.sequence],
        limit: 80,
        select: %{
          id: m.id,
          role: m.role,
          sequence: m.sequence,
          content_redacted: m.content_redacted,
          inserted_at: m.inserted_at
        }
      )

    query =
      if user_id,
        do: where(query, [m], m.id in ^Enum.reject([user_id, assistant_id], &is_nil/1)),
        else: query

    query |> Repo.all(log: false) |> Enum.reverse()
  end

  defp safe_turn(turn),
    do: %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      error_type: turn.error_type,
      queued_at: turn.inserted_at,
      started_at: turn.started_at,
      completed_at: turn.completed_at
    }

  defp safe_session(session),
    do: %{
      id: session.public_id,
      status: session.status,
      origin: session.origin,
      last_seen_at: session.last_seen_at,
      inserted_at: session.inserted_at
    }

  defp current_summary(scope, session) do
    with memory when not is_nil(memory) <- AgentMemory.get_session_by_chat_session(scope, session),
         [summary | _] <-
           AgentMemory.list_session_summaries(scope, memory, status: "current", limit: 1),
         %DateTime{} = expires_at <- summary.expires_at,
         :gt <- DateTime.compare(expires_at, DateTime.utc_now(:second)) do
      Map.take(summary, [
        :summary_type,
        :content_redacted,
        :source_start_sequence,
        :source_end_sequence,
        :inserted_at
      ])
    else
      _ -> nil
    end
  end
end
