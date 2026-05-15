defmodule ChatbotHubVe.AdminOperations do
  import Ecto.Query

  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Catalog.SyncRun
  alias ChatbotHubVe.Catalog.Workers.ProductSyncWorker
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Retention
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Integrations.Event
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.RAG.Chunk
  alias ChatbotHubVe.RAG.Embeddings.Health, as: EmbeddingHealth
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.RAG.Workers.ProductChunkIndexWorker
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Tenants.TenantOrigin
  alias ChatbotHubVe.Usage
  alias ChatbotHubVe.Usage.DailyRollup

  @recent_limit 10

  def dashboard_summary do
    %{
      tenants: count_by(Tenant, :status),
      api_keys: count_by(ApiKey, :status),
      catalog_products: count_by(ProductDocument, :catalog_status),
      sync_runs: count_by(SyncRun, :status),
      rag_chunks: count_by(Chunk, :embedding_status),
      chat_sessions: count_by(Session, :status),
      llm_attempts: count_by(Attempt, :status),
      usage_rollups: count_by(DailyRollup, :source),
      retention_backlog: Retention.backlog(),
      embedding_runtime: EmbeddingHealth.runtime_summary(),
      jobs: job_counts(),
      recent_failed_jobs: recent_failed_jobs(5)
    }
  end

  def list_tenant_rows(opts \\ []) do
    origin_counts =
      TenantOrigin
      |> group_by([origin], origin.tenant_id)
      |> select([origin], {origin.tenant_id, count(origin.id)})
      |> Repo.all()
      |> Map.new()

    Tenants.list_tenants(opts)
    |> Enum.map(fn tenant ->
      %{tenant: tenant, origin_count: Map.get(origin_counts, tenant.id, 0)}
    end)
  end

  def tenant_summary(%Tenant{} = tenant) do
    scope = Tenants.scope_for_tenant(tenant)

    %{
      api_keys: scoped_count_by(ApiKey, scope, :status),
      catalog_products: scoped_count_by(ProductDocument, scope, :catalog_status),
      sync_runs: scoped_count_by(SyncRun, scope, :status),
      rag_chunks: scoped_count_by(Chunk, scope, :embedding_status),
      chat_activity: activity_summary(scope),
      usage_rollups: scoped_count_by(DailyRollup, scope, :source),
      connections: scoped_count_by(ChatbotHubVe.Ecommerce.ConnectionSetting, scope, :status)
    }
  end

  def activity_summary(%Scope{} = scope) do
    %{
      sessions: scoped_count_by(Session, scope, :status),
      messages: scoped_count(Message, scope),
      summaries: scoped_count(SessionSummary, scope),
      turns: scoped_count_by(Turn, scope, :status),
      retrieval_traces: scoped_count(RetrievalTrace, scope),
      llm_attempts: scoped_count_by(Attempt, scope, :status),
      recent_chat_turns: recent_chat_turns(scope),
      recent_llm_attempts: recent_llm_attempts(scope),
      integration_events: scoped_count_by(Event, scope, :status),
      recent_integration_events: recent_integration_events(scope),
      usage_rollups: Usage.list_daily_rollups(scope, limit: 14),
      retention_backlog: Retention.backlog(tenant_id: scope.tenant_id),
      estimated_cost_micros: estimated_cost_micros(scope)
    }
  end

  def list_sync_runs(%Scope{} = scope, opts \\ []) do
    SyncRun
    |> where([run], run.tenant_id == ^scope.tenant_id)
    |> filter_sync_runs(opts)
    |> order_by([run], desc: run.inserted_at)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> preload(:ecommerce_connection_setting)
    |> Repo.all()
  end

  def rag_summary(%Scope{} = scope) do
    %{
      chunks_by_embedding_status: scoped_count_by(Chunk, scope, :embedding_status),
      chunks_by_status: scoped_count_by(Chunk, scope, :chunk_status),
      chunks_by_model: scoped_count_by(Chunk, scope, :embedding_model),
      chunks_by_dimension: scoped_count_by(Chunk, scope, :embedding_dimensions),
      embedding_runtime: EmbeddingHealth.runtime_summary(),
      embedding_index: EmbeddingHealth.tenant_index_summary(scope),
      failed_chunks: list_chunks(scope, embedding_status: "failed", limit: @recent_limit),
      pending_chunks: list_chunks(scope, embedding_status: "pending", limit: @recent_limit)
    }
  end

  def list_chunks(%Scope{} = scope, opts \\ []) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> filter_chunks(opts)
    |> order_by([chunk], desc: chunk.updated_at)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> preload(:catalog_product)
    |> Repo.all()
  end

  def enqueue_product_reindex(%Scope{} = scope, product_id) do
    case Repo.get_by(ProductDocument, id: product_id, tenant_id: scope.tenant_id) do
      %ProductDocument{} = product ->
        ProductChunkIndexWorker.enqueue(scope.tenant_id, product.id)

      nil ->
        {:error, :not_found}
    end
  end

  def enqueue_tenant_reindex(%Scope{} = scope) do
    product_ids =
      ProductDocument
      |> where([product], product.tenant_id == ^scope.tenant_id)
      |> where([product], product.catalog_status == "active")
      |> select([product], product.id)
      |> Repo.all()

    product_ids
    |> Enum.reduce_while({:ok, 0}, fn product_id, {:ok, count} ->
      case ProductChunkIndexWorker.enqueue(scope.tenant_id, product_id) do
        {:ok, _job} -> {:cont, {:ok, count + 1}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  def enqueue_catalog_sync(%Scope{} = scope, connection_setting_id) do
    with setting when not is_nil(setting) <-
           Ecommerce.get_connection_setting(scope, connection_setting_id),
         {:ok, _token} <- Ecommerce.resolve_connection_token(scope, setting) do
      ProductSyncWorker.enqueue(scope.tenant_id, setting.id)
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  def job_counts do
    Oban.Job
    |> group_by([job], [job.queue, job.state])
    |> select([job], %{queue: job.queue, state: job.state, count: count(job.id)})
    |> order_by([job], asc: job.queue, asc: job.state)
    |> Repo.all()
  end

  def recent_failed_jobs(limit \\ @recent_limit) do
    Oban.Job
    |> where([job], job.state in ["retryable", "cancelled", "discarded"])
    |> order_by([job], desc: job.attempted_at, desc: job.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&safe_job/1)
  end

  def recent_integration_events(%Scope{} = scope, limit \\ @recent_limit) do
    Event
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> order_by([event], desc: event.received_at, desc: event.id)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&safe_integration_event/1)
  end

  def recent_chat_turns(%Scope{} = scope, limit \\ @recent_limit) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id)
    |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
    |> limit(^limit)
    |> select([turn], %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      session_id: turn.chat_session_id,
      user_message_id: turn.user_message_id,
      assistant_message_id: turn.assistant_message_id,
      error_type: turn.error_type,
      inserted_at: turn.inserted_at,
      completed_at: turn.completed_at
    })
    |> Repo.all()
  end

  def recent_llm_attempts(%Scope{} = scope, limit \\ @recent_limit) do
    Attempt
    |> join(:left, [attempt], turn in Turn,
      on: turn.tenant_id == attempt.tenant_id and turn.user_message_id == attempt.user_message_id
    )
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
    |> limit(^limit)
    |> select([attempt, turn], %{
      id: attempt.id,
      turn_id: turn.public_id,
      session_id: attempt.chat_session_id,
      provider: attempt.provider,
      model: attempt.model,
      status: attempt.status,
      error_type: attempt.error_type,
      latency_ms: attempt.latency_ms,
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
  end

  defp count_by(schema, field) do
    schema
    |> group_by([row], field(row, ^field))
    |> select([row], {field(row, ^field), count(row.id)})
    |> Repo.all()
    |> normalize_counts()
  end

  defp scoped_count_by(schema, %Scope{} = scope, field) do
    schema
    |> where([row], row.tenant_id == ^scope.tenant_id)
    |> group_by([row], field(row, ^field))
    |> select([row], {field(row, ^field), count(row.id)})
    |> Repo.all()
    |> normalize_counts()
  end

  defp scoped_count(schema, %Scope{} = scope) do
    schema
    |> where([row], row.tenant_id == ^scope.tenant_id)
    |> Repo.aggregate(:count, :id)
  end

  defp estimated_cost_micros(%Scope{} = scope) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> select([attempt], coalesce(sum(attempt.estimated_cost_micros), 0))
    |> Repo.one()
  end

  defp normalize_counts(rows) do
    Map.new(rows, fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp filter_sync_runs(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query when is_binary(status) and status != "" ->
        where(query, [run], run.status == ^status)

      {:ecommerce_connection_setting_id, id}, query when is_integer(id) ->
        where(query, [run], run.ecommerce_connection_setting_id == ^id)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_chunks(query, opts) do
    Enum.reduce(opts, query, fn
      {:chunk_status, status}, query when is_binary(status) and status != "" ->
        where(query, [chunk], chunk.chunk_status == ^status)

      {:embedding_status, status}, query when is_binary(status) and status != "" ->
        where(query, [chunk], chunk.embedding_status == ^status)

      {_key, _value}, query ->
        query
    end)
  end

  defp safe_job(%Oban.Job{} = job) do
    %{
      id: job.id,
      queue: job.queue,
      worker: job.worker,
      state: job.state,
      attempt: job.attempt,
      max_attempts: job.max_attempts,
      inserted_at: job.inserted_at,
      attempted_at: job.attempted_at,
      errors: Enum.map(job.errors || [], &safe_job_error/1)
    }
  end

  defp safe_job_error(error) when is_map(error) do
    %{
      "at" => Map.get(error, "at"),
      "attempt" => Map.get(error, "attempt"),
      "error" => safe_error_text(Map.get(error, "error"))
    }
  end

  defp safe_job_error(error), do: %{"error" => safe_error_text(inspect(error))}

  defp safe_integration_event(%Event{} = event) do
    %{
      id: event.public_id,
      event_type: event.event_type,
      status: event.status,
      source: event.source,
      source_store_id: event.source_store_id,
      external_id: event.external_id,
      occurred_at: event.occurred_at,
      received_at: event.received_at,
      processed_at: event.processed_at,
      error_code: event.error_code
    }
  end

  defp safe_error_text(nil), do: nil

  defp safe_error_text(error) when is_binary(error) do
    error
    |> String.replace(~r/(chv_(?:wgt|int|adm)_[A-Za-z0-9_-]+)/, "[REDACTED_TOKEN]")
    |> String.replace(~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i, "\\1[REDACTED]")
    |> String.slice(0, 500)
  end

  defp safe_error_text(error), do: error |> inspect() |> safe_error_text()
end
