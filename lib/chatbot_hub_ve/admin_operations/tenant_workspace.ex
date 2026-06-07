defmodule ChatbotHubVe.AdminOperations.TenantWorkspace do
  @moduledoc """
  Tenant-scoped summary contract for the admin operations workspace.

  The existing activity summary remains behind a temporary context delegate so
  callers can migrate to this struct without changing the current admin UI.
  """

  import Ecto.Query

  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Catalog.SyncRun
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.RAG.Chunk
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Usage.DailyRollup

  defstruct tenant_id: nil,
            tenant_public_id: nil,
            api_keys: %{},
            catalog_products: %{},
            sync_runs: %{},
            rag_chunks: %{},
            chat_activity: %{},
            usage_rollups: %{},
            connections: %{},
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
    chat_activity = AdminOperations.activity_summary(scope)
    usage_rollups = scoped_count_by(DailyRollup, scope.tenant_id, :source)

    %__MODULE__{
      tenant_id: scope.tenant_id,
      tenant_public_id: scope.tenant_public_id,
      api_keys: api_keys,
      catalog_products: catalog_products,
      sync_runs: sync_runs,
      rag_chunks: rag_chunks,
      chat_activity: chat_activity,
      usage_rollups: usage_rollups,
      connections: connections,
      data_state:
        data_state(
          [api_keys, catalog_products, sync_runs, rag_chunks, usage_rollups, connections],
          chat_activity
        )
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

  defp data_state(summary_counts, activity) do
    activity_total =
      activity
      |> Map.get(:sessions, %{})
      |> Map.values()
      |> Enum.sum()

    if activity_total > 0 or Enum.any?(summary_counts, &(map_size(&1) > 0)) do
      :ready
    else
      :empty
    end
  end
end
