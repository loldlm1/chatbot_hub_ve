defmodule AgenticAssistantPlatformVe.Catalog.SyncRun do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(running succeeded failed)
  @sync_modes ~w(full)

  schema "catalog_sync_runs" do
    field :status, :string, default: "running"
    field :sync_mode, :string, default: "full"
    field :started_at, :utc_datetime
    field :finished_at, :utc_datetime
    field :last_cursor, :string
    field :products_seen, :integer, default: 0
    field :products_inserted, :integer, default: 0
    field :products_updated, :integer, default: 0
    field :products_soft_deleted, :integer, default: 0
    field :error_type, :string
    field :error_message, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :ecommerce_connection_setting, ConnectionSetting

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def sync_modes, do: @sync_modes

  def start_changeset(sync_run, attrs) do
    sync_run
    |> cast(attrs, [
      :tenant_id,
      :ecommerce_connection_setting_id,
      :status,
      :sync_mode,
      :started_at,
      :metadata
    ])
    |> validate_required([
      :tenant_id,
      :ecommerce_connection_setting_id,
      :status,
      :sync_mode,
      :started_at
    ])
    |> validate_common()
  end

  def complete_changeset(sync_run, attrs) do
    sync_run
    |> cast(attrs, [
      :status,
      :finished_at,
      :last_cursor,
      :products_seen,
      :products_inserted,
      :products_updated,
      :products_soft_deleted,
      :metadata
    ])
    |> validate_required([:status, :finished_at])
    |> validate_common()
  end

  def fail_changeset(sync_run, attrs) do
    sync_run
    |> cast(attrs, [:status, :finished_at, :last_cursor, :error_type, :error_message, :metadata])
    |> trim_error_message()
    |> validate_required([:status, :finished_at, :error_type])
    |> validate_length(:error_type, max: 120)
    |> validate_length(:error_message, max: 500)
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:sync_mode, @sync_modes)
    |> validate_number(:products_seen, greater_than_or_equal_to: 0)
    |> validate_number(:products_inserted, greater_than_or_equal_to: 0)
    |> validate_number(:products_updated, greater_than_or_equal_to: 0)
    |> validate_number(:products_soft_deleted, greater_than_or_equal_to: 0)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:ecommerce_connection_setting_id)
    |> check_constraint(:status, name: :catalog_sync_runs_status_check)
    |> check_constraint(:sync_mode, name: :catalog_sync_runs_sync_mode_check)
  end

  defp trim_error_message(changeset) do
    update_change(changeset, :error_message, fn
      value when is_binary(value) -> String.slice(value, 0, 500)
      value -> value
    end)
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end
end
