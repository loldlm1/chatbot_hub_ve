defmodule AgenticAssistantPlatformVe.Chat.Retention do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots
  alias AgenticAssistantPlatformVe.Repo

  def run(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now(:second))
    dry_run = Keyword.get(opts, :dry_run, false)
    limit = Keyword.get(opts, :limit, 1_000)

    scoped_opts =
      opts
      |> Keyword.take([:tenant_id])
      |> Keyword.merge(dry_run: dry_run, limit: limit)

    with {:ok, expired_messages} <- prune_expired_messages(now, scoped_opts),
         {:ok, expired_sessions} <- expire_stale_sessions(now, scoped_opts),
         {:ok, expired_workflow_state_snapshots} <-
           WorkflowStateSnapshots.prune_expired(Keyword.put(scoped_opts, :cutoff, now)) do
      {:ok,
       %{
         expired_messages: expired_messages,
         expired_sessions: expired_sessions,
         expired_workflow_state_snapshots: expired_workflow_state_snapshots
       }}
    end
  end

  def prune_expired_messages(cutoff, opts \\ []) do
    query =
      Message
      |> where([message], message.retention_until <= ^cutoff)
      |> maybe_scope_tenant(opts)
      |> limit(^Keyword.get(opts, :limit, 1_000))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      ids = query |> select([message], message.id) |> Repo.all()

      {count, _rows} =
        Message
        |> where([message], message.id in ^ids)
        |> Repo.delete_all()

      {:ok, count}
    end
  end

  def expire_stale_sessions(cutoff, opts \\ []) do
    base_query =
      Session
      |> where([session], session.status == "active")
      |> where([session], session.expires_at <= ^cutoff)
      |> maybe_scope_tenant(opts)

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(base_query, :count, :id)}
    else
      ids =
        base_query
        |> limit(^Keyword.get(opts, :limit, 1_000))
        |> select([session], session.id)
        |> Repo.all()

      {count, _rows} =
        Session
        |> where([session], session.id in ^ids)
        |> Repo.update_all(set: [status: "expired", updated_at: DateTime.utc_now(:second)])

      {:ok, count}
    end
  end

  def backlog(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now(:second))

    %{
      expired_messages: count_messages(now, opts),
      stale_sessions: count_sessions(now, opts),
      expired_workflow_state_snapshots:
        WorkflowStateSnapshots.backlog(Keyword.put(opts, :cutoff, now))
    }
  end

  defp count_messages(now, opts) do
    Message
    |> where([message], message.retention_until <= ^now)
    |> maybe_scope_tenant(opts)
    |> Repo.aggregate(:count, :id)
  end

  defp count_sessions(now, opts) do
    Session
    |> where([session], session.status == "active")
    |> where([session], session.expires_at <= ^now)
    |> maybe_scope_tenant(opts)
    |> Repo.aggregate(:count, :id)
  end

  defp maybe_scope_tenant(query, opts) do
    case Keyword.get(opts, :tenant_id) do
      id when is_integer(id) -> where(query, [row], row.tenant_id == ^id)
      _other -> query
    end
  end
end
