defmodule ChatbotHubVe.RAG.Traces do
  import Ecto.Query

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.RAG.Context
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Usage

  @sensitive_keys ~w(
    prompt prompts content raw_content message messages request response
    provider_request provider_response api_key apikey token secret password
    authorization bearer integration widget admin
  )

  def create(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Context{} = context
      ) do
    with :ok <- ensure_session_tenant(scope, session),
         :ok <- ensure_message_tenant(scope, user_message) do
      attrs =
        %{
          tenant_id: scope.tenant_id,
          chat_session_id: session.id,
          user_message_id: user_message.id,
          query_hash: context.query.query_hash,
          query_redacted: String.slice(context.query.text_redacted, 0, 1_500),
          retrieval_mode: context.retrieval_mode,
          top_k: context.query.top_k,
          result_count: length(context.results),
          live_facts_status: context.live_facts_status,
          items: Context.trace_items(context),
          metadata: safe_metadata(context.metadata)
        }

      %RetrievalTrace{}
      |> RetrievalTrace.create_changeset(attrs)
      |> Repo.insert()
      |> tap_usage(scope)
    end
  end

  def mark_completed(
        %Scope{} = scope,
        %RetrievalTrace{} = trace,
        %Message{} = assistant_message,
        %Attempt{} = attempt
      ) do
    with :ok <- ensure_trace_tenant(scope, trace),
         :ok <- ensure_message_tenant(scope, assistant_message),
         :ok <- ensure_attempt_tenant(scope, attempt) do
      trace
      |> RetrievalTrace.update_changeset(%{
        assistant_message_id: assistant_message.id,
        llm_attempt_id: attempt.id,
        metadata: safe_metadata(Map.merge(trace.metadata || %{}, %{"completed" => true}))
      })
      |> Repo.update()
    end
  end

  def list_for_session(%Scope{} = scope, %Session{} = session) do
    RetrievalTrace
    |> where([trace], trace.tenant_id == ^scope.tenant_id)
    |> where([trace], trace.chat_session_id == ^session.id)
    |> order_by([trace], desc: trace.inserted_at, desc: trace.id)
    |> Repo.all()
  end

  def prune_before(cutoff, opts \\ []) do
    query =
      RetrievalTrace
      |> where([trace], trace.inserted_at < ^cutoff)
      |> maybe_scope_tenant(opts)

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_message_tenant(%Scope{} = scope, %Message{} = message) do
    if message.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_trace_tenant(%Scope{} = scope, %RetrievalTrace{} = trace) do
    if trace.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp maybe_scope_tenant(query, opts) do
    case Keyword.get(opts, :tenant_id) do
      id when is_integer(id) -> where(query, [trace], trace.tenant_id == ^id)
      _other -> query
    end
  end

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), safe_value(value)} end)
    |> Enum.reject(fn {key, _value} -> sensitive_key?(key) end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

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
