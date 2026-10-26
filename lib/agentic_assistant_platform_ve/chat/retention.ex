defmodule AgenticAssistantPlatformVe.Chat.Retention do
  @moduledoc "Bounded detail expiry under lifecycle locks; lean identity outlives transcripts."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Chat, Repo, Tenants}

  alias AgenticAssistantPlatformVe.Chat.{
    Message,
    Recovery,
    Session,
    SessionStore,
    Turn,
    TurnEvent
  }

  @private [log: false, telemetry_event: nil, timeout: 3_000]

  def run(opts \\ []) do
    with :ok <- validate_scope(opts) do
      now = Keyword.get(opts, :now, DateTime.utc_now(:second))
      limit = bound(opts[:limit])
      ids = candidates(now, opts, limit)

      Enum.reduce_while(
        ids,
        {:ok,
         %{expired_messages: 0, expired_sessions: 0, expired_events: 0, expired_summaries: 0}},
        fn id, {:ok, counts} ->
          case prune_session(id, now, opts, limit) do
            {:ok, {next, cancelled}} ->
              for turn <- cancelled, do: Chat.cancel_active(turn)
              {:cont, {:ok, Map.merge(counts, next, fn _, a, b -> a + b end)}}

            {:error, reason} ->
              {:halt, {:error, reason}}
          end
        end
      )
    end
  end

  def backlog(opts \\ []) do
    with :ok <- validate_scope(opts) do
      now = Keyword.get(opts, :now, DateTime.utc_now(:second))

      %{
        expired_messages:
          Repo.aggregate(
            scoped(from(m in Message, where: m.retention_until <= ^now), opts),
            :count,
            :id,
            @private
          ),
        stale_sessions:
          Repo.aggregate(
            scoped(
              from(s in Session, where: s.status == "active" and s.expires_at <= ^now),
              opts
            ),
            :count,
            :id,
            @private
          ),
        expired_events:
          Repo.aggregate(
            scoped(from(e in TurnEvent, where: e.retention_until <= ^now), opts),
            :count,
            :id,
            @private
          )
      }
    end
  end

  defp candidates(now, opts, limit) do
    queries = [
      from(s in Session,
        where:
          (s.status == "active" and s.expires_at <= ^now) or
            (not is_nil(s.summary_expires_at) and s.summary_expires_at <= ^now),
        select: s.id
      ),
      from(m in Message,
        where: m.retention_until <= ^now,
        distinct: m.chat_session_id,
        select: m.chat_session_id
      ),
      from(e in TurnEvent,
        where: e.retention_until <= ^now,
        distinct: e.chat_session_id,
        select: e.chat_session_id
      )
    ]

    queries
    |> Enum.flat_map(fn query ->
      Repo.all(query |> scoped(opts) |> order_by(asc: 1) |> limit(^limit), @private)
    end)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.take(limit)
  end

  defp prune_session(id, now, opts, limit) do
    session = Repo.get(Session, id, @private)
    tenant = session && Tenants.get_tenant(session.tenant_id)

    if tenant do
      scope = Tenants.scope_for_tenant(tenant)

      SessionStore.settle_locked(scope, id, fn current ->
        expired = DateTime.compare(current.expires_at, now) != :gt

        message_ids =
          Repo.all(
            from(m in Message,
              where:
                m.tenant_id == ^scope.tenant_id and
                  m.chat_session_id == ^id and (m.retention_until <= ^now or ^expired),
              order_by: m.id,
              limit: ^min(limit, 100),
              select: m.id
            ),
            @private
          )

        turns =
          Repo.all(
            from(t in Turn,
              where:
                t.tenant_id == ^scope.tenant_id and t.chat_session_id == ^id and
                  t.user_message_id in ^message_ids,
              order_by: t.id,
              lock: "FOR UPDATE"
            ),
            @private
          )

        cancelled =
          if opts[:dry_run] do
            []
          else
            Enum.flat_map(turns, fn turn ->
              if turn.status in ["queued", "running"] do
                [Recovery.abandon_locked!(scope, current, turn, :session_expired)]
              else
                Recovery.reconcile_locked!(scope, current, turn)
                []
              end
            end)
          end

        turn_ids = Enum.map(turns, & &1.id)
        # Select AFTER settlement so its terminal event shares the same budget.
        event_ids =
          Repo.all(
            from(e in TurnEvent,
              where:
                e.tenant_id == ^scope.tenant_id and e.chat_session_id == ^id and
                  (e.retention_until <= ^now or ^expired or e.chat_turn_id in ^turn_ids),
              order_by: e.id,
              limit: ^limit,
              select: e.id
            ),
            @private
          )

        blocked_messages =
          Repo.all(
            from(t in Turn,
              join: e in TurnEvent,
              on:
                e.chat_turn_id == t.id and e.tenant_id == t.tenant_id and
                  e.chat_session_id == t.chat_session_id,
              where:
                t.tenant_id == ^scope.tenant_id and t.chat_session_id == ^id and
                  t.user_message_id in ^message_ids and e.id not in ^event_ids,
              distinct: t.user_message_id,
              select: t.user_message_id
            ),
            @private
          )

        # Never use a user-message cascade to bypass the event deletion budget.
        message_ids = message_ids -- blocked_messages

        message_ids =
          if opts[:dry_run],
            do:
              message_ids --
                for(t <- turns, t.status in ["queued", "running"], do: t.user_message_id),
            else: message_ids

        summary_due =
          not is_nil(current.summary_expires_at) and
            DateTime.compare(current.summary_expires_at, now) != :gt

        summary_present =
          Enum.any?(
            [
              current.summary_redacted,
              current.summary_covered_sequence,
              current.summary_version,
              current.summary_expires_at
            ],
            &(not is_nil(&1))
          )

        counts = %{
          expired_messages: length(message_ids),
          expired_events: length(event_ids),
          expired_summaries: if((expired or summary_due) and summary_present, do: 1, else: 0),
          expired_sessions: if(expired and current.status == "active", do: 1, else: 0)
        }

        if opts[:dry_run] do
          {counts, []}
        else
          attrs =
            if expired or summary_due,
              do: [
                summary_redacted: nil,
                summary_covered_sequence: nil,
                summary_version: nil,
                summary_expires_at: nil
              ],
              else: []

          attrs = if expired, do: Keyword.put(attrs, :status, "expired"), else: attrs
          current |> Ecto.Changeset.change(attrs) |> Repo.update!(@private)

          {deleted_events, _} =
            Repo.delete_all(
              from(e in TurnEvent,
                where:
                  e.tenant_id == ^scope.tenant_id and e.chat_session_id == ^id and
                    e.id in ^event_ids
              ),
              @private
            )

          {deleted_messages, _} =
            Repo.delete_all(
              from(m in Message,
                where:
                  m.tenant_id == ^scope.tenant_id and m.chat_session_id == ^id and
                    m.id in ^message_ids
              ),
              @private
            )

          {%{counts | expired_events: deleted_events, expired_messages: deleted_messages},
           cancelled}
        end
      end)
    else
      {:ok, {%{expired_messages: 0, expired_sessions: 0, expired_events: 0}, []}}
    end
  end

  defp scoped(query, opts) do
    if is_integer(opts[:tenant_id]),
      do: where(query, [r], r.tenant_id == ^opts[:tenant_id]),
      else: query
  end

  defp validate_scope(opts) do
    if Keyword.has_key?(opts, :tenant_id) and
         not (is_integer(opts[:tenant_id]) and opts[:tenant_id] > 0),
       do: {:error, :invalid_scope},
       else: :ok
  end

  defp bound(n) when is_integer(n) and n in 1..1000, do: n
  defp bound(_), do: 1000
end
