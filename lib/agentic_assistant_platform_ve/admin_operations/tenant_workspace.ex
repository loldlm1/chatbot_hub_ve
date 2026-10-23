defmodule AgenticAssistantPlatformVe.AdminOperations.TenantWorkspace do
  @moduledoc """
  Tenant-scoped summary contract for the admin operations workspace.

  The overview exposes bounded health and navigation data only. Raw messages,
  provider payloads, credentials, and unfiltered metadata are excluded.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatches
  alias AgenticAssistantPlatformVe.Chat.Turn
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
            dispatch_outcomes: %{},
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
    dispatch_outcomes = native_outcomes(scope.tenant_id)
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
        dispatch_outcomes: dispatch_outcomes,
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
      dispatch_outcomes: dispatch_outcomes,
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

  defp native_outcomes(id) do
    from(d in subquery(Dispatches.owned_query({:tenant, id})),
      group_by: d.outcome,
      select: {d.outcome, count(d.id)}
    )
    |> Repo.all(log: false)
    |> Map.new(fn {key, value} -> {key || "pending", value} end)
  end

  defp widget_summary(id) do
    case Repo.get_by(Settings, tenant_id: id) do
      %Settings{enabled: enabled} -> %{configured: true, enabled: enabled}
      nil -> %{configured: false, enabled: false}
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
          "#{total(data.dispatch_outcomes)} sends · #{Enum.reduce(data.dispatch_outcomes, 0, fn {outcome, count}, total -> if outcome not in [nil, "completed"], do: total + count, else: total end)} failed",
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
      total(data.dispatch_outcomes) == 0 ->
        :unknown

      Enum.any?(data.dispatch_outcomes, fn {outcome, count} ->
        count > 0 and outcome != "completed"
      end) ->
        :attention

      true ->
        :healthy
    end
  end

  defp usage_health(data) do
    if total(data.usage_rollups) > 0 or total(data.chat_sessions) > 0,
      do: :healthy,
      else: :unknown
  end

  defp issue_health(%{recent_issues: [_ | _]}), do: :attention

  defp issue_health(data) do
    if total(data.dispatch_outcomes) > 0 or total(data.sync_runs) > 0 or
         total(data.connections) > 0,
       do: :healthy,
       else: :unknown
  end

  defp recent_issues(tenant_id) do
    failed_attempts =
      from(d in subquery(Dispatches.owned_query({:tenant, tenant_id})),
        left_join: t in Turn,
        on: t.id == d.chat_turn_id and t.tenant_id == ^tenant_id,
        where: not is_nil(d.outcome) and d.outcome != "completed",
        order_by: [desc: d.sent_at, desc: d.id],
        limit: 5,
        select: %{
          type: :native_dispatch,
          id: d.id,
          turn_public_id: t.public_id,
          title: "Provider send failed",
          detail: d.outcome,
          occurred_at: d.sent_at,
          status: :attention
        }
      )
      |> Repo.all(log: false)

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
