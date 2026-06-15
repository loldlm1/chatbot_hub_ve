defmodule AgenticAssistantPlatformVe.Catalog do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SearchText
  alias AgenticAssistantPlatformVe.Catalog.Sync
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Error, as: EcommerceError
  alias AgenticAssistantPlatformVe.Ecommerce.PriceReference
  alias AgenticAssistantPlatformVe.Ecommerce.Product
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def list_products(%Scope{} = scope, opts \\ []) do
    ProductDocument
    |> where([product], product.tenant_id == ^scope.tenant_id)
    |> filter_products(opts)
    |> order_by([product], asc: product.name, asc: product.id)
    |> Repo.all()
  end

  def get_product(%Scope{} = scope, id) do
    Repo.get_by(ProductDocument, id: id, tenant_id: scope.tenant_id)
  end

  def get_product_by_external_id(
        %Scope{} = scope,
        %ConnectionSetting{} = setting,
        external_id
      )
      when is_binary(external_id) do
    with :ok <- ensure_connection_tenant(scope, setting) do
      Repo.get_by(ProductDocument,
        tenant_id: scope.tenant_id,
        ecommerce_connection_setting_id: setting.id,
        external_id: external_id
      )
    end
  end

  def upsert_product(
        %Scope{} = scope,
        %ConnectionSetting{} = setting,
        %Product{} = product,
        opts \\ []
      ) do
    with :ok <- ensure_connection_tenant(scope, setting) do
      do_upsert_product(scope, setting, product, opts)
    end
  end

  def soft_delete_missing_products(
        %Scope{} = scope,
        %ConnectionSetting{} = setting,
        seen_external_ids,
        opts \\ []
      ) do
    with :ok <- ensure_connection_tenant(scope, setting) do
      now = Keyword.get(opts, :synced_at, utc_now())
      seen_external_ids = Enum.uniq(seen_external_ids)

      query =
        ProductDocument
        |> where([product], product.tenant_id == ^scope.tenant_id)
        |> where([product], product.ecommerce_connection_setting_id == ^setting.id)
        |> where([product], product.catalog_status != "deleted")
        |> exclude_seen_external_ids(seen_external_ids)

      product_ids = Repo.all(select(query, [product], product.id))

      {count, _result} =
        Repo.update_all(query,
          set: [
            catalog_status: "deleted",
            source_status: "missing",
            synced_at: now,
            updated_at: now
          ]
        )

      mark_chunks_deleted(scope, product_ids, now)

      {:ok, count}
    end
  end

  def sync_products(%Scope{} = scope, %ConnectionSetting{} = setting, token, opts \\ []) do
    Sync.sync_products(scope, setting, token, opts)
  end

  def sync_product(
        %Scope{} = scope,
        %ConnectionSetting{} = setting,
        token,
        external_id,
        opts \\ []
      )
      when is_binary(external_id) do
    with :ok <- ensure_connection_tenant(scope, setting),
         {:ok, connection} <- Ecommerce.build_connection(scope, setting, token, opts),
         {:ok, %Product{} = product} <- Ecommerce.get_product(connection, external_id, opts) do
      upsert_product(scope, setting, product, opts)
    end
  end

  def soft_delete_product(
        %Scope{} = scope,
        %ConnectionSetting{} = setting,
        external_id,
        opts \\ []
      )
      when is_binary(external_id) do
    with :ok <- ensure_connection_tenant(scope, setting) do
      case get_product_by_external_id(scope, setting, external_id) do
        %ProductDocument{} = product ->
          now = Keyword.get(opts, :synced_at, utc_now())

          product
          |> ProductDocument.tracking_changeset(%{
            last_seen_at: now,
            synced_at: now,
            catalog_status: "deleted",
            source_status: Keyword.get(opts, :source_status, "deleted")
          })
          |> Repo.update()
          |> case do
            {:ok, product} ->
              mark_chunks_deleted(scope, [product.id], now)
              {:ok, {:deleted, product}}

            {:error, changeset} ->
              {:error, changeset}
          end

        nil ->
          {:ok, :not_found}
      end
    end
  end

  def source_not_found?(%EcommerceError{type: :not_found}), do: true
  def source_not_found?(_error), do: false

  defp do_upsert_product(
         %Scope{} = scope,
         %ConnectionSetting{} = setting,
         %Product{} = product,
         opts
       ) do
    now = Keyword.get(opts, :synced_at, utc_now())
    attrs = product_attrs(scope, setting, product, now)

    case get_product_by_external_id(scope, setting, product.external_id) do
      nil ->
        %ProductDocument{}
        |> ProductDocument.changeset(attrs)
        |> Repo.insert()
        |> case do
          {:ok, document} -> after_product_write(scope, :inserted, document, opts)
          {:error, changeset} -> {:error, changeset}
        end

      %ProductDocument{} = existing ->
        if content_changed?(existing, attrs) do
          existing
          |> ProductDocument.changeset(attrs)
          |> Repo.update()
          |> case do
            {:ok, document} -> after_product_write(scope, :updated, document, opts)
            {:error, changeset} -> {:error, changeset}
          end
        else
          existing
          |> ProductDocument.tracking_changeset(%{
            last_seen_at: now,
            synced_at: now,
            catalog_status: active_catalog_status(product),
            source_status: product.status
          })
          |> Repo.update()
          |> case do
            {:ok, document} -> {:ok, {:unchanged, document}}
            {:error, changeset} -> {:error, changeset}
          end
        end
    end
  end

  defp product_attrs(%Scope{} = scope, %ConnectionSetting{} = setting, %Product{} = product, now) do
    %{
      tenant_id: scope.tenant_id,
      ecommerce_connection_setting_id: setting.id,
      contract_version: product.contract_version,
      external_id: product.external_id,
      sku: product.sku,
      variant_ids: product.variant_ids,
      locale: product.locale,
      slug: product.slug,
      name: product.name,
      description: product.description,
      categories: product.categories,
      tags: product.tags,
      options: %{"items" => product.options},
      source_status: product.status,
      catalog_status: active_catalog_status(product),
      purchasable: product.purchasable,
      in_stock: product.in_stock,
      currency: product.currency,
      price_min: product.price_min,
      price_max: product.price_max,
      popularity_score: product.popularity_score,
      url: product.url,
      provider_updated_at: product.updated_at,
      source_checksum: product.checksum,
      searchable_text: SearchText.build(product),
      image_urls: product.image_urls,
      metadata: PriceReference.merge_product_metadata(product.metadata, product),
      last_seen_at: now,
      synced_at: now,
      embedding_status: "deferred"
    }
  end

  def store_product_embedding(%Scope{} = scope, %ProductDocument{} = product_document, attrs) do
    with :ok <- ensure_product_tenant(scope, product_document) do
      product_document
      |> ProductDocument.embedding_changeset(attrs)
      |> Repo.update()
    end
  end

  def store_product_embedding(%Scope{} = scope, id, attrs) when is_integer(id) do
    case get_product(scope, id) do
      %ProductDocument{} = product_document ->
        store_product_embedding(scope, product_document, attrs)

      nil ->
        {:error, :not_found}
    end
  end

  defp active_catalog_status(%Product{status: "active"}), do: "active"

  defp active_catalog_status(%Product{status: status}) when status in ["deleted", "archived"],
    do: "deleted"

  defp active_catalog_status(%Product{}), do: "unavailable"

  defp after_product_write(%Scope{} = scope, action, %ProductDocument{} = document, opts) do
    maybe_enqueue_chunk_index(scope, document, opts)
    {:ok, {action, document}}
  end

  defp maybe_enqueue_chunk_index(%Scope{} = scope, %ProductDocument{} = document, opts) do
    if Keyword.get(opts, :enqueue_chunk_index?, true) do
      case ProductChunkIndexWorker.enqueue(scope.tenant_id, document.id) do
        {:ok, _job} -> :ok
        {:error, _reason} -> :ok
      end
    else
      :ok
    end
  end

  defp mark_chunks_deleted(_scope, [], _now), do: :ok

  defp mark_chunks_deleted(%Scope{} = scope, product_ids, now) do
    Chunk
    |> where([chunk], chunk.tenant_id == ^scope.tenant_id)
    |> where([chunk], chunk.catalog_product_id in ^product_ids)
    |> where([chunk], chunk.chunk_status != "deleted")
    |> Repo.update_all(
      set: [
        chunk_status: "deleted",
        embedding_status: "skipped",
        updated_at: now
      ]
    )

    :ok
  end

  defp content_changed?(%ProductDocument{} = existing, attrs) do
    existing.source_checksum != attrs.source_checksum or
      existing.catalog_status != attrs.catalog_status or
      existing.name != attrs.name
  end

  defp filter_products(query, opts) do
    Enum.reduce(opts, query, fn
      {:catalog_status, status}, query ->
        where(query, [product], product.catalog_status == ^status)

      {:ecommerce_connection_setting_id, connection_setting_id}, query ->
        where(query, [product], product.ecommerce_connection_setting_id == ^connection_setting_id)

      {:search, search}, query when is_binary(search) and search != "" ->
        pattern = "%" <> search <> "%"
        where(query, [product], ilike(product.searchable_text, ^pattern))

      {_key, _value}, query ->
        query
    end)
  end

  defp exclude_seen_external_ids(query, []), do: query

  defp exclude_seen_external_ids(query, seen_external_ids) do
    where(query, [product], product.external_id not in ^seen_external_ids)
  end

  defp ensure_connection_tenant(%Scope{} = scope, %ConnectionSetting{} = setting) do
    if setting.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_product_tenant(%Scope{} = scope, %ProductDocument{} = product_document) do
    if product_document.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
