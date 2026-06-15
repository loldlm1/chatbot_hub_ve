defmodule AgenticAssistantPlatformVe.Catalog.Sync do
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Error, as: EcommerceError
  alias AgenticAssistantPlatformVe.Ecommerce.ProductPage
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @default_max_pages 100

  def sync_products(%Scope{} = scope, %ConnectionSetting{} = setting, token, opts \\ []) do
    with {:ok, connection} <- Ecommerce.build_connection(scope, setting, token, opts),
         {:ok, sync_run} <- start_sync_run(scope, setting, opts) do
      case fetch_and_upsert_pages(scope, setting, connection, opts) do
        {:ok, result} ->
          finish_success(sync_run, scope, setting, result)

        {:error, error, result} ->
          finish_failure(sync_run, error, result)
      end
    end
  end

  defp start_sync_run(%Scope{} = scope, %ConnectionSetting{} = setting, opts) do
    %SyncRun{}
    |> SyncRun.start_changeset(%{
      tenant_id: scope.tenant_id,
      ecommerce_connection_setting_id: setting.id,
      status: "running",
      sync_mode: Keyword.get(opts, :sync_mode, "full"),
      started_at: utc_now(),
      metadata: %{}
    })
    |> Repo.insert()
  end

  defp fetch_and_upsert_pages(%Scope{} = scope, %ConnectionSetting{} = setting, connection, opts) do
    state = %{
      seen_external_ids: [],
      requested_cursors: MapSet.new(),
      last_cursor: nil,
      products_seen: 0,
      products_inserted: 0,
      products_updated: 0,
      pages_fetched: 0,
      max_pages: Keyword.get(opts, :max_pages, @default_max_pages),
      synced_at: utc_now()
    }

    fetch_page(scope, setting, connection, nil, state)
  end

  defp fetch_page(
         _scope,
         _setting,
         _connection,
         _cursor,
         %{pages_fetched: pages, max_pages: max_pages} = state
       )
       when pages >= max_pages do
    {:error, {:bad_pagination, "maximum page count exceeded"}, state}
  end

  defp fetch_page(scope, setting, connection, cursor, state) do
    opts = if cursor, do: [cursor: cursor], else: []

    case Ecommerce.list_products(connection, opts) do
      {:ok, %ProductPage{} = page} ->
        case upsert_page_products(scope, setting, page.products, state) do
          {:ok, state} ->
            continue_or_finish(scope, setting, connection, page, cursor, state)

          {:error, error} ->
            {:error, error, state}
        end

      {:error, error} ->
        {:error, error, state}
    end
  end

  defp upsert_page_products(scope, setting, products, state) do
    Enum.reduce_while(products, {:ok, state}, fn product, {:ok, state} ->
      case Catalog.upsert_product(scope, setting, product, synced_at: state.synced_at) do
        {:ok, {action, _document}} ->
          {:cont, {:ok, update_counts(state, action, product.external_id)}}

        {:error, error} ->
          {:halt, {:error, error}}
      end
    end)
  end

  defp continue_or_finish(scope, setting, connection, page, cursor, state) do
    state =
      state
      |> Map.update!(:pages_fetched, &(&1 + 1))
      |> Map.put(:last_cursor, cursor)
      |> Map.update!(:requested_cursors, &MapSet.put(&1, cursor_key(cursor)))

    if page.has_more do
      next_cursor = page.next_cursor

      cond do
        is_nil(next_cursor) or next_cursor == "" ->
          {:error, {:bad_pagination, "provider reported more pages without a next cursor"}, state}

        MapSet.member?(state.requested_cursors, cursor_key(next_cursor)) ->
          {:error, {:bad_pagination, "provider repeated a pagination cursor"}, state}

        true ->
          fetch_page(scope, setting, connection, next_cursor, state)
      end
    else
      {:ok, state}
    end
  end

  defp finish_success(
         %SyncRun{} = sync_run,
         %Scope{} = scope,
         %ConnectionSetting{} = setting,
         result
       ) do
    with {:ok, soft_deleted} <-
           Catalog.soft_delete_missing_products(scope, setting, result.seen_external_ids,
             synced_at: result.synced_at
           ),
         {:ok, sync_run} <-
           sync_run
           |> SyncRun.complete_changeset(%{
             status: "succeeded",
             finished_at: utc_now(),
             last_cursor: result.last_cursor,
             products_seen: result.products_seen,
             products_inserted: result.products_inserted,
             products_updated: result.products_updated,
             products_soft_deleted: soft_deleted,
             metadata: %{pages_fetched: result.pages_fetched}
           })
           |> Repo.update() do
      {:ok, %{sync_run: sync_run}}
    end
  end

  defp finish_failure(%SyncRun{} = sync_run, error, result) do
    error_info = safe_error(error)

    sync_run
    |> SyncRun.fail_changeset(%{
      status: "failed",
      finished_at: utc_now(),
      last_cursor: result.last_cursor,
      error_type: error_info.type,
      error_message: error_info.message,
      metadata: %{pages_fetched: result.pages_fetched}
    })
    |> Repo.update()
    |> case do
      {:ok, sync_run} -> {:error, %{sync_run: sync_run, reason: error}}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp update_counts(state, action, external_id) do
    state
    |> Map.update!(:seen_external_ids, &[external_id | &1])
    |> Map.update!(:products_seen, &(&1 + 1))
    |> update_action_count(action)
  end

  defp update_action_count(state, :inserted),
    do: Map.update!(state, :products_inserted, &(&1 + 1))

  defp update_action_count(state, :updated), do: Map.update!(state, :products_updated, &(&1 + 1))
  defp update_action_count(state, :unchanged), do: state

  defp cursor_key(nil), do: "__first__"
  defp cursor_key(cursor), do: cursor

  defp safe_error(%EcommerceError{} = error) do
    %{type: Atom.to_string(error.type), message: error.message}
  end

  defp safe_error({type, message}) when is_atom(type) and is_binary(message) do
    %{type: Atom.to_string(type), message: message}
  end

  defp safe_error(%Ecto.Changeset{}) do
    %{type: "invalid_catalog_product", message: "catalog product could not be persisted"}
  end

  defp safe_error(error) when is_atom(error),
    do: %{type: Atom.to_string(error), message: Atom.to_string(error)}

  defp safe_error(_error), do: %{type: "sync_failed", message: "catalog sync failed"}

  defp utc_now, do: DateTime.utc_now(:second)
end
