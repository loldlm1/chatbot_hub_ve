defmodule AgenticAssistantPlatformVe.Providers.Connection do
  @moduledoc "Tenant-owned provider authority. Only Credentials decrypts its ciphertext."
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "tenant_provider_connections" do
    belongs_to :tenant, AgenticAssistantPlatformVe.Tenants.Tenant
    field :role, :string
    field :provider, :string
    field :auth_mode, :string
    field :model, :string
    field :enabled, :boolean, default: true
    field :state, :string, default: "ready"
    field :encrypted_credentials, :binary, redact: true
    field :generation, :integer, default: 1
    field :access_expires_at, :utc_datetime_usec
    field :lease_id, Ecto.UUID
    field :lease_expires_at, :utc_datetime_usec
    field :last_error, :string
    field :refreshed_at, :utc_datetime_usec
    field :account_fingerprint, :string
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(connection, attrs) do
    connection
    |> cast(attrs, [
      :tenant_id,
      :role,
      :provider,
      :auth_mode,
      :model,
      :enabled,
      :state,
      :encrypted_credentials,
      :generation,
      :access_expires_at,
      :lease_id,
      :lease_expires_at,
      :last_error,
      :refreshed_at,
      :account_fingerprint
    ])
    |> validate_required([
      :tenant_id,
      :role,
      :provider,
      :auth_mode,
      :model,
      :enabled,
      :state,
      :encrypted_credentials,
      :generation
    ])
    |> validate_format(:model, ~r/\A[A-Za-z0-9_:.\/-]{1,200}\z/)
    |> validate_number(:generation, greater_than: 0)
    |> validate_inclusion(:state, [
      "ready",
      "refreshing",
      "refresh_uncertain",
      "reconnect_required"
    ])
    |> validate_pair()
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:tenant_id, :role])
    |> unique_constraint([:provider, :account_fingerprint])
    |> check_constraint(:provider, name: :provider_role_auth)
    |> check_constraint(:generation, name: :provider_generation)
    |> check_constraint(:state, name: :provider_state)
    |> check_constraint(:state, name: :provider_lease)
  end

  defp validate_pair(changeset) do
    case {get_field(changeset, :role), get_field(changeset, :provider),
          get_field(changeset, :auth_mode)} do
      {"primary", "openai", mode} when mode in ["oauth", "api_key"] -> changeset
      {"fallback", "openrouter", "api_key"} -> changeset
      _ -> add_error(changeset, :provider, "does not match role and auth mode")
    end
  end
end
