defmodule AgenticAssistantPlatformVe.ApiKeys.ApiKey do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @token_types ~w(widget integration admin)
  @statuses ~w(active revoked)
  @allowed_scopes %{
    "widget" => ~w(widget:chat),
    "integration" =>
      ~w(integration:catalog:events integration:catalog:read integration:policies:read integration:live_facts:read),
    "admin" => ~w(admin:tenant:read admin:tenant:write admin:tokens:write)
  }

  schema "api_keys" do
    field :name, :string
    field :token_type, :string
    field :token_prefix, :string
    field :token_digest, :binary
    field :scopes, {:array, :string}, default: []
    field :status, :string, default: "active"
    field :expires_at, :utc_datetime
    field :last_used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :rotated_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :replaced_by, __MODULE__

    timestamps(type: :utc_datetime)
  end

  def token_types, do: @token_types
  def statuses, do: @statuses
  def allowed_scopes, do: @allowed_scopes
  def allowed_scopes(token_type), do: Map.get(@allowed_scopes, token_type, [])

  def create_changeset(api_key, attrs) do
    api_key
    |> cast(attrs, [:name, :scopes, :expires_at, :metadata])
    |> normalize_scopes()
    |> validate_required([
      :tenant_id,
      :name,
      :token_type,
      :token_prefix,
      :token_digest,
      :scopes,
      :status
    ])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_length(:token_prefix, min: 8, max: 32)
    |> validate_inclusion(:token_type, @token_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_scope_values()
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(:token_digest)
    |> check_constraint(:token_type, name: :api_keys_token_type_check)
    |> check_constraint(:status, name: :api_keys_status_check)
  end

  def lifecycle_changeset(api_key, attrs) do
    api_key
    |> cast(attrs, [:status, :last_used_at, :revoked_at, :rotated_at, :replaced_by_id])
    |> validate_inclusion(:status, @statuses)
    |> foreign_key_constraint(:replaced_by_id)
    |> check_constraint(:status, name: :api_keys_status_check)
  end

  defp normalize_scopes(changeset) do
    update_change(changeset, :scopes, fn
      scopes when is_list(scopes) ->
        scopes
        |> Enum.map(&to_string/1)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
        |> Enum.sort()

      value ->
        value
    end)
  end

  defp validate_scope_values(changeset) do
    validate_change(changeset, :scopes, fn :scopes, scopes ->
      token_type = get_field(changeset, :token_type)
      allowed_scopes = allowed_scopes(token_type)

      cond do
        not is_list(scopes) ->
          [scopes: "must be a list of scope strings"]

        scopes == [] ->
          [scopes: "must include at least one scope"]

        not Enum.all?(scopes, &is_binary/1) ->
          [scopes: "must contain only strings"]

        not MapSet.subset?(MapSet.new(scopes), MapSet.new(allowed_scopes)) ->
          [scopes: "contains scopes that are not allowed for this token type"]

        true ->
          []
      end
    end)
  end
end
