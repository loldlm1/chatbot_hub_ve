defmodule AgenticAssistantPlatformVe.RAG.Traces do
  @moduledoc "Tenant/session-bound retrieval provenance without legacy inference ownership."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants, Usage}
  alias AgenticAssistantPlatformVe.Chat.{Message, Session, SessionStore, Turn}
  alias AgenticAssistantPlatformVe.RAG.{Context, Query, RetrievalScope, RetrievalTrace}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  @private [log: false, telemetry_event: nil, timeout: 3_000]
  @sensitive_keys ~w(prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password authorization
    bearer integration widget admin)

  def create(%Scope{} = scope, %Session{} = session, %Message{} = input, %Context{} = context) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         :ok <- bound_input(scope, session, input),
         {:ok, query} <- Query.authorize(context.query),
         :ok <- same_query_owner(scope, query),
         true <- Enum.all?(context.results, &(&1.product.tenant_id == scope.tenant_id)),
         {:ok, retrieval_scope} <- RetrievalScope.from(scope) do
      attrs = trace_attrs(retrieval_scope, session, input, %{context | query: query})

      Repo.transaction(
        fn ->
          with {:ok, trace} <-
                 %RetrievalTrace{}
                 |> RetrievalTrace.create_changeset(attrs)
                 |> Repo.insert(@private),
               {:ok, _event} <- Usage.record_retrieval(scope, trace) do
            trace
          else
            {:error, _} -> Repo.rollback(:retrieval_unavailable)
          end
        end,
        @private
      )
    else
      false -> {:error, :forbidden}
      {:error, _} = error -> error
    end
  end

  @doc "Records a native tool read against the current persisted turn and input."
  def create_for_snapshot(%Scope{} = scope, snapshot, %Context{} = context) do
    SessionStore.with_locked(scope, snapshot.session_public_id, fn session ->
      input =
        Repo.one(
          from(m in Message,
            join: t in Turn,
            on: t.user_message_id == m.id,
            where:
              m.tenant_id == ^scope.tenant_id and m.chat_session_id == ^session.id and
                m.sequence == ^snapshot.last_sequence and m.role == "user" and
                t.tenant_id == ^scope.tenant_id and t.chat_session_id == ^session.id and
                t.public_id == ^snapshot.turn_public_id and t.status == "running" and
                t.attempt_generation == ^snapshot.attempt and
                t.conversation_version == ^snapshot.version,
            lock: "FOR SHARE"
          ),
          @private
        )

      if is_nil(input) or session.conversation_version != snapshot.version,
        do: Repo.rollback(:stale_attempt)

      metadata =
        Map.merge(
          context.metadata || %{},
          %{"turn_public_id" => snapshot.turn_public_id, "attempt_generation" => snapshot.attempt}
        )

      case create(scope, session, input, %{context | metadata: metadata}) do
        {:ok, trace} -> trace
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def list_for_session(%Scope{} = scope, %Session{} = session) do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         :ok <- SessionStore.ensure_tenant(scope, session) do
      Repo.all(
        from(t in RetrievalTrace,
          where:
            t.tenant_id == ^scope.tenant_id and
              t.chat_session_id == ^session.id,
          order_by: [desc: t.inserted_at, desc: t.id]
        ),
        @private
      )
    else
      _ -> []
    end
  end

  def prune_before(cutoff, opts \\ []) do
    query = from(t in RetrievalTrace, where: t.inserted_at < ^cutoff)

    query =
      case Keyword.get(opts, :tenant_id) do
        id when is_integer(id) -> where(query, [t], t.tenant_id == ^id)
        _ -> query
      end

    if opts[:dry_run],
      do: {:ok, Repo.aggregate(query, :count, :id, @private)},
      else:
        (
          {count, _} = Repo.delete_all(query, @private)
          {:ok, count}
        )
  end

  defp bound_input(scope, session, input) do
    valid =
      session.tenant_id == scope.tenant_id and input.tenant_id == scope.tenant_id and
        input.chat_session_id == session.id and input.role == "user" and
        Repo.exists?(
          from(m in Message,
            join: s in Session,
            on: s.id == m.chat_session_id,
            where:
              m.id == ^input.id and m.tenant_id == ^scope.tenant_id and s.id == ^session.id and
                s.tenant_id == ^scope.tenant_id
          ),
          @private
        )

    if valid, do: :ok, else: {:error, :not_found}
  end

  defp same_query_owner(scope, query) do
    if query.tenant_scope.tenant_id == scope.tenant_id and
         query.tenant_scope.tenant_public_id == scope.tenant_public_id,
       do: :ok,
       else: {:error, :forbidden}
  end

  defp trace_attrs(
         %RetrievalScope{} = retrieval_scope,
         %Session{} = session,
         user_message,
         context
       ) do
    retrieval_scope
    |> RetrievalScope.trace_owner_attrs()
    |> Map.merge(%{
      chat_session_id: session.id,
      user_message_id: user_message.id,
      query_hash: context.query.query_hash,
      query_redacted: String.slice(context.query.text_redacted, 0, 1_500),
      retrieval_mode: context.retrieval_mode,
      top_k: context.query.top_k,
      result_count: length(context.results),
      live_facts_status: context.live_facts_status,
      items: Context.trace_items(context),
      metadata: safe_metadata(trace_metadata(context))
    })
  end

  defp trace_metadata(%Context{} = context) do
    Map.merge(context.query.metadata, context.metadata)
  end

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Enum.reject(fn {key, _value} -> sensitive_key?(key) end)
    |> Map.new()
  end

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()
    Enum.any?(@sensitive_keys, &String.contains?(normalized, &1))
  end

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)
end
