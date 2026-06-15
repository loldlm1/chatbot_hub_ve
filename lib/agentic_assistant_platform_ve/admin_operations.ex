defmodule AgenticAssistantPlatformVe.AdminOperations do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations.ConversationExplorer
  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.AdminOperations.Filters
  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview

  alias AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters,
    as: OperationsFilters

  alias AgenticAssistantPlatformVe.AdminOperations.OrganizationWorkspace
  alias AgenticAssistantPlatformVe.AdminOperations.SessionWorkspace
  alias AgenticAssistantPlatformVe.AdminOperations.TenantWorkspace
  alias AgenticAssistantPlatformVe.AdminOperations.TurnWorkspace
  alias AgenticAssistantPlatformVe.AdminOperations.WorkflowStateAudit
  alias AgenticAssistantPlatformVe.AgentMemory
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
  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnWorker
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits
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
      llm_attempts: scoped_count_by(Attempt, scope, :status),
      recent_chat_sessions: recent_chat_sessions(scope),
      recent_chat_turns: recent_chat_turns(scope),
      recent_llm_attempts: recent_llm_attempts(scope),
      recent_workflow_steps: recent_workflow_steps(scope),
      agent_memory: agent_memory_summary(scope),
      integration_events: scoped_count_by(Event, scope, :status),
      recent_integration_events: recent_integration_events(scope),
      usage_rollups: Usage.list_daily_rollups(scope, limit: 14),
      usage_economics: Usage.message_economics(scope),
      retention_backlog: Retention.backlog(tenant_id: scope.tenant_id),
      estimated_cost_micros: estimated_cost_micros(scope)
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
      workflow_phase: fragment("?->>?", attempt.metadata, "workflow_phase"),
      prompt_budget_mode:
        fragment(
          "coalesce(?->>?, ?->>?)",
          attempt.metadata,
          "prompt_budget_mode",
          attempt.metadata,
          "context_budget_mode"
        ),
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      route_candidate_id: fragment("?->>?", attempt.metadata, "route_candidate_id"),
      route_candidate_index: fragment("?->>?", attempt.metadata, "route_candidate_index"),
      route_candidate_role: fragment("?->>?", attempt.metadata, "route_candidate_role"),
      route_candidate_provider_strategy:
        fragment("?->>?", attempt.metadata, "route_candidate_provider_strategy"),
      llm_response_retry_budget: fragment("?->>?", attempt.metadata, "llm_response_retry_budget"),
      llm_response_retry_remaining:
        fragment("?->>?", attempt.metadata, "llm_response_retry_remaining"),
      response_retry_decision: fragment("?->>?", attempt.metadata, "response_retry_decision"),
      reasoning_preserved: fragment("?->>?", attempt.metadata, "reasoning_preserved"),
      provider_correlation: fragment("?->?", attempt.metadata, "provider_correlation"),
      openrouter: fragment("?->?", attempt.metadata, "openrouter"),
      provider_pacing: fragment("?->?", attempt.metadata, "provider_pacing"),
      provider_retry: fragment("?->?", attempt.metadata, "provider_retry"),
      contract_failure: fragment("?->>?", attempt.metadata, "contract_failure"),
      planner_output_length: fragment("?->>?", attempt.metadata, "planner_output_length"),
      planner_output_sha256: fragment("?->>?", attempt.metadata, "planner_output_sha256"),
      planner_output_excerpt_redacted:
        fragment("?->>?", attempt.metadata, "planner_output_excerpt_redacted"),
      json_error_position: fragment("?->>?", attempt.metadata, "json_error_position"),
      json_error_token: fragment("?->>?", attempt.metadata, "json_error_token"),
      response_parse_error: fragment("?->>?", attempt.metadata, "response_parse_error"),
      finish_reason: fragment("?->>?", attempt.metadata, "finish_reason"),
      choice_count: fragment("?->>?", attempt.metadata, "choice_count"),
      message_content_type: fragment("?->>?", attempt.metadata, "message_content_type"),
      message_content_length: fragment("?->>?", attempt.metadata, "message_content_length"),
      message_reasoning_type: fragment("?->>?", attempt.metadata, "message_reasoning_type"),
      message_reasoning_length: fragment("?->>?", attempt.metadata, "message_reasoning_length"),
      message_reasoning_details_count:
        fragment("?->>?", attempt.metadata, "message_reasoning_details_count"),
      message_refusal_present: fragment("?->>?", attempt.metadata, "message_refusal_present"),
      structured_output_requested:
        fragment("?->>?", attempt.metadata, "structured_output_requested"),
      structured_output_strict: fragment("?->>?", attempt.metadata, "structured_output_strict"),
      structured_output_schema_name:
        fragment("?->>?", attempt.metadata, "structured_output_schema_name"),
      structured_output_schema_sha256:
        fragment("?->>?", attempt.metadata, "structured_output_schema_sha256"),
      structured_output_schema_bytes:
        fragment("?->>?", attempt.metadata, "structured_output_schema_bytes"),
      response_format_sent: fragment("?->>?", attempt.metadata, "response_format_sent"),
      structured_outputs_sent: fragment("?->>?", attempt.metadata, "structured_outputs_sent"),
      tools_sent: fragment("?->>?", attempt.metadata, "tools_sent"),
      tool_choice_sent: fragment("?->>?", attempt.metadata, "tool_choice_sent"),
      tool_choice_value: fragment("?->>?", attempt.metadata, "tool_choice_value"),
      native_tool_round: fragment("?->>?", attempt.metadata, "native_tool_round"),
      native_tool_status: fragment("?->>?", attempt.metadata, "native_tool_status"),
      provider_require_parameters:
        fragment("?->>?", attempt.metadata, "provider_require_parameters"),
      reasoning_enabled: fragment("?->>?", attempt.metadata, "reasoning_enabled"),
      reasoning_effort: fragment("?->>?", attempt.metadata, "reasoning_effort"),
      reasoning_format: fragment("?->>?", attempt.metadata, "reasoning_format"),
      reasoning_exclude: fragment("?->>?", attempt.metadata, "reasoning_exclude"),
      reasoning_policy: fragment("?->>?", attempt.metadata, "reasoning_policy"),
      status: attempt.status,
      error_type: attempt.error_type,
      latency_ms: attempt.latency_ms,
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
  end

  def recent_workflow_steps(%Scope{} = scope, limit \\ @recent_limit) do
    WorkflowStep
    |> join(:inner, [step], turn in Turn,
      on: turn.tenant_id == step.tenant_id and turn.id == step.chat_turn_id
    )
    |> join(:left, [step, _turn], attempt in Attempt,
      on: attempt.tenant_id == step.tenant_id and attempt.id == step.llm_attempt_id
    )
    |> where([step], step.tenant_id == ^scope.tenant_id)
    |> order_by([step], desc: step.inserted_at, desc: step.id)
    |> limit(^limit)
    |> select([step, turn, attempt], %{
      turn_id: turn.public_id,
      step_index: step.step_index,
      stage: step.stage,
      status: step.status,
      workflow_contract: fragment("?->>?", step.metadata, "workflow_contract"),
      answer_kind: fragment("?->>?", step.metadata, "answer_kind"),
      final_effort: fragment("?->>?", step.metadata, "final_effort"),
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      error_type: fragment("?->>?", step.metadata, "error_type"),
      latency_ms: attempt.latency_ms,
      inserted_at: step.inserted_at
    })
    |> Repo.all()
  end

  def turn_audit(%Scope{} = scope, turn_public_id) when is_binary(turn_public_id) do
    turn =
      Turn
      |> where([turn], turn.tenant_id == ^scope.tenant_id)
      |> where([turn], turn.public_id == ^turn_public_id)
      |> preload([:session, :user_message, :assistant_message])
      |> Repo.one()

    case turn do
      %Turn{} = turn ->
        attempts = attempts_for_turn(scope, turn)
        attempt_ids = Enum.map(attempts, & &1.id)
        workflow_steps = workflow_steps_for_turn(scope, turn)
        runtime_diagnostics = runtime_diagnostics_for_turn(scope, turn, workflow_steps)

        {:ok,
         %{
           turn: safe_turn(turn),
           session: safe_session(turn.session),
           context_messages: turn_context_messages(scope, turn),
           assistant_message: safe_message(turn.assistant_message),
           current_summary: current_session_summary(scope, turn.session),
           workflow_steps: workflow_steps,
           workflow_state_snapshots: WorkflowStateAudit.list_for_turn(scope, turn),
           attempts: attempts,
           primary_diagnosis: primary_diagnosis(attempts, runtime_diagnostics),
           structured_output_audits: StructuredOutputAudits.list_for_attempts(scope, attempt_ids),
           tool_loop_audits: ToolLoopAudits.list_for_attempts(scope, attempt_ids),
           provider_path_events: ProviderPathEvents.list_for_attempts(scope, attempt_ids),
           provider_path_statistics: ProviderPathEvents.recent_statistics(scope),
           context_manifests:
             scope
             |> ContextManifests.list_for_attempts(attempt_ids)
             |> Enum.map(&safe_context_manifest/1),
           retrieval_traces: retrieval_traces_for_turn(scope, turn),
           rendered_grounding: rendered_grounding(turn.assistant_message),
           usage: usage_for_turn(scope, turn),
           runtime_diagnostics: runtime_diagnostics
         }}

      nil ->
        {:error, :not_found}
    end
  end

  def turn_audit(%Scope{}, _turn_public_id), do: {:error, :not_found}

  def turn_workspace(%Scope{} = scope, turn_public_id, opts \\ [])
      when is_binary(turn_public_id) and is_list(opts) do
    with {:ok, audit} <- turn_audit(scope, turn_public_id) do
      {:ok, TurnWorkspace.from_audit(audit, opts)}
    end
  end

  def recent_chat_sessions(%Scope{} = scope, limit \\ @recent_limit) do
    Session
    |> where([session], session.tenant_id == ^scope.tenant_id)
    |> order_by([session], desc: session.last_seen_at, desc: session.id)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(fn session ->
      %{
        session: safe_session(session),
        analytics: session_analytics(scope, session),
        memory: agent_memory_context(scope, session)
      }
    end)
  end

  def chat_session_audit(%Scope{} = scope, session_public_id) when is_binary(session_public_id) do
    session =
      Session
      |> where([session], session.tenant_id == ^scope.tenant_id)
      |> where([session], session.public_id == ^session_public_id)
      |> Repo.one()

    case session do
      %Session{} = session ->
        messages = messages_for_session(scope, session, limit: 80)
        memory = agent_memory_context(scope, session)
        current_summary = current_session_summary(scope, session)
        turns = turns_for_session(scope, session)
        attempts = attempts_for_session(scope, session)
        attempt_ids = Enum.map(attempts, & &1.id)
        traces = retrieval_traces_for_session(scope, session)
        workflow_steps = workflow_steps_for_session(scope, session)

        runtime_diagnostics =
          runtime_diagnostics_for_session(scope, session, turns, workflow_steps)

        prompt_budget = prompt_budget_for_session(session, attempts)

        {:ok,
         %{
           session: safe_session(session),
           analytics: session_analytics(scope, session, attempts: attempts, messages: messages),
           transcript:
             messages
             |> Enum.take(-10)
             |> Enum.map(&safe_message/1),
           memory: memory,
           context_budget:
             context_budget_estimate(messages, current_summary, memory, prompt_budget),
           context_audit: context_audit(messages, current_summary),
           current_summary: current_summary,
           summaries: summaries_for_session(scope, session),
           turns: turns,
           workflow_steps: workflow_steps,
           workflow_state_snapshots: WorkflowStateAudit.list_for_attempts(scope, attempt_ids),
           attempts: attempts,
           primary_diagnosis: primary_diagnosis(attempts, runtime_diagnostics),
           structured_output_audits: StructuredOutputAudits.list_for_attempts(scope, attempt_ids),
           tool_loop_audits: ToolLoopAudits.list_for_attempts(scope, attempt_ids),
           provider_path_events: ProviderPathEvents.list_for_attempts(scope, attempt_ids),
           provider_path_statistics: ProviderPathEvents.recent_statistics(scope),
           retrieval_traces: traces,
           failure_summary: failure_summary(attempts),
           runtime_diagnostics: runtime_diagnostics,
           runtime_failure_summary: runtime_failure_summary(runtime_diagnostics)
         }}

      nil ->
        {:error, :not_found}
    end
  end

  def chat_session_audit(%Scope{}, _session_public_id), do: {:error, :not_found}

  def session_workspace(%Scope{} = scope, session_public_id, opts \\ [])
      when is_binary(session_public_id) and is_list(opts) do
    with {:ok, audit} <- chat_session_audit(scope, session_public_id) do
      {:ok, SessionWorkspace.from_audit(audit, opts)}
    end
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

  defp messages_for_session(%Scope{} = scope, %Session{} = session, opts \\ []) do
    Message
    |> where([message], message.tenant_id == ^scope.tenant_id)
    |> where([message], message.chat_session_id == ^session.id)
    |> order_by([message], desc: message.sequence)
    |> limit(^Keyword.get(opts, :limit, 80))
    |> Repo.all()
    |> Enum.reverse()
  end

  defp turns_for_session(%Scope{} = scope, %Session{} = session) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id)
    |> where([turn], turn.chat_session_id == ^session.id)
    |> order_by([turn], asc: turn.inserted_at, asc: turn.id)
    |> preload([:user_message, :assistant_message])
    |> Repo.all()
    |> Enum.map(&safe_turn_row/1)
  end

  defp attempts_for_session(%Scope{} = scope, %Session{} = session) do
    Attempt
    |> join(:left, [attempt], turn in Turn,
      on:
        turn.tenant_id == attempt.tenant_id and
          turn.chat_session_id == attempt.chat_session_id and
          turn.user_message_id == attempt.user_message_id
    )
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.chat_session_id == ^session.id)
    |> order_by([attempt], asc: attempt.inserted_at, asc: attempt.id)
    |> select([attempt, turn], %{
      id: attempt.id,
      turn_id: turn.public_id,
      provider: attempt.provider,
      model: attempt.model,
      workflow_phase: fragment("?->>?", attempt.metadata, "workflow_phase"),
      workflow_contract: fragment("?->>?", attempt.metadata, "workflow_contract"),
      prompt_budget_mode:
        fragment(
          "coalesce(?->>?, ?->>?)",
          attempt.metadata,
          "prompt_budget_mode",
          attempt.metadata,
          "context_budget_mode"
        ),
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      route_candidate_id: fragment("?->>?", attempt.metadata, "route_candidate_id"),
      route_candidate_index: fragment("?->>?", attempt.metadata, "route_candidate_index"),
      route_candidate_role: fragment("?->>?", attempt.metadata, "route_candidate_role"),
      route_candidate_provider_strategy:
        fragment("?->>?", attempt.metadata, "route_candidate_provider_strategy"),
      llm_response_retry_budget: fragment("?->>?", attempt.metadata, "llm_response_retry_budget"),
      llm_response_retry_remaining:
        fragment("?->>?", attempt.metadata, "llm_response_retry_remaining"),
      response_retry_decision: fragment("?->>?", attempt.metadata, "response_retry_decision"),
      ordered_route_exhausted: fragment("?->>?", attempt.metadata, "ordered_route_exhausted"),
      ordered_route_fallback_reason:
        fragment("?->>?", attempt.metadata, "ordered_route_fallback_reason"),
      terminal_failure_reason: fragment("?->>?", attempt.metadata, "terminal_failure_reason"),
      reasoning_preserved: fragment("?->>?", attempt.metadata, "reasoning_preserved"),
      provider_correlation: fragment("?->?", attempt.metadata, "provider_correlation"),
      openrouter: fragment("?->?", attempt.metadata, "openrouter"),
      provider_pacing: fragment("?->?", attempt.metadata, "provider_pacing"),
      provider_retry: fragment("?->?", attempt.metadata, "provider_retry"),
      status: attempt.status,
      error_type: attempt.error_type,
      failure_category: fragment("?->>?", attempt.metadata, "failure_category"),
      failure_subcategory: fragment("?->>?", attempt.metadata, "failure_subcategory"),
      retry_economics: fragment("?->>?", attempt.metadata, "retry_economics"),
      same_route_retry: fragment("?->>?", attempt.metadata, "same_route_retry"),
      route_fallback: fragment("?->>?", attempt.metadata, "route_fallback"),
      capability_gap_recoverable:
        fragment("?->>?", attempt.metadata, "capability_gap_recoverable"),
      capability_gap_recovered: fragment("?->>?", attempt.metadata, "capability_gap_recovered"),
      capability_gap_category: fragment("?->>?", attempt.metadata, "capability_gap_category"),
      capability_gap_recovery_reason:
        fragment("?->>?", attempt.metadata, "capability_gap_recovery_reason"),
      contract_failure: fragment("?->>?", attempt.metadata, "contract_failure"),
      strict_schema_failure_category:
        fragment("?->>?", attempt.metadata, "strict_schema_failure_category"),
      planner_output_length: fragment("?->>?", attempt.metadata, "planner_output_length"),
      planner_output_sha256: fragment("?->>?", attempt.metadata, "planner_output_sha256"),
      planner_output_excerpt_redacted:
        fragment("?->>?", attempt.metadata, "planner_output_excerpt_redacted"),
      json_error_position: fragment("?->>?", attempt.metadata, "json_error_position"),
      json_error_token: fragment("?->>?", attempt.metadata, "json_error_token"),
      response_parse_error: fragment("?->>?", attempt.metadata, "response_parse_error"),
      finish_reason: fragment("?->>?", attempt.metadata, "finish_reason"),
      choice_count: fragment("?->>?", attempt.metadata, "choice_count"),
      message_content_type: fragment("?->>?", attempt.metadata, "message_content_type"),
      message_content_length: fragment("?->>?", attempt.metadata, "message_content_length"),
      message_reasoning_type: fragment("?->>?", attempt.metadata, "message_reasoning_type"),
      message_reasoning_length: fragment("?->>?", attempt.metadata, "message_reasoning_length"),
      message_reasoning_details_count:
        fragment("?->>?", attempt.metadata, "message_reasoning_details_count"),
      message_refusal_present: fragment("?->>?", attempt.metadata, "message_refusal_present"),
      structured_output_requested:
        fragment("?->>?", attempt.metadata, "structured_output_requested"),
      structured_output_strict: fragment("?->>?", attempt.metadata, "structured_output_strict"),
      structured_output_schema_name:
        fragment("?->>?", attempt.metadata, "structured_output_schema_name"),
      structured_output_schema_sha256:
        fragment("?->>?", attempt.metadata, "structured_output_schema_sha256"),
      structured_output_schema_bytes:
        fragment("?->>?", attempt.metadata, "structured_output_schema_bytes"),
      response_format_sent: fragment("?->>?", attempt.metadata, "response_format_sent"),
      diagnosis_group_id: attempt.user_message_id,
      tools_sent: fragment("?->>?", attempt.metadata, "tools_sent"),
      provider_require_parameters:
        fragment("?->>?", attempt.metadata, "provider_require_parameters"),
      reasoning_enabled: fragment("?->>?", attempt.metadata, "reasoning_enabled"),
      reasoning_effort: fragment("?->>?", attempt.metadata, "reasoning_effort"),
      reasoning_format: fragment("?->>?", attempt.metadata, "reasoning_format"),
      reasoning_exclude: fragment("?->>?", attempt.metadata, "reasoning_exclude"),
      reasoning_policy: fragment("?->>?", attempt.metadata, "reasoning_policy"),
      attempt_number: attempt.attempt_number,
      input_message_count: attempt.input_message_count,
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      provider_usage_total_tokens:
        fragment("?->>?", attempt.metadata, "provider_usage_total_tokens"),
      estimated_cost_micros: attempt.estimated_cost_micros,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros,
      latency_ms: attempt.latency_ms,
      wall_elapsed_ms: fragment("?->>?", attempt.metadata, "wall_elapsed_ms"),
      provider_elapsed_ms: fragment("?->>?", attempt.metadata, "provider_elapsed_ms"),
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
    |> attach_attempt_diagnoses()
  end

  defp workflow_steps_for_session(%Scope{} = scope, %Session{} = session) do
    WorkflowStep
    |> join(:inner, [step], turn in Turn,
      on: turn.tenant_id == step.tenant_id and turn.id == step.chat_turn_id
    )
    |> join(:left, [step, _turn], attempt in Attempt,
      on: attempt.tenant_id == step.tenant_id and attempt.id == step.llm_attempt_id
    )
    |> where(
      [step, turn],
      step.tenant_id == ^scope.tenant_id and turn.chat_session_id == ^session.id
    )
    |> order_by([step], asc: step.inserted_at, asc: step.id)
    |> select([step, turn, attempt], %{
      turn_id: turn.public_id,
      step_index: step.step_index,
      stage: step.stage,
      status: step.status,
      metadata: step.metadata,
      attempt_id: attempt.id,
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      provider: attempt.provider,
      model: attempt.model,
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      estimated_cost_micros: attempt.estimated_cost_micros,
      latency_ms: attempt.latency_ms,
      inserted_at: step.inserted_at
    })
    |> Repo.all()
  end

  defp retrieval_traces_for_session(%Scope{} = scope, %Session{} = session) do
    RetrievalTrace
    |> where([trace], trace.tenant_id == ^scope.tenant_id)
    |> where([trace], trace.chat_session_id == ^session.id)
    |> order_by([trace], asc: trace.inserted_at, asc: trace.id)
    |> select([trace], %{
      id: trace.public_id,
      query_redacted: trace.query_redacted,
      retrieval_mode: trace.retrieval_mode,
      top_k: trace.top_k,
      result_count: trace.result_count,
      live_facts_status: trace.live_facts_status,
      items: trace.items,
      inserted_at: trace.inserted_at
    })
    |> Repo.all()
  end

  defp session_analytics(%Scope{} = scope, %Session{} = session, opts \\ []) do
    messages = Keyword.get_lazy(opts, :messages, fn -> messages_for_session(scope, session) end)
    attempts = Keyword.get_lazy(opts, :attempts, fn -> attempts_for_session(scope, session) end)
    turns = Keyword.get_lazy(opts, :turns, fn -> turns_for_session(scope, session) end)
    assistant_messages = Enum.filter(messages, &(&1.role == "assistant"))

    %{
      total_turns: length(turns),
      total_messages: length(messages),
      provider_requests: length(attempts),
      input_tokens: Enum.sum(Enum.map(attempts, &(&1.input_tokens || 0))),
      output_tokens: Enum.sum(Enum.map(attempts, &(&1.output_tokens || 0))),
      estimated_cost_micros: Enum.sum(Enum.map(attempts, &(&1.estimated_cost_micros || 0))),
      average_latency_ms: average(Enum.map(attempts, & &1.latency_ms)),
      failed_attempts: Enum.count(attempts, &(&1.status in ["failed", "retrying"])),
      failure_counts: failure_summary(attempts),
      unsupported_product_answers: Enum.count(assistant_messages, &unsupported_answer?/1),
      recommendation_card_uses: Enum.count(assistant_messages, &card_answer?/1),
      turns_to_first_useful_answer: turns_to_first_useful_answer(messages)
    }
  end

  defp safe_turn_row(%Turn{} = turn) do
    %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      error_type: turn.error_type,
      user_message_id: turn.user_message_id,
      assistant_message_id: turn.assistant_message_id,
      inserted_at: turn.inserted_at,
      started_at: turn.started_at,
      deadline_at: turn.deadline_at,
      completed_at: turn.completed_at,
      user_preview: message_preview(turn.user_message),
      assistant_preview: message_preview(turn.assistant_message)
    }
  end

  defp message_preview(%Message{content_redacted: content}) when is_binary(content) do
    String.slice(content, 0, 180)
  end

  defp message_preview(_message), do: nil

  defp agent_memory_context(%Scope{} = scope, %Session{} = session) do
    case AgentMemory.get_session_by_chat_session(scope, session) do
      nil ->
        nil

      memory_session ->
        case AgentMemory.query_context(scope, memory_session,
               query: "",
               summary_limit: 4,
               peer_card_limit: 8,
               memory_limit: 12
             ) do
          {:ok, context} -> safe_agent_memory_context(context)
          {:error, _reason} -> nil
        end
    end
  end

  defp safe_agent_memory_context(context) when is_map(context) do
    summaries = context |> Map.get(:summaries, []) |> Enum.map(&safe_memory_item/1)
    peer_cards = context |> Map.get(:peer_cards, []) |> Enum.map(&safe_memory_item/1)
    observations = context |> Map.get(:observations, []) |> Enum.map(&safe_memory_item/1)
    conclusions = context |> Map.get(:conclusions, []) |> Enum.map(&safe_memory_item/1)

    %{
      observed_peer: safe_memory_item(Map.get(context, :observed_peer)),
      summaries: summaries,
      peer_cards: peer_cards,
      observations: observations,
      conclusions: conclusions,
      memory: context |> Map.get(:memory, []) |> Enum.map(&safe_memory_item/1),
      counts: %{
        summaries: length(summaries),
        peer_cards: length(peer_cards),
        observations: length(observations),
        conclusions: length(conclusions)
      },
      metadata: safe_agent_memory_metadata(Map.get(context, :metadata))
    }
  end

  defp safe_memory_item(nil), do: nil

  defp safe_memory_item(%{} = item) do
    item
    |> Map.take([
      :id,
      :type,
      :summary_type,
      :entry_type,
      :status,
      :level,
      :conclusion_type,
      :confidence,
      :content,
      :privacy_class,
      :source,
      :perspective,
      :score,
      :peer_key,
      :peer_type,
      :display_label
    ])
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp safe_memory_item(_item), do: nil

  defp safe_agent_memory_metadata(metadata) when is_map(metadata) do
    Map.take(metadata, [
      :surface,
      :raw_transcript_included,
      :provider_payload_included,
      :result_count,
      :retrieval_mode,
      :embedding_status,
      :deterministic_fallback,
      :fallback_used
    ])
  end

  defp safe_agent_memory_metadata(_metadata), do: %{}

  defp context_budget_estimate(messages, current_summary, memory, %PromptBudget{} = prompt_budget) do
    sources = %{
      "system" =>
        PromptBudget.estimate_tokens(
          AgenticAssistantPlatformVe.Chat.PromptBuilder.system_prompt()
        ),
      "agent_memory_summary" => summary_tokens(current_summary),
      "agent_memory_peer_cards" => memory_items_tokens(memory, :peer_cards),
      "agent_memory_items" =>
        memory_items_tokens(memory, :observations) + memory_items_tokens(memory, :conclusions),
      "recent_transcript" => PromptBudget.messages_tokens(messages)
    }

    %{
      total_input_tokens_estimate: sources |> Map.values() |> Enum.sum(),
      target_input_tokens: prompt_budget.target_input_tokens,
      normal_input_cap_tokens: prompt_budget.normal_input_cap_tokens,
      soft_overflow_tokens: prompt_budget.soft_overflow_tokens,
      hard_input_cap_tokens: prompt_budget.hard_input_cap_tokens,
      session_compaction_min_tokens: prompt_budget.session_compaction_min_tokens,
      session_compaction_max_tokens: prompt_budget.session_compaction_max_tokens,
      budget_mode: prompt_budget.metadata[:budget_mode] || "custom",
      sources: sources
    }
  end

  defp context_audit(messages, current_summary) do
    %{
      retained_message_count: length(messages),
      retained_transcript_tokens: PromptBudget.messages_tokens(messages),
      prompt_context_policy: "agent_memory_context_assembler_v1",
      has_current_summary: is_map(current_summary),
      current_summary_type: current_summary && current_summary.summary_type,
      current_summary_tokens: summary_tokens(current_summary)
    }
  end

  defp summary_tokens(%{summary_token_estimate: tokens}) when is_integer(tokens), do: tokens
  defp summary_tokens(_summary), do: 0

  defp memory_items_tokens(memory, key) when is_map(memory) do
    memory
    |> Map.get(key, [])
    |> List.wrap()
    |> Enum.reduce(0, fn item, total ->
      total + PromptBudget.estimate_tokens(item_content(item))
    end)
  end

  defp memory_items_tokens(_memory, _key), do: 0

  defp item_content(%{content: content}) when is_binary(content), do: content
  defp item_content(%{"content" => content}) when is_binary(content), do: content
  defp item_content(_item), do: ""

  defp safe_context_manifest(manifest) do
    safe_manifest =
      PromptManifest.scrub(%{
        "layers" => manifest.layers || [],
        "source_tokens" => manifest.source_tokens || %{},
        "input_token_estimate" => manifest.input_token_estimate || 0,
        "memory_snapshot" => manifest.memory_snapshot || %{},
        "summary_snapshot" => manifest.summary_snapshot || %{},
        "transcript_range" => manifest.transcript_range || %{},
        "recall" => manifest.recall || %{},
        "metadata" => manifest.metadata || %{}
      })

    %{
      id: manifest.id,
      llm_attempt_id: manifest.llm_attempt_id,
      workflow_phase: manifest.workflow_phase,
      input_message_count: manifest.input_message_count,
      input_token_estimate: safe_manifest["input_token_estimate"],
      layers: safe_manifest["layers"],
      source_tokens: safe_manifest["source_tokens"],
      memory_snapshot: safe_manifest["memory_snapshot"],
      summary_snapshot: safe_manifest["summary_snapshot"],
      transcript_range: safe_manifest["transcript_range"],
      recall: safe_manifest["recall"],
      metadata: safe_manifest["metadata"],
      inserted_at: manifest.inserted_at
    }
  end

  defp failure_summary(attempts) do
    attempts
    |> Enum.filter(&(&1.status in ["failed", "retrying"]))
    |> Enum.group_by(&failure_category/1)
    |> Map.new(fn {category, rows} -> {category, length(rows)} end)
  end

  defp failure_category(%{failure_category: category})
       when is_binary(category) and category != "",
       do: category

  defp failure_category(%{error_type: "timeout"}), do: "receive_timeout"
  defp failure_category(%{error_type: "rate_limited"}), do: "rate_limited"
  defp failure_category(%{error_type: "provider_unavailable"}), do: "provider_unavailable"
  defp failure_category(%{contract_failure: "invalid_json"}), do: "invalid_structured_output"
  defp failure_category(%{contract_failure: "blank_answer_text"}), do: "blank_structured_answer"

  defp failure_category(%{contract_failure: "structured_output_truncated_no_content"}),
    do: "structured_output_truncated"

  defp failure_category(%{contract_failure: failure}) when is_binary(failure) and failure != "",
    do: "structured_contract_failure"

  defp failure_category(%{error_type: nil}), do: "none"
  defp failure_category(_attempt), do: "unknown_provider_failure"

  defp unsupported_answer?(%Message{content_redacted: content, metadata: metadata}) do
    mode = get_in(metadata || %{}, ["grounding", "presentation", "mode"])

    mode == "none" and
      is_binary(content) and
      String.contains?(String.downcase(content), [
        "no tenemos",
        "no dispon",
        "no contamos",
        "no hay",
        "no encontre",
        "no encontr"
      ])
  end

  defp card_answer?(%Message{metadata: metadata}) do
    case get_in(metadata || %{}, ["grounding", "citations"]) do
      cards when is_list(cards) and cards != [] -> true
      _other -> false
    end
  end

  defp turns_to_first_useful_answer(messages) do
    messages
    |> Enum.filter(&(&1.role == "assistant"))
    |> Enum.find_index(fn message ->
      not unsupported_answer?(message) or card_answer?(message)
    end)
    |> case do
      nil -> nil
      index -> index + 1
    end
  end

  defp average(values) do
    values =
      values
      |> Enum.filter(&is_integer/1)

    case values do
      [] -> nil
      values -> div(Enum.sum(values), length(values))
    end
  end

  defp prompt_budget_for_session(%Session{metadata: metadata}, attempts) do
    mode =
      prompt_budget_mode_from_metadata(metadata) ||
        attempts
        |> Enum.map(& &1[:prompt_budget_mode])
        |> Enum.find(&valid_prompt_budget_mode?/1) ||
        "8k"

    PromptBudget.new(mode: mode)
  end

  defp prompt_budget_mode_from_metadata(metadata) when is_map(metadata) do
    metadata["prompt_budget_mode"]
  end

  defp prompt_budget_mode_from_metadata(_metadata), do: nil

  defp valid_prompt_budget_mode?(mode), do: mode in ["8k", "16k", "32k"]

  defp safe_turn(%Turn{} = turn) do
    %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      error_type: turn.error_type,
      inserted_at: turn.inserted_at,
      started_at: turn.started_at,
      deadline_at: turn.deadline_at,
      completed_at: turn.completed_at,
      metadata: safe_audit_metadata(turn.metadata)
    }
  end

  defp primary_diagnosis(attempts, runtime_diagnostics) do
    FailureDiagnosis.primary(
      Enum.map(attempts, & &1.diagnosis) ++ Enum.map(runtime_diagnostics, & &1.diagnosis)
    )
  end

  defp runtime_diagnostics_for_turn(%Scope{} = scope, %Turn{} = turn, workflow_steps) do
    [turn]
    |> runtime_diagnostic_rows(scope, workflow_steps)
    |> attach_runtime_diagnoses()
  end

  defp runtime_diagnostics_for_session(
         %Scope{} = scope,
         %Session{} = session,
         safe_turns,
         workflow_steps
       ) do
    turns =
      Turn
      |> where([turn], turn.tenant_id == ^scope.tenant_id)
      |> where([turn], turn.chat_session_id == ^session.id)
      |> order_by([turn], asc: turn.inserted_at, asc: turn.id)
      |> Repo.all()

    turn_public_ids = MapSet.new(Enum.map(safe_turns, & &1.id))

    turns
    |> Enum.filter(&MapSet.member?(turn_public_ids, &1.public_id))
    |> runtime_diagnostic_rows(scope, workflow_steps)
    |> attach_runtime_diagnoses()
  end

  defp runtime_diagnostic_rows(turns, %Scope{} = scope, workflow_steps) do
    runtime_turn_rows(turns) ++
      workflow_step_runtime_rows(workflow_steps) ++
      runtime_warning_rows(turns) ++
      runtime_job_rows(scope, turns)
  end

  defp runtime_turn_rows(turns) do
    turns
    |> Enum.filter(&runtime_failed_turn?/1)
    |> Enum.map(fn turn ->
      metadata = turn.metadata || %{}

      %{
        origin: "platform_turn_lifecycle",
        turn_id: turn.public_id,
        worker:
          if(metadata["timeout_layer"] == "backend_watchdog", do: inspect(TurnDeadlineWorker)),
        job_id: nil,
        state: turn.status,
        attempt: nil,
        max_attempts: nil,
        inserted_at: turn.completed_at || turn.updated_at || turn.inserted_at,
        attempted_at: turn.completed_at || turn.updated_at || turn.inserted_at,
        latest_error: nil,
        error_type: safe_error_text(turn.error_type),
        failure_category: safe_error_text(metadata["failure_category"]),
        timeout_layer: safe_error_text(metadata["timeout_layer"]),
        stage: "turn_lifecycle"
      }
    end)
  end

  defp runtime_failed_turn?(%Turn{status: "failed", metadata: metadata}) do
    metadata = metadata || %{}

    metadata["failure_category"] == "backend_turn_deadline" or
      metadata["timeout_layer"] == "backend_watchdog"
  end

  defp runtime_failed_turn?(%Turn{}), do: false

  defp workflow_step_runtime_rows(workflow_steps) do
    workflow_steps
    |> Enum.filter(&(&1.status == "failed"))
    |> Enum.map(fn step ->
      metadata = Map.get(step, :metadata, %{}) || %{}

      %{
        origin: "platform_workflow_step",
        turn_id: step.turn_id,
        worker: nil,
        job_id: nil,
        state: step.status,
        attempt: nil,
        max_attempts: nil,
        inserted_at: Map.get(step, :inserted_at),
        attempted_at: Map.get(step, :inserted_at),
        latest_error: safe_error_text(metadata["reason"] || metadata["contract_failure"]),
        error_type: safe_error_text(metadata["error_type"]),
        failure_category: safe_error_text(metadata["failure_category"]),
        timeout_layer: nil,
        stage: safe_error_text(step.stage)
      }
    end)
  end

  defp attach_runtime_diagnoses(rows) do
    Enum.map(rows, fn row ->
      Map.put(row, :diagnosis, FailureDiagnosis.diagnose(row, recovered: false))
    end)
  end

  defp runtime_warning_rows(turns) do
    Enum.flat_map(turns, fn turn ->
      turn.metadata
      |> Kernel.||(%{})
      |> Map.get("runtime_warnings", [])
      |> List.wrap()
      |> Enum.filter(&is_map/1)
      |> Enum.map(fn warning ->
        %{
          origin: "platform_runtime_warning",
          turn_id: turn.public_id,
          worker: inspect(TurnWorker),
          job_id: nil,
          state: "completed_with_warning",
          attempt: nil,
          max_attempts: nil,
          inserted_at: turn.completed_at || turn.updated_at || turn.inserted_at,
          attempted_at: turn.completed_at || turn.updated_at || turn.inserted_at,
          latest_error: safe_error_text(warning["message"]),
          error_type: safe_error_text(warning["error_type"]),
          failure_category: safe_error_text(warning["failure_category"]),
          timeout_layer: safe_error_text(warning["timeout_layer"]),
          stage: safe_error_text(warning["stage"])
        }
      end)
    end)
  end

  defp runtime_job_rows(%Scope{} = scope, turns) do
    turn_ids = Enum.map(turns, &Integer.to_string(&1.id))
    turn_ids_by_internal_id = Map.new(turns, &{Integer.to_string(&1.id), &1.public_id})

    if turn_ids == [] do
      []
    else
      Oban.Job
      |> where([job], job.worker in ^Enum.map([TurnWorker, TurnDeadlineWorker], &inspect/1))
      |> where([job], job.state in ["retryable", "cancelled", "discarded"])
      |> where(
        [job],
        fragment("?->>?", job.args, ^"tenant_id") == ^Integer.to_string(scope.tenant_id)
      )
      |> where([job], fragment("?->>?", job.args, ^"chat_turn_id") in ^turn_ids)
      |> order_by([job], asc: job.inserted_at, asc: job.id)
      |> Repo.all()
      |> Enum.map(fn job ->
        latest_error = job.errors |> List.wrap() |> List.last() |> safe_job_error()

        %{
          origin: "platform_runtime_job",
          turn_id: Map.get(turn_ids_by_internal_id, to_string(job.args["chat_turn_id"])),
          worker: job.worker,
          job_id: job.id,
          state: job.state,
          attempt: job.attempt,
          max_attempts: job.max_attempts,
          inserted_at: job.inserted_at,
          attempted_at: job.attempted_at,
          latest_error: latest_error["error"],
          error_type: nil,
          failure_category: nil,
          timeout_layer: nil,
          stage: nil
        }
      end)
    end
  end

  defp runtime_failure_summary(runtime_diagnostics) do
    runtime_diagnostics
    |> Enum.group_by(& &1.origin)
    |> Map.new(fn {origin, rows} -> {origin, length(rows)} end)
  end

  defp safe_session(%Session{} = session) do
    %{
      id: session.public_id,
      origin: session.origin,
      status: session.status,
      last_seen_at: session.last_seen_at,
      inserted_at: session.inserted_at,
      metadata: safe_audit_metadata(session.metadata)
    }
  end

  defp safe_audit_metadata(metadata) when is_map(metadata) do
    Map.take(metadata, [
      "assistant_evaluation",
      "evaluation_case_id",
      "evaluation_kind",
      "evaluation_runner",
      "daily_attempt_limit",
      "prompt_budget_mode"
    ])
  end

  defp safe_audit_metadata(_metadata), do: %{}
  defp safe_message(nil), do: nil

  defp safe_message(%Message{} = message) do
    %{
      id: message.id,
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      inserted_at: message.inserted_at,
      metadata: Map.take(message.metadata || %{}, ["provider", "model", "grounding"])
    }
  end

  defp turn_context_messages(%Scope{} = scope, %Turn{} = turn) do
    max_sequence = turn.user_message && turn.user_message.sequence

    Message
    |> where([message], message.tenant_id == ^scope.tenant_id)
    |> where([message], message.chat_session_id == ^turn.chat_session_id)
    |> then(fn query ->
      if is_integer(max_sequence) do
        where(query, [message], message.sequence <= ^max_sequence)
      else
        query
      end
    end)
    |> order_by([message], desc: message.sequence)
    |> limit(24)
    |> Repo.all()
    |> Enum.reverse()
    |> Enum.map(&safe_message/1)
  end

  defp current_session_summary(%Scope{} = scope, %Session{} = session) do
    with memory_session when not is_nil(memory_session) <-
           AgentMemory.get_session_by_chat_session(scope, session),
         [summary | _rest] <-
           AgentMemory.list_session_summaries(scope, memory_session, status: "current", limit: 1) do
      safe_summary(summary)
    else
      _other -> nil
    end
  end

  defp safe_summary(nil), do: nil

  defp safe_summary(%AgentMemorySummary{} = summary) do
    %{
      id: summary.id,
      summary_type: summary.summary_type,
      status: summary.status,
      content_redacted: summary.content_redacted,
      source_message_count: length(summary.source_message_ids || []),
      source_event_count: length(summary.source_event_ids || []),
      summary_token_estimate: summary.summary_token_estimate,
      source_start_sequence: summary.source_start_sequence,
      source_end_sequence: summary.source_end_sequence,
      source_message_ids: summary.source_message_ids || [],
      source_event_ids: summary.source_event_ids || [],
      privacy_class: summary.privacy_class,
      retention_policy: summary.retention_policy,
      metadata:
        Map.take(summary.metadata || %{}, [
          "schema_name",
          "schema_version",
          "input_token_estimate",
          "source_event_count",
          "source_observation_count",
          "source_conclusion_count",
          "source_reasoning_attempt_id"
        ]),
      inserted_at: summary.inserted_at
    }
  end

  defp summaries_for_session(%Scope{} = scope, %Session{} = session) do
    case AgentMemory.get_session_by_chat_session(scope, session) do
      nil ->
        []

      memory_session ->
        scope
        |> AgentMemory.list_session_summaries(memory_session, limit: 10)
        |> Enum.map(&safe_summary/1)
    end
  end

  defp workflow_steps_for_turn(%Scope{} = scope, %Turn{} = turn) do
    WorkflowStep
    |> join(:left, [step], attempt in Attempt,
      on: attempt.tenant_id == step.tenant_id and attempt.id == step.llm_attempt_id
    )
    |> where([step], step.tenant_id == ^scope.tenant_id)
    |> where([step], step.chat_turn_id == ^turn.id)
    |> order_by([step], asc: step.step_index, asc: step.id)
    |> select([step, attempt], %{
      turn_id: ^turn.public_id,
      step_index: step.step_index,
      stage: step.stage,
      status: step.status,
      metadata: step.metadata,
      attempt_id: attempt.id,
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      provider: attempt.provider,
      model: attempt.model,
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      estimated_cost_micros: attempt.estimated_cost_micros,
      latency_ms: attempt.latency_ms,
      inserted_at: step.inserted_at
    })
    |> Repo.all()
  end

  defp attempts_for_turn(%Scope{} = scope, %Turn{} = turn) do
    Attempt
    |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
    |> where([attempt], attempt.chat_session_id == ^turn.chat_session_id)
    |> where([attempt], attempt.user_message_id == ^turn.user_message_id)
    |> order_by([attempt], asc: attempt.attempt_number, asc: attempt.id)
    |> select([attempt], %{
      id: attempt.id,
      turn_id: ^turn.public_id,
      provider: attempt.provider,
      model: attempt.model,
      workflow_phase: fragment("?->>?", attempt.metadata, "workflow_phase"),
      workflow_contract: fragment("?->>?", attempt.metadata, "workflow_contract"),
      prompt_budget_mode:
        fragment(
          "coalesce(?->>?, ?->>?)",
          attempt.metadata,
          "prompt_budget_mode",
          attempt.metadata,
          "context_budget_mode"
        ),
      route_id: fragment("?->>?", attempt.metadata, "route_id"),
      route_candidate_id: fragment("?->>?", attempt.metadata, "route_candidate_id"),
      route_candidate_index: fragment("?->>?", attempt.metadata, "route_candidate_index"),
      route_candidate_role: fragment("?->>?", attempt.metadata, "route_candidate_role"),
      route_candidate_provider_strategy:
        fragment("?->>?", attempt.metadata, "route_candidate_provider_strategy"),
      llm_response_retry_budget: fragment("?->>?", attempt.metadata, "llm_response_retry_budget"),
      llm_response_retry_remaining:
        fragment("?->>?", attempt.metadata, "llm_response_retry_remaining"),
      response_retry_decision: fragment("?->>?", attempt.metadata, "response_retry_decision"),
      ordered_route_exhausted: fragment("?->>?", attempt.metadata, "ordered_route_exhausted"),
      ordered_route_fallback_reason:
        fragment("?->>?", attempt.metadata, "ordered_route_fallback_reason"),
      terminal_failure_reason: fragment("?->>?", attempt.metadata, "terminal_failure_reason"),
      reasoning_preserved: fragment("?->>?", attempt.metadata, "reasoning_preserved"),
      provider_correlation: fragment("?->?", attempt.metadata, "provider_correlation"),
      openrouter: fragment("?->?", attempt.metadata, "openrouter"),
      provider_pacing: fragment("?->?", attempt.metadata, "provider_pacing"),
      provider_retry: fragment("?->?", attempt.metadata, "provider_retry"),
      status: attempt.status,
      error_type: attempt.error_type,
      failure_category: fragment("?->>?", attempt.metadata, "failure_category"),
      failure_subcategory: fragment("?->>?", attempt.metadata, "failure_subcategory"),
      retry_economics: fragment("?->>?", attempt.metadata, "retry_economics"),
      same_route_retry: fragment("?->>?", attempt.metadata, "same_route_retry"),
      route_fallback: fragment("?->>?", attempt.metadata, "route_fallback"),
      capability_gap_recoverable:
        fragment("?->>?", attempt.metadata, "capability_gap_recoverable"),
      capability_gap_recovered: fragment("?->>?", attempt.metadata, "capability_gap_recovered"),
      capability_gap_category: fragment("?->>?", attempt.metadata, "capability_gap_category"),
      capability_gap_recovery_reason:
        fragment("?->>?", attempt.metadata, "capability_gap_recovery_reason"),
      contract_failure: fragment("?->>?", attempt.metadata, "contract_failure"),
      strict_schema_failure_category:
        fragment("?->>?", attempt.metadata, "strict_schema_failure_category"),
      planner_output_length: fragment("?->>?", attempt.metadata, "planner_output_length"),
      planner_output_sha256: fragment("?->>?", attempt.metadata, "planner_output_sha256"),
      planner_output_excerpt_redacted:
        fragment("?->>?", attempt.metadata, "planner_output_excerpt_redacted"),
      json_error_position: fragment("?->>?", attempt.metadata, "json_error_position"),
      json_error_token: fragment("?->>?", attempt.metadata, "json_error_token"),
      response_parse_error: fragment("?->>?", attempt.metadata, "response_parse_error"),
      finish_reason: fragment("?->>?", attempt.metadata, "finish_reason"),
      choice_count: fragment("?->>?", attempt.metadata, "choice_count"),
      message_content_type: fragment("?->>?", attempt.metadata, "message_content_type"),
      message_content_length: fragment("?->>?", attempt.metadata, "message_content_length"),
      message_reasoning_type: fragment("?->>?", attempt.metadata, "message_reasoning_type"),
      message_reasoning_length: fragment("?->>?", attempt.metadata, "message_reasoning_length"),
      message_reasoning_details_count:
        fragment("?->>?", attempt.metadata, "message_reasoning_details_count"),
      message_refusal_present: fragment("?->>?", attempt.metadata, "message_refusal_present"),
      structured_output_requested:
        fragment("?->>?", attempt.metadata, "structured_output_requested"),
      structured_output_strict: fragment("?->>?", attempt.metadata, "structured_output_strict"),
      structured_output_schema_name:
        fragment("?->>?", attempt.metadata, "structured_output_schema_name"),
      structured_output_schema_sha256:
        fragment("?->>?", attempt.metadata, "structured_output_schema_sha256"),
      structured_output_schema_bytes:
        fragment("?->>?", attempt.metadata, "structured_output_schema_bytes"),
      response_format_sent: fragment("?->>?", attempt.metadata, "response_format_sent"),
      diagnosis_group_id: attempt.user_message_id,
      tools_sent: fragment("?->>?", attempt.metadata, "tools_sent"),
      provider_require_parameters:
        fragment("?->>?", attempt.metadata, "provider_require_parameters"),
      reasoning_enabled: fragment("?->>?", attempt.metadata, "reasoning_enabled"),
      reasoning_effort: fragment("?->>?", attempt.metadata, "reasoning_effort"),
      reasoning_format: fragment("?->>?", attempt.metadata, "reasoning_format"),
      reasoning_exclude: fragment("?->>?", attempt.metadata, "reasoning_exclude"),
      reasoning_policy: fragment("?->>?", attempt.metadata, "reasoning_policy"),
      attempt_number: attempt.attempt_number,
      input_message_count: attempt.input_message_count,
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      provider_usage_total_tokens:
        fragment("?->>?", attempt.metadata, "provider_usage_total_tokens"),
      estimated_cost_micros: attempt.estimated_cost_micros,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros,
      latency_ms: attempt.latency_ms,
      inserted_at: attempt.inserted_at
    })
    |> Repo.all()
    |> attach_attempt_diagnoses()
  end

  defp attach_attempt_diagnoses(attempts) do
    Enum.map(attempts, fn attempt ->
      recovered =
        Enum.any?(attempts, fn candidate ->
          candidate.diagnosis_group_id == attempt.diagnosis_group_id and
            candidate.status == "succeeded" and later_attempt?(candidate, attempt)
        end)

      attempt
      |> Map.put(:diagnosis, FailureDiagnosis.diagnose(attempt, recovered: recovered))
      |> Map.delete(:diagnosis_group_id)
    end)
  end

  defp later_attempt?(candidate, attempt) do
    case DateTime.compare(candidate.inserted_at, attempt.inserted_at) do
      :gt -> true
      :eq -> candidate.id > attempt.id
      :lt -> false
    end
  end

  defp retrieval_traces_for_turn(%Scope{} = scope, %Turn{} = turn) do
    RetrievalTrace
    |> where([trace], trace.tenant_id == ^scope.tenant_id)
    |> where([trace], trace.user_message_id == ^turn.user_message_id)
    |> order_by([trace], asc: trace.inserted_at, asc: trace.id)
    |> select([trace], %{
      id: trace.public_id,
      query_redacted: trace.query_redacted,
      retrieval_mode: trace.retrieval_mode,
      top_k: trace.top_k,
      result_count: trace.result_count,
      live_facts_status: trace.live_facts_status,
      items: trace.items,
      inserted_at: trace.inserted_at
    })
    |> Repo.all()
  end

  defp rendered_grounding(%Message{metadata: metadata}) when is_map(metadata) do
    metadata["grounding"] || %{}
  end

  defp rendered_grounding(_message), do: %{}

  defp usage_for_turn(%Scope{} = scope, %Turn{} = turn) do
    attempts = attempts_for_turn(scope, turn)

    %{
      input_tokens: Enum.sum(Enum.map(attempts, &(&1.input_tokens || 0))),
      output_tokens: Enum.sum(Enum.map(attempts, &(&1.output_tokens || 0))),
      estimated_cost_micros: Enum.sum(Enum.map(attempts, &(&1.estimated_cost_micros || 0))),
      provider_requests: length(attempts)
    }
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

  defp worker_name(worker) when is_binary(worker) do
    worker
    |> String.split(".")
    |> List.last()
  end

  defp worker_name(_worker), do: "UnknownWorker"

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
    |> String.replace(~r/(aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+)/, "[REDACTED_TOKEN]")
    |> String.replace(~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i, "\\1[REDACTED]")
    |> String.slice(0, 500)
  end

  defp safe_error_text(error), do: error |> inspect() |> safe_error_text()
end
