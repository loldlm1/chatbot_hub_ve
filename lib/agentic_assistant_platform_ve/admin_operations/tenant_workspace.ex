defmodule AgenticAssistantPlatformVe.AdminOperations.TenantWorkspace do
  @moduledoc """
  Tenant-scoped summary contract for the admin operations workspace.

  The overview exposes bounded health and navigation data only. Raw messages,
  provider payloads, credentials, and unfiltered metadata are excluded.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Usage.DailyRollup
  alias AgenticAssistantPlatformVe.Widget.Settings

  defstruct tenant_id: nil,
            tenant_public_id: nil,
            tenant_status: nil,
            tenant_tier: nil,
            api_keys: %{},
            widget_keys: %{},
            origins: %{},
            catalog_products: %{},
            sync_runs: %{},
            rag_chunks: %{},
            chat_activity: %{},
            chat_sessions: %{},
            llm_attempts: %{},
            usage_rollups: %{},
            connections: %{},
            widget: %{},
            overall_health: :unknown,
            areas: [],
            recent_issues: [],
            data_state: :empty,
            missing: [],
            coverage: %{scope: :tenant, raw_content: :excluded}

  @type t :: %__MODULE__{}

  @spec load(Scope.t()) :: t()
  def load(%Scope{} = scope) do
    api_keys = scoped_count_by(ApiKey, scope.tenant_id, :status)
    catalog_products = scoped_count_by(ProductDocument, scope.tenant_id, :catalog_status)
    sync_runs = scoped_count_by(SyncRun, scope.tenant_id, :status)
    rag_chunks = scoped_count_by(Chunk, scope.tenant_id, :embedding_status)
    connections = scoped_count_by(ConnectionSetting, scope.tenant_id, :status)
    origins = scoped_count_by(TenantOrigin, scope.tenant_id, :status)
    widget_keys = scoped_widget_key_counts(scope.tenant_id)
    chat_sessions = scoped_count_by(Session, scope.tenant_id, :status)
    llm_attempts = scoped_count_by(Attempt, scope.tenant_id, :status)
    chat_activity = AdminOperations.activity_summary(scope)
    usage_rollups = scoped_count_by(DailyRollup, scope.tenant_id, :source)
    widget = widget_summary(scope.tenant_id)
    recent_issues = recent_issues(scope.tenant_id)

    areas =
      areas(scope, %{
        api_keys: api_keys,
        widget_keys: widget_keys,
        origins: origins,
        catalog_products: catalog_products,
        sync_runs: sync_runs,
        rag_chunks: rag_chunks,
        chat_sessions: chat_sessions,
        llm_attempts: llm_attempts,
        usage_rollups: usage_rollups,
        connections: connections,
        widget: widget,
        recent_issues: recent_issues
      })

    overall_health = overall_health(areas)

    %__MODULE__{
      tenant_id: scope.tenant_id,
      tenant_public_id: scope.tenant_public_id,
      tenant_status: scope.status,
      tenant_tier: scope.tier,
      api_keys: api_keys,
      widget_keys: widget_keys,
      origins: origins,
      catalog_products: catalog_products,
      sync_runs: sync_runs,
      rag_chunks: rag_chunks,
      chat_activity: chat_activity,
      chat_sessions: chat_sessions,
      llm_attempts: llm_attempts,
      usage_rollups: usage_rollups,
      connections: connections,
      widget: widget,
      overall_health: overall_health,
      areas: areas,
      recent_issues: recent_issues,
      data_state: data_state(areas),
      missing: for(area <- areas, area.state == :unknown, do: area.key)
    }
  end

  defp scoped_count_by(schema, tenant_id, field) do
    schema
    |> where([record], record.tenant_id == ^tenant_id)
    |> group_by([record], field(record, ^field))
    |> select([record], {field(record, ^field), count(record.id)})
    |> Repo.all()
    |> Map.new(fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp scoped_widget_key_counts(tenant_id) do
    ApiKey
    |> where([key], key.tenant_id == ^tenant_id and key.token_type == "widget")
    |> group_by([key], key.status)
    |> select([key], {key.status, count(key.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp widget_summary(tenant_id) do
    case Repo.get_by(Settings, tenant_id: tenant_id) do
      %Settings{} = settings ->
        %{
          configured: true,
          enabled: settings.enabled,
          llm_mode: settings.llm_mode,
          workflow_contract: settings.workflow_contract,
          route_count: length(settings.live_llm_routes || [])
        }

      nil ->
        %{
          configured: false,
          enabled: false,
          llm_mode: nil,
          workflow_contract: nil,
          route_count: 0
        }
    end
  end

  defp areas(scope, data) do
    [
      %{
        key: :configuration,
        label: "Configuration",
        state: configuration_health(scope, data),
        summary:
          "#{count(data.origins, "active")} active origins · #{count(data.api_keys, "active")} active API keys",
        section: :settings
      },
      %{
        key: :knowledge,
        label: "Knowledge",
        state: knowledge_health(data),
        summary:
          "#{count(data.catalog_products, "active")} active products · #{count(data.rag_chunks, "ready")} ready chunks",
        section: :knowledge
      },
      %{
        key: :integrations,
        label: "Integrations",
        state: integration_health(data),
        summary:
          "#{count(data.connections, "active")} active connections · #{count(data.sync_runs, "succeeded")} successful syncs",
        section: :integrations
      },
      %{
        key: :widget,
        label: "Widget",
        state: widget_health(data),
        summary:
          "#{count(data.widget_keys, "active")} active widget keys · #{count(data.origins, "active")} allowed origins",
        section: :settings
      },
      %{
        key: :llm,
        label: "LLM operations",
        state: llm_health(data),
        summary:
          "#{total(data.llm_attempts)} attempts · #{count(data.llm_attempts, "failed")} failed",
        section: :llm_operations
      },
      %{
        key: :usage,
        label: "Usage",
        state: usage_health(data),
        summary:
          "#{total(data.usage_rollups)} daily rollups · #{total(data.chat_sessions)} conversations",
        section: :conversations
      },
      %{
        key: :recent_issues,
        label: "Recent issues",
        state: issue_health(data),
        summary: "#{length(data.recent_issues)} bounded issues require review",
        section: :conversations
      }
    ]
  end

  defp configuration_health(%Scope{status: status}, _data) when status != "active", do: :critical

  defp configuration_health(_scope, data) do
    if count(data.origins, "active") > 0, do: :healthy, else: :unknown
  end

  defp knowledge_health(data) do
    cond do
      total(data.catalog_products) == 0 -> :unknown
      count(data.rag_chunks, "failed") > 0 -> :attention
      count(data.rag_chunks, "pending") > 0 -> :attention
      count(data.rag_chunks, "ready") > 0 -> :healthy
      true -> :unknown
    end
  end

  defp integration_health(data) do
    cond do
      total(data.connections) == 0 -> :unknown
      count(data.connections, "error") > 0 -> :attention
      count(data.sync_runs, "failed") > 0 -> :attention
      count(data.sync_runs, "running") > 0 -> :attention
      count(data.sync_runs, "succeeded") > 0 -> :healthy
      true -> :unknown
    end
  end

  defp widget_health(data) do
    cond do
      not data.widget.configured -> :unknown
      not data.widget.enabled -> :attention
      count(data.widget_keys, "active") == 0 -> :attention
      count(data.origins, "active") == 0 -> :attention
      true -> :healthy
    end
  end

  defp llm_health(data) do
    cond do
      total(data.llm_attempts) == 0 -> :unknown
      count(data.llm_attempts, "failed") > 0 -> :attention
      count(data.llm_attempts, "retrying") > 0 -> :attention
      count(data.llm_attempts, "started") > 0 -> :attention
      count(data.llm_attempts, "succeeded") > 0 -> :healthy
      true -> :unknown
    end
  end

  defp usage_health(data) do
    if total(data.usage_rollups) > 0 or total(data.chat_sessions) > 0,
      do: :healthy,
      else: :unknown
  end

  defp issue_health(%{recent_issues: [_ | _]}), do: :attention

  defp issue_health(data) do
    if total(data.llm_attempts) > 0 or total(data.sync_runs) > 0 or total(data.connections) > 0,
      do: :healthy,
      else: :unknown
  end

  defp recent_issues(tenant_id) do
    failed_attempts =
      Attempt
      |> where([attempt], attempt.tenant_id == ^tenant_id and attempt.status == "failed")
      |> join(:inner, [attempt], session in Session,
        on:
          session.tenant_id == attempt.tenant_id and
            session.id == attempt.chat_session_id
      )
      |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
      |> limit(5)
      |> select([attempt, session], %{
        type: :llm_attempt,
        id: attempt.id,
        attempt_id: attempt.id,
        chat_session_id: attempt.chat_session_id,
        user_message_id: attempt.user_message_id,
        session_public_id: session.public_id,
        title: "Failed LLM attempt",
        detail: attempt.error_type,
        status_value: attempt.status,
        error_type: attempt.error_type,
        failure_category: fragment("?->>'failure_category'", attempt.metadata),
        contract_failure: fragment("?->>'contract_failure'", attempt.metadata),
        strict_schema_failure_category:
          fragment("?->>'strict_schema_failure_category'", attempt.metadata),
        workflow_phase: fragment("?->>'workflow_phase'", attempt.metadata),
        response_retry_decision: fragment("?->>'response_retry_decision'", attempt.metadata),
        ordered_route_exhausted: fragment("?->>'ordered_route_exhausted'", attempt.metadata),
        terminal_failure_reason: fragment("?->>'terminal_failure_reason'", attempt.metadata),
        provider_correlation: fragment("?->'provider_correlation'", attempt.metadata),
        occurred_at: attempt.inserted_at,
        status: :attention
      })
      |> Repo.all()
      |> attach_issue_diagnoses(tenant_id)

    failed_syncs =
      SyncRun
      |> where([run], run.tenant_id == ^tenant_id and run.status == "failed")
      |> order_by([run], desc: run.inserted_at, desc: run.id)
      |> limit(3)
      |> select([run], %{
        type: :sync_run,
        id: run.id,
        session_public_id: nil,
        title: "Catalog sync failed",
        detail: run.error_type,
        occurred_at: run.inserted_at,
        status: :attention
      })
      |> Repo.all()

    (failed_attempts ++ failed_syncs)
    |> Enum.sort_by(& &1.occurred_at, {:desc, DateTime})
    |> Enum.take(5)
  end

  defp attach_issue_diagnoses([], _tenant_id), do: []

  defp attach_issue_diagnoses(issues, tenant_id) do
    session_ids = Enum.map(issues, & &1.chat_session_id)

    recovery_attempts =
      Attempt
      |> where(
        [attempt],
        attempt.tenant_id == ^tenant_id and attempt.status == "succeeded" and
          attempt.chat_session_id in ^session_ids
      )
      |> select([attempt], %{
        attempt_id: attempt.id,
        chat_session_id: attempt.chat_session_id,
        user_message_id: attempt.user_message_id,
        inserted_at: attempt.inserted_at
      })
      |> Repo.all()

    Enum.map(issues, fn issue ->
      recovered =
        Enum.any?(recovery_attempts, fn recovery ->
          recovery.chat_session_id == issue.chat_session_id and
            recovery.user_message_id == issue.user_message_id and
            later_attempt?(recovery, issue)
        end)

      diagnosis_evidence = %{
        status: issue.status_value,
        error_type: issue.error_type,
        failure_category: issue.failure_category,
        contract_failure: issue.contract_failure,
        strict_schema_failure_category: issue.strict_schema_failure_category,
        workflow_phase: issue.workflow_phase,
        response_retry_decision: issue.response_retry_decision,
        ordered_route_exhausted: issue.ordered_route_exhausted,
        terminal_failure_reason: issue.terminal_failure_reason,
        provider_correlation: issue.provider_correlation
      }

      issue
      |> Map.put(:recovered, recovered)
      |> Map.put(:diagnosis, FailureDiagnosis.diagnose(diagnosis_evidence, recovered: recovered))
      |> Map.drop([
        :attempt_id,
        :chat_session_id,
        :user_message_id,
        :status_value,
        :error_type,
        :failure_category,
        :contract_failure,
        :strict_schema_failure_category,
        :workflow_phase,
        :response_retry_decision,
        :ordered_route_exhausted,
        :terminal_failure_reason,
        :provider_correlation
      ])
    end)
  end

  defp later_attempt?(candidate, issue) do
    case DateTime.compare(candidate.inserted_at, issue.occurred_at) do
      :gt -> true
      :eq -> candidate.attempt_id > issue.attempt_id
      :lt -> false
    end
  end

  defp overall_health(areas) do
    states = Enum.map(areas, & &1.state)

    cond do
      :critical in states -> :critical
      :attention in states -> :attention
      Enum.all?(states, &(&1 == :unknown)) -> :unknown
      :unknown in states -> :unknown
      true -> :healthy
    end
  end

  defp data_state(areas) do
    case overall_health(areas) do
      :critical -> :degraded
      :attention -> :degraded
      :unknown -> :partial
      :healthy -> :ready
    end
  end

  defp count(counts, key), do: Map.get(counts, key, 0)
  defp total(counts), do: counts |> Map.values() |> Enum.sum()
end
