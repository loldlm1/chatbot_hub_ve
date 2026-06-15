defmodule AgenticAssistantPlatformVe.Catalog.ProductDocument do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @catalog_statuses ~w(active unavailable deleted)
  @embedding_statuses ~w(deferred pending ready failed)

  schema "catalog_products" do
    field :contract_version, :string
    field :external_id, :string
    field :sku, :string
    field :variant_ids, {:array, :string}, default: []
    field :locale, :string
    field :slug, :string
    field :name, :string
    field :description, :string
    field :categories, {:array, :string}, default: []
    field :tags, {:array, :string}, default: []
    field :options, :map, default: %{}
    field :source_status, :string
    field :catalog_status, :string, default: "active"
    field :purchasable, :boolean
    field :in_stock, :boolean
    field :currency, :string
    field :price_min, :decimal
    field :price_max, :decimal
    field :popularity_score, :decimal
    field :url, :string
    field :provider_updated_at, :utc_datetime
    field :source_checksum, :string
    field :searchable_text, :string
    field :image_urls, {:array, :string}, default: []
    field :metadata, :map, default: %{}
    field :last_seen_at, :utc_datetime
    field :synced_at, :utc_datetime
    field :embedding, Pgvector.Ecto.Vector
    field :embedding_status, :string, default: "deferred"
    field :embedding_model, :string
    field :embedding_dimensions, :integer
    field :embedding_text_hash, :binary
    field :embedded_at, :utc_datetime
    field :embedding_error, :string

    belongs_to :tenant, Tenant
    belongs_to :ecommerce_connection_setting, ConnectionSetting

    timestamps(type: :utc_datetime)
  end

  def catalog_statuses, do: @catalog_statuses
  def embedding_statuses, do: @embedding_statuses

  def description_excerpt(value, max_length \\ 220)

  def description_excerpt(%__MODULE__{description: description}, max_length),
    do: description_excerpt(description, max_length)

  def description_excerpt(description, max_length) when is_binary(description) do
    description
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.slice(0, max_length)
  end

  def description_excerpt(_description, _max_length), do: nil

  def changeset(product_document, attrs) do
    product_document
    |> cast(attrs, [
      :tenant_id,
      :ecommerce_connection_setting_id,
      :contract_version,
      :external_id,
      :sku,
      :variant_ids,
      :locale,
      :slug,
      :name,
      :description,
      :categories,
      :tags,
      :options,
      :source_status,
      :catalog_status,
      :purchasable,
      :in_stock,
      :currency,
      :price_min,
      :price_max,
      :popularity_score,
      :url,
      :provider_updated_at,
      :source_checksum,
      :searchable_text,
      :image_urls,
      :metadata,
      :last_seen_at,
      :synced_at,
      :embedding,
      :embedding_status,
      :embedding_model,
      :embedding_dimensions,
      :embedding_text_hash,
      :embedded_at,
      :embedding_error
    ])
    |> validate_required([
      :tenant_id,
      :ecommerce_connection_setting_id,
      :contract_version,
      :external_id,
      :name,
      :source_status,
      :catalog_status,
      :provider_updated_at,
      :source_checksum,
      :searchable_text,
      :last_seen_at,
      :synced_at,
      :embedding_status
    ])
    |> validate_length(:external_id, min: 1, max: 255)
    |> validate_length(:sku, max: 255)
    |> validate_length(:name, min: 1, max: 255)
    |> validate_length(:url, max: 2_048)
    |> validate_length(:source_checksum, min: 1, max: 255)
    |> validate_length(:embedding_model, max: 160)
    |> validate_length(:embedding_error, max: 500)
    |> validate_inclusion(:catalog_status, @catalog_statuses)
    |> validate_inclusion(:embedding_status, @embedding_statuses)
    |> validate_number(:embedding_dimensions, greater_than: 0)
    |> validate_string_list(:variant_ids)
    |> validate_string_list(:categories)
    |> validate_string_list(:tags)
    |> validate_string_list(:image_urls)
    |> validate_map(:options)
    |> validate_map(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:ecommerce_connection_setting_id)
    |> unique_constraint(
      [:tenant_id, :ecommerce_connection_setting_id, :external_id],
      name: :catalog_products_tenant_connection_external_id_index
    )
    |> check_constraint(:catalog_status, name: :catalog_products_catalog_status_check)
    |> check_constraint(:embedding_status, name: :catalog_products_embedding_status_check)
    |> check_constraint(:embedding_dimensions,
      name: :catalog_products_embedding_dimensions_positive_check
    )
  end

  def tracking_changeset(product_document, attrs) do
    product_document
    |> cast(attrs, [:last_seen_at, :synced_at, :catalog_status, :source_status])
    |> validate_required([:last_seen_at, :synced_at, :catalog_status])
    |> validate_inclusion(:catalog_status, @catalog_statuses)
    |> check_constraint(:catalog_status, name: :catalog_products_catalog_status_check)
  end

  def embedding_changeset(product_document, attrs) do
    product_document
    |> cast(attrs, [
      :embedding,
      :embedding_status,
      :embedding_model,
      :embedding_dimensions,
      :embedding_text_hash,
      :embedded_at,
      :embedding_error
    ])
    |> validate_required([:embedding_status])
    |> validate_inclusion(:embedding_status, @embedding_statuses)
    |> validate_length(:embedding_model, max: 160)
    |> validate_length(:embedding_error, max: 500)
    |> validate_number(:embedding_dimensions, greater_than: 0)
    |> check_constraint(:embedding_status, name: :catalog_products_embedding_status_check)
    |> check_constraint(:embedding_dimensions,
      name: :catalog_products_embedding_dimensions_positive_check
    )
  end

  defp validate_string_list(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_list(value) and Enum.all?(value, &is_binary/1) do
        []
      else
        [{field, "must be a list of strings"}]
      end
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
