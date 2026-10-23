defmodule AgenticAssistantPlatformVe.AdminOperations do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview

  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters,
    as: OperationsFilters

  alias AgenticAssistantPlatformVe.AdminOperations.OrganizationWorkspace
  alias AgenticAssistantPlatformVe.AdminOperations.TenantWorkspace
  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion, as: AgentMemoryConclusion
  alias AgenticAssistantPlatformVe.AgentMemory.ContextManifest, as: AgentMemoryContextManifest
  alias AgenticAssistantPlatformVe.AgentMemory.Event, as: AgentMemoryEvent
  alias AgenticAssistantPlatformVe.AgentMemory.Observation, as: AgentMemoryObservation
  alias AgenticAssistantPlatformVe.AgentMemory.PeerCard, as: AgentMemoryPeerCard
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt, as: AgentMemoryReasoningAttempt
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: AgentMemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary, as: AgentMemorySummary
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.DeriveMemoryWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.DreamWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.SummarizeSessionWorker
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorker
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health, as: EmbeddingHealth
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Usage
  alias AgenticAssistantPlatformVe.AdminOperations.NativeDiagnostics
  @recent_limit 10

  def dashboard_summary, do: OperationsOverview.load()

  def operations_overview(%OperationsFilters{} = filters, opts \\ []),
    do: OperationsOverview.load(filters, opts)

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

  def list_organization_rows(opts \\ []) do
    membership_counts =
      OrganizationTenant
      |> where([membership], membership.status == "active")
      |> group_by([membership], membership.organization_id)
      |> select([membership], {membership.organization_id, count(membership.id)})
      |> Repo.all()
      |> Map.new()

    origin_counts =
      OrganizationOrigin
      |> where([origin], origin.status == "active")
      |> group_by([origin], origin.organization_id)
      |> select([origin], {origin.organization_id, count(origin.id)})
      |> Repo.all()
      |> Map.new()

    Organizations.list_organizations(opts)
    |> Enum.map(fn %Organization{} = organization ->
      %{
        organization: organization,
        tenant_count: Map.get(membership_counts, organization.id, 0),
        origin_count: Map.get(origin_counts, organization.id, 0)
      }
    end)
  end

  def tenant_summary(%Tenant{} = tenant) do
    tenant
    |> Tenants.scope_for_tenant()
    |> tenant_workspace()
  end

  def tenant_workspace(%Scope{} = scope), do: TenantWorkspace.load(scope)

  def organization_workspace(%Organization{} = organization),
    do: OrganizationWorkspace.load(organization)

  def conversation_explorer(%Scope{} = scope, %Filters{} = filters) do
    ConversationExplorer.list(scope, filters)
  end

  def activity_summary(%Scope{} = scope) do
    %{
      sessions: scoped_count_by(Session, scope, :status),
      messages: scoped_count(Message, scope),
      summaries: scoped_count(AgentMemorySummary, scope),
      turns: scoped_count_by(Turn, scope, :status),
      retrieval_traces: scoped_count(RetrievalTrace, scope),
      dispatches: NativeDiagnostics.summary(scope),
      recent_chat_sessions: NativeDiagnostics.recent_sessions(scope),
      recent_chat_turns: recent_chat_turns(scope),
      recent_dispatches: NativeDiagnostics.dispatches(scope),
      runs: NativeDiagnostics.runs(scope),
      agent_memory: agent_memory_summary(scope),
      integration_events: scoped_count_by(Event, scope, :status),
      recent_integration_events: recent_integration_events(scope),
      usage_rollups: Usage.list_daily_rollups(scope, limit: 14),
      usage_economics: Usage.message_economics(scope),
      retention_backlog: Retention.backlog(tenant_id: scope.tenant_id),
      dispatch_accounting: NativeDiagnostics.summary(scope)
    }
  end

  def agent_memory_summary(%Scope{} = scope) do
    now = DateTime.utc_now(:second)
    expired_records = agent_memory_expired_counts(scope, now)

    %{
      sessions: scoped_count_by(AgentMemorySession, scope, :status),
      events: scoped_count(AgentMemoryEvent, scope),
      observations: scoped_count_by(AgentMemoryObservation, scope, :status),
      conclusions: scoped_count_by(AgentMemoryConclusion, scope, :status),
      peer_cards: scoped_count_by(AgentMemoryPeerCard, scope, :status),
      summaries: scoped_count_by(AgentMemorySummary, scope, :status),
      reasoning_attempts: scoped_count_by(AgentMemoryReasoningAttempt, scope, :status),
      reasoning_attempts_by_type:
        scoped_count_by(AgentMemoryReasoningAttempt, scope, :attempt_type),
      context_manifests: scoped_count(AgentMemoryContextManifest, scope),
      rejected_candidate_count: rejected_candidate_count(scope),
      expired_records: expired_records,
      expired_total: expired_records |> Map.values() |> Enum.sum(),
      queue: agent_memory_queue_counts(scope),
      recent_reasoning_attempts: recent_agent_memory_attempts(scope)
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

  def job_counts, do: OperationsOverview.job_counts()

  def recent_failed_jobs(limit \\ @recent_limit),
    do: OperationsOverview.recent_failed_jobs(limit)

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

  defdelegate turn_audit(scope, id), to: NativeDiagnostics
  defdelegate chat_session_audit(scope, id), to: NativeDiagnostics

  defdelegate recent_chat_sessions(scope, limit \\ @recent_limit),
    to: NativeDiagnostics,
    as: :recent_sessions

  def turn_workspace(scope, id, _opts \\ []), do: NativeDiagnostics.turn_audit(scope, id)

  def session_workspace(scope, id, _opts \\ []),
    do: NativeDiagnostics.chat_session_audit(scope, id)

  defp normalize_counts(rows),
    do: Map.new(rows, fn {key, count} -> {to_string(key || "unknown"), count} end)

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

  defp agent_memory_expired_counts(%Scope{} = scope, now) do
    %{
      events: expired_count(AgentMemoryEvent, scope, now),
      observations: expired_count(AgentMemoryObservation, scope, now),
      conclusions: expired_count(AgentMemoryConclusion, scope, now),
      peer_cards: expired_count(AgentMemoryPeerCard, scope, now),
      summaries: expired_count(AgentMemorySummary, scope, now),
      context_manifests: expired_count(AgentMemoryContextManifest, scope, now),
      reasoning_attempts: expired_count(AgentMemoryReasoningAttempt, scope, now)
    }
  end

  defp expired_count(schema, %Scope{} = scope, now) do
    schema
    |> where([record], record.tenant_id == ^scope.tenant_id)
    |> where([record], not is_nil(record.expires_at))
    |> where([record], record.expires_at <= ^now)
    |> Repo.aggregate(:count, :id)
  end

  defp rejected_candidate_count(%Scope{} = scope) do
    AgentMemoryReasoningAttempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.attempt_type == "memory_validation")
    |> select(
      [attempt],
      fragment(
        "coalesce(sum((?->>?)::integer), 0)",
        attempt.metadata,
        ^"quarantined_candidate_count"
      )
    )
    |> Repo.one()
  end

  defp agent_memory_queue_counts(%Scope{} = scope) do
    workers =
      Enum.map(
        [
          IngestTurnWorker,
          DeriveMemoryWorker,
          SummarizeSessionWorker,
          DreamWorker,
          PruneMemoryWorker
        ],
        &inspect/1
      )

    Oban.Job
    |> where([job], job.worker in ^workers)
    |> where(
      [job],
      fragment("?->>?", job.args, ^"tenant_id") == ^Integer.to_string(scope.tenant_id)
    )
    |> group_by([job], [job.queue, job.worker, job.state])
    |> select([job], %{
      queue: job.queue,
      worker: job.worker,
      state: job.state,
      count: count(job.id)
    })
    |> order_by([job], asc: job.queue, asc: job.worker, asc: job.state)
    |> Repo.all()
    |> Enum.map(fn row -> Map.put(row, :worker_name, worker_name(row.worker)) end)
  end

  defp recent_agent_memory_attempts(%Scope{} = scope, limit \\ @recent_limit) do
    AgentMemoryReasoningAttempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
    |> limit(^limit)
    |> select([attempt], %{
      id: attempt.id,
      attempt_type: attempt.attempt_type,
      status: attempt.status,
      provider: attempt.provider,
      model: attempt.model,
      schema_name: attempt.schema_name,
      schema_version: attempt.schema_version,
      source_start_sequence: attempt.source_start_sequence,
      source_end_sequence: attempt.source_end_sequence,
      source_event_count: fragment("coalesce(cardinality(?), 0)", attempt.source_event_ids),
      error_type: attempt.error_type,
      latency_ms: attempt.latency_ms,
      accepted_count:
        fragment("coalesce((?->>?)::integer, 0)", attempt.metadata, ^"accepted_candidate_count"),
      rejected_count:
        fragment(
          "coalesce((?->>?)::integer, 0)",
          attempt.metadata,
          ^"quarantined_candidate_count"
        ),
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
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

  defp worker_name(worker) when is_binary(worker) do
    worker
    |> String.split(".")
    |> List.last()
  end

  defp worker_name(_worker), do: "UnknownWorker"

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
end
