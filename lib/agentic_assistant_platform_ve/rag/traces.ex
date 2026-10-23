defmodule AgenticAssistantPlatformVe.RAG.Traces do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.RetrievalScope
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  @sensitive_keys ~w(
    prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password
    authorization bearer integration widget admin
  )

  @doc "Captures a retrieval under the current native run fence and execution owner."
  def create_native(lease, %Context{} = context) do
    AgenticAssistantPlatformVe.AgentRuntime.Admission.with_lease(lease, fn run, now ->
      current = AgenticAssistantPlatformVe.AgentRuntime.ExecutionContext.load!(run, now)
      {:ok, retrieval_scope} = RetrievalScope.from(current.scope)

      message_id =
        if run.chat_turn_id,
          do:
            Repo.get!(AgenticAssistantPlatformVe.Chat.Turn, run.chat_turn_id, log: false).user_message_id

      attrs =
        trace_attrs(retrieval_scope, current.session, %{id: message_id}, context)
        |> Map.merge(%{agent_run_id: run.id, turn_generation: run.turn_generation})

      trace =
        case %RetrievalTrace{}
             |> RetrievalTrace.create_changeset(attrs)
             |> Repo.insert(log: false) do
          {:ok, trace} -> trace
          {:error, _} -> Repo.rollback(:retrieval_trace_unavailable)
        end

      case current.scope do
        %Scope{} = scope ->
          case Usage.record_retrieval(scope, trace) do
            {:ok, _} -> :ok
            _ -> Repo.rollback(:retrieval_trace_unavailable)
          end

        _ ->
          :ok
      end

      Context.with_trace(context, trace.public_id)
    end)
  end

  def create(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Context{} = context
      ) do
    with :ok <- ensure_session_tenant(scope, session),
         :ok <- ensure_message_tenant(scope, user_message),
         {:ok, retrieval_scope} <- RetrievalScope.from(scope) do
      attrs = trace_attrs(retrieval_scope, session, user_message, context)

      %RetrievalTrace{}
      |> RetrievalTrace.create_changeset(attrs)
      |> Repo.insert()
      |> tap_usage(scope)
    end
  end

  def create(
        %RuntimeScope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Context{} = context
      ) do
    with :ok <- ensure_runtime_session(scope, session),
         :ok <- ensure_runtime_message(scope, user_message),
         {:ok, retrieval_scope} <- RetrievalScope.from(scope) do
      attrs = trace_attrs(retrieval_scope, session, user_message, context)

      %RetrievalTrace{}
      |> RetrievalTrace.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  def list_for_session(%Scope{} = scope, %Session{} = session) do
    RetrievalTrace
    |> retained()
    |> where([trace], trace.tenant_id == ^scope.tenant_id)
    |> where([trace], trace.chat_session_id == ^session.id)
    |> order_by([trace], desc: trace.inserted_at, desc: trace.id)
    |> Repo.all()
  end

  def list_for_session(%RuntimeScope{} = scope, %Session{} = session) do
    RetrievalTrace
    |> retained()
    |> where([trace], trace.chat_session_id == ^session.id)
    |> scope_runtime_trace(scope)
    |> order_by([trace], desc: trace.inserted_at, desc: trace.id)
    |> Repo.all()
  end

  def prune_before(cutoff, opts \\ []) do
    query =
      RetrievalTrace
      |> join(:left, [t], m in Message, on: m.id == t.user_message_id)
      |> join(:left, [t], r in AgenticAssistantPlatformVe.AgentRuntime.Run,
        on: r.id == t.agent_run_id
      )
      |> where(
        [trace, m, r],
        trace.inserted_at < ^cutoff or m.retention_until <= ^DateTime.utc_now(:second) or
          r.content_expires_at <= ^DateTime.utc_now()
      )
      |> maybe_scope_tenant(opts)

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      ids = from(t in query, select: t.id)
      {count, _rows} = Repo.delete_all(from(t in RetrievalTrace, where: t.id in subquery(ids)))
      {:ok, count}
    end
  end

  defp retained(query) do
    now = DateTime.utc_now()

    from(t in query,
      left_join: m in Message,
      on: m.id == t.user_message_id,
      left_join: r in AgenticAssistantPlatformVe.AgentRuntime.Run,
      on: r.id == t.agent_run_id,
      where: t.inserted_at > ^DateTime.add(now, -30, :day),
      where: is_nil(t.user_message_id) or (m.retention_until > ^now and m.content_redacted != ""),
      where: is_nil(t.agent_run_id) or r.content_expires_at > ^now
    )
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_message_tenant(%Scope{} = scope, %Message{} = message) do
    if message.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_runtime_session(%RuntimeScope{scope_type: "tenant"} = scope, %Session{} = session) do
    if session.scope_type == "tenant" and session.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_runtime_session(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Session{} = session
       ) do
    if session.scope_type == "organization" and session.organization_id == scope.organization_id and
         session.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_runtime_message(%RuntimeScope{scope_type: "tenant"} = scope, %Message{} = message) do
    if message.scope_type == "tenant" and message.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_runtime_message(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Message{} = message
       ) do
    if message.scope_type == "organization" and message.organization_id == scope.organization_id and
         message.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp maybe_scope_tenant(query, opts) do
    case Keyword.get(opts, :tenant_id) do
      id when is_integer(id) -> where(query, [trace], trace.tenant_id == ^id)
      _other -> query
    end
  end

  defp scope_runtime_trace(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(query, [trace], trace.scope_type == "tenant" and trace.tenant_id == ^scope.tenant_id)
  end

  defp scope_runtime_trace(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [trace],
      trace.scope_type == "organization" and trace.organization_id == ^scope.organization_id and
        trace.assistant_id == ^scope.assistant_id
    )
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
    Map.merge(context.query.metadata || %{}, context.metadata || %{})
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

  defp tap_usage({:ok, %RetrievalTrace{} = trace} = result, %Scope{} = scope) do
    _ignored = Usage.record_retrieval(scope, trace)
    result
  end

  defp tap_usage(result, _scope), do: result
end
