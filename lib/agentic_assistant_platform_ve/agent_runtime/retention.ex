defmodule AgenticAssistantPlatformVe.AgentRuntime.Retention do
  @moduledoc "Bounded body deletion with fenced execution and durable content-free audit preservation."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CatalogEvidence,
    CheckpointStore,
    Run,
    Scope,
    TraceContent
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approval, Message}

  def prune(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    limit = Keyword.get(opts, :limit, 100)

    if is_integer(limit) and limit in 1..1000 do
      content_roots = from(r in Run, where: r.id in subquery(content_runs()), select: r.root_id)

      roots =
        scoped(Run, opts)
        |> where([r], is_nil(r.parent_id) and r.content_expires_at <= ^now)
        |> where(
          [r],
          r.status in ["queued", "running", "awaiting_approval"] or
            r.id in subquery(content_roots)
        )
        |> order_by([r], asc: r.content_expires_at)
        |> limit(^limit)
        |> Repo.all(log: false)

      initial = %{
        checkpoints: 0,
        pending_writes: 0,
        trace_contents: 0,
        admin_messages: 0,
        approval_bodies: 0,
        catalog_evidence: 0
      }

      result =
        Enum.reduce_while(roots, {:ok, initial}, fn root, {:ok, total} ->
          case prune_root(root, now) do
            {:ok, counts} -> {:cont, {:ok, Map.merge(total, counts, fn _, a, b -> a + b end)}}
            error -> {:halt, error}
          end
        end)

      with {:ok, counts} <- result do
        {:ok, Map.merge(counts, expired_bodies(opts, now, limit), fn _, a, b -> a + b end)}
      end
    else
      {:error, :invalid_retention_limit}
    end
  end

  defp prune_root(root, now) do
    Admission.transaction(fn _ ->
      lock_owner!(Scope.of(root))
      root = Admission.get_locked!(Scope.of(root), root.id)

      if DateTime.compare(root.content_expires_at, now) == :gt,
        do: Repo.rollback(:retention_changed)

      # Unknown effect holds survive cancellation; their operation receipts are content-free.
      AgentRuntime.cancel_tree!(root, "expired")
      ids = from(r in Run, where: r.root_id == ^root.id, select: r.id)

      %{
        checkpoints: delete(from(c in CheckpointStore.Row, where: c.run_id in subquery(ids))),
        pending_writes:
          delete(from(c in CheckpointStore.Write, where: c.run_id in subquery(ids))),
        trace_contents: delete(from(c in TraceContent, where: c.run_id in subquery(ids))),
        admin_messages:
          clear_messages(
            from(m in Message,
              where: m.run_id in subquery(ids) and not is_nil(m.encrypted_content)
            )
          ),
        approval_bodies:
          clear_approvals(
            from(a in Approval,
              where:
                a.run_id in subquery(ids) and
                  (not is_nil(a.encrypted_payload) or not is_nil(a.encrypted_native_nonce))
            )
          ),
        catalog_evidence:
          delete(from(e in CatalogEvidence.Row, where: e.run_id in subquery(ids))),
        retrieval_traces:
          delete(
            from(t in AgenticAssistantPlatformVe.RAG.RetrievalTrace,
              where: t.agent_run_id in subquery(ids)
            )
          )
      }
    end)
  end

  # Deactivation removes execution authority, never the duty to delete bodies.
  # Keep the same owner-before-run lock order without an active-status predicate.
  defp lock_owner!({kind, id}) do
    schema =
      case kind do
        :tenant -> AgenticAssistantPlatformVe.Tenants.Tenant
        :organization -> AgenticAssistantPlatformVe.Organizations.Organization
      end

    Repo.one!(from(o in schema, where: o.id == ^id, select: o.id, lock: "FOR SHARE"), log: false)
  end

  defp content_runs do
    queries = [
      from(c in CheckpointStore.Row, select: c.run_id),
      from(c in CheckpointStore.Write, select: c.run_id),
      from(c in TraceContent, select: c.run_id),
      from(m in Message, where: not is_nil(m.encrypted_content), select: m.run_id),
      from(a in Approval,
        where: not is_nil(a.encrypted_payload) or not is_nil(a.encrypted_native_nonce),
        select: a.run_id
      ),
      from(e in CatalogEvidence.Row, select: e.run_id),
      from(t in AgenticAssistantPlatformVe.RAG.RetrievalTrace,
        where: not is_nil(t.agent_run_id),
        select: t.agent_run_id
      )
    ]

    Enum.reduce(tl(queries), hd(queries), fn query, acc -> union_all(acc, ^query) end)
  end

  defp expired_bodies(opts, now, limit) do
    ids = scoped(Run, opts) |> select([r], r.id)

    messages =
      from(m in Message,
        where:
          m.run_id in subquery(ids) and m.content_expires_at <= ^now and
            not is_nil(m.encrypted_content),
        limit: ^limit,
        select: m.id
      )

    approvals =
      from(a in Approval,
        where:
          a.run_id in subquery(ids) and a.content_expires_at <= ^now and
            (not is_nil(a.encrypted_payload) or not is_nil(a.encrypted_native_nonce)),
        limit: ^limit,
        select: a.id
      )

    traces =
      from(c in TraceContent,
        where: c.run_id in subquery(ids) and c.expires_at <= ^now,
        limit: ^limit,
        select: c.id
      )

    evidence =
      from(e in CatalogEvidence.Row,
        where: e.run_id in subquery(ids) and e.expires_at <= ^now,
        limit: ^limit,
        select: e.reference
      )

    %{
      admin_messages: clear_messages(from(m in Message, where: m.id in subquery(messages))),
      approval_bodies: clear_approvals(from(a in Approval, where: a.id in subquery(approvals))),
      trace_contents: delete(from(c in TraceContent, where: c.id in subquery(traces))),
      catalog_evidence:
        delete(from(e in CatalogEvidence.Row, where: e.reference in subquery(evidence)))
    }
  end

  defp scoped(query, opts) do
    case {Keyword.get(opts, :tenant_id), Keyword.get(opts, :organization_id)} do
      {id, nil} when is_integer(id) -> Scope.owned_query(query, {:tenant, id})
      {nil, id} when is_integer(id) -> Scope.owned_query(query, {:organization, id})
      {nil, nil} -> query
      _ -> from(r in query, where: false)
    end
  end

  defp delete(query), do: query |> Repo.delete_all(log: false) |> elem(0)

  defp clear_messages(query),
    do: query |> Repo.update_all([set: [encrypted_content: nil]], log: false) |> elem(0)

  defp clear_approvals(query),
    do:
      query
      |> Repo.update_all([set: [encrypted_payload: nil, encrypted_native_nonce: nil]], log: false)
      |> elem(0)
end
