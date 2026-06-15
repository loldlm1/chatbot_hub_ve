defmodule AgenticAssistantPlatformVe.Integrations.Event do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @event_types ~w(catalog.sync_request catalog.product_updated catalog.product_deleted)
  @statuses ~w(accepted duplicate processing processed failed ignored)
  @public_id_prefix "int_evt_"
  @public_id_bytes 12
  @metadata_max_bytes 4_096

  schema "integration_events" do
    field :public_id, :string
    field :event_type, :string
    field :idempotency_key, :string
    field :source, :string
    field :source_store_id, :string
    field :external_id, :string
    field :sku, :string
    field :status, :string, default: "accepted"
    field :occurred_at, :utc_datetime
    field :received_at, :utc_datetime
    field :processed_at, :utc_datetime
    field :error_code, :string
    field :error_message, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :api_key, ApiKey
    belongs_to :connection_setting, ConnectionSetting

    timestamps(type: :utc_datetime)
  end

  def event_types, do: @event_types
  def statuses, do: @statuses

  def create_changeset(event, attrs) do
    event
    |> cast(attrs, [
      :tenant_id,
      :api_key_id,
      :connection_setting_id,
      :public_id,
      :event_type,
      :idempotency_key,
      :source,
      :source_store_id,
      :external_id,
      :sku,
      :status,
      :occurred_at,
      :received_at,
      :metadata
    ])
    |> put_generated_public_id()
    |> normalize_strings([
      :event_type,
      :idempotency_key,
      :source,
      :source_store_id,
      :external_id,
      :sku
    ])
    |> validate_required([
      :tenant_id,
      :api_key_id,
      :connection_setting_id,
      :public_id,
      :event_type,
      :idempotency_key,
      :source,
      :source_store_id,
      :status,
      :occurred_at,
      :received_at,
      :metadata
    ])
    |> validate_common()
    |> validate_external_id_for_event_type()
  end

  def status_changeset(event, attrs) do
    event
    |> cast(attrs, [:status, :processed_at, :error_code, :error_message, :metadata])
    |> validate_required([:status])
    |> validate_common()
  end

  def generate_public_id do
    random =
      @public_id_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    @public_id_prefix <> random
  end

  defp put_generated_public_id(changeset) do
    case get_field(changeset, :public_id) do
      value when is_binary(value) and value != "" -> changeset
      _other -> put_change(changeset, :public_id, generate_public_id())
    end
  end

  defp normalize_strings(changeset, fields) do
    Enum.reduce(fields, changeset, fn field, changeset ->
      update_change(changeset, field, fn
        value when is_binary(value) ->
          value
          |> String.trim()
          |> empty_to_nil()

        value ->
          value
      end)
    end)
  end

  defp validate_common(changeset) do
    changeset
    |> validate_format(:public_id, ~r/^int_evt_[A-Za-z0-9_-]+$/)
    |> validate_length(:event_type, max: 80)
    |> validate_length(:idempotency_key, min: 1, max: 255)
    |> validate_length(:source, min: 1, max: 80)
    |> validate_length(:source_store_id, min: 1, max: 255)
    |> validate_length(:external_id, max: 255)
    |> validate_length(:sku, max: 255)
    |> validate_length(:error_code, max: 80)
    |> validate_length(:error_message, max: 500)
    |> validate_inclusion(:event_type, @event_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_metadata()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:api_key_id)
    |> foreign_key_constraint(:connection_setting_id)
    |> unique_constraint(:public_id)
    |> unique_constraint(:idempotency_key, name: :integration_events_tenant_idempotency_key_index)
    |> check_constraint(:event_type, name: :integration_events_event_type_check)
    |> check_constraint(:status, name: :integration_events_status_check)
  end

  defp validate_external_id_for_event_type(changeset) do
    if get_field(changeset, :event_type) in ~w(catalog.product_updated catalog.product_deleted) and
         blank?(get_field(changeset, :external_id)) do
      add_error(changeset, :external_id, "is required for product catalog events")
    else
      changeset
    end
  end

  defp validate_metadata(changeset) do
    validate_change(changeset, :metadata, fn :metadata, metadata ->
      cond do
        not is_map(metadata) ->
          [metadata: "must be a map"]

        contains_sensitive_key?(metadata) ->
          [metadata: "must not contain raw credentials or secrets"]

        metadata_size(metadata) > @metadata_max_bytes ->
          [metadata: "is too large"]

        true ->
          []
      end
    end)
  end

  defp metadata_size(metadata) do
    metadata
    |> Jason.encode()
    |> case do
      {:ok, encoded} -> byte_size(encoded)
      {:error, _reason} -> @metadata_max_bytes + 1
    end
  end

  defp contains_sensitive_key?(%{} = value) do
    Enum.any?(value, fn {key, nested_value} ->
      sensitive_key?(key) or contains_sensitive_key?(nested_value)
    end)
  end

  defp contains_sensitive_key?(value) when is_list(value),
    do: Enum.any?(value, &contains_sensitive_key?/1)

  defp contains_sensitive_key?(_value), do: false

  defp sensitive_key?(key) do
    key
    |> to_string()
    |> String.downcase()
    |> then(
      &Regex.match?(~r/(authorization|bearer|token|secret|password|api[_-]?key|credential)/, &1)
    )
  end

  defp blank?(value), do: is_nil(value) or value == ""
  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value
end
