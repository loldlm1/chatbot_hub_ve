defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitch do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @owner_scope_types ~w(tenant organization)
  @assistant_surfaces ~w(storefront organization_catalog tenant_admin organization_admin reporting)
  @environments ~w(development staging production)
  @statuses ~w(active cleared)
  @public_id_prefix "wfk_"
  @public_id_bytes 12

  schema "agentic_workflow_activation_kill_switches" do
    field :public_id, :string
    field :owner_scope_type, :string
    field :assistant_surface, :string
    field :environment, :string, default: "development"
    field :rollout_scope, :string, default: "default"
    field :status, :string, default: "active"
    field :reason_code, :string
    field :set_at, :utc_datetime
    field :cleared_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :set_by, User
    belongs_to :cleared_by, User

    timestamps(type: :utc_datetime)
  end

  def create_changeset(kill_switch, attrs) do
    kill_switch
    |> cast(attrs, [
      :owner_scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :status,
      :reason_code,
      :set_at,
      :set_by_id,
      :cleared_at,
      :cleared_by_id,
      :metadata
    ])
    |> put_generated_public_id()
    |> put_default_set_at()
    |> validate_common()
  end

  def clear_changeset(kill_switch, attrs) do
    kill_switch
    |> cast(attrs, [:status, :cleared_at, :cleared_by_id, :metadata])
    |> put_change(:status, "cleared")
    |> put_default_cleared_at()
    |> validate_required([:status, :cleared_at, :metadata])
    |> validate_inclusion(:status, @statuses)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> foreign_key_constraint(:cleared_by_id, name: :aw_kill_switches_cleared_by_id_fkey)
    |> check_constraint(:status, name: :aw_kill_switches_status_check)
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

  defp put_default_set_at(changeset) do
    case get_field(changeset, :set_at) do
      %DateTime{} -> changeset
      _other -> put_change(changeset, :set_at, DateTime.utc_now(:second))
    end
  end

  defp put_default_cleared_at(changeset) do
    case get_field(changeset, :cleared_at) do
      %DateTime{} -> changeset
      _other -> put_change(changeset, :cleared_at, DateTime.utc_now(:second))
    end
  end

  defp validate_common(changeset) do
    changeset
    |> normalize_text(:rollout_scope)
    |> normalize_text(:reason_code)
    |> validate_required([
      :public_id,
      :owner_scope_type,
      :assistant_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :status,
      :reason_code,
      :set_at,
      :metadata
    ])
    |> validate_format(:public_id, ~r/^wfk_[A-Za-z0-9_-]+$/)
    |> validate_format(:rollout_scope, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_format(:reason_code, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_length(:rollout_scope, min: 1, max: 120)
    |> validate_length(:reason_code, min: 1, max: 160)
    |> validate_inclusion(:owner_scope_type, @owner_scope_types)
    |> validate_inclusion(:assistant_surface, @assistant_surfaces)
    |> validate_inclusion(:environment, @environments)
    |> validate_inclusion(:status, @statuses)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> validate_owner()
    |> unique_constraint(:public_id, name: :aw_kill_switches_public_id_index)
    |> unique_constraint(
      [:tenant_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
      name: :aw_kill_switches_active_tenant_index
    )
    |> unique_constraint(
      [:organization_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
      name: :aw_kill_switches_active_org_index
    )
    |> foreign_key_constraint(:tenant_id, name: :aw_kill_switches_tenant_id_fkey)
    |> foreign_key_constraint(:organization_id, name: :aw_kill_switches_org_id_fkey)
    |> foreign_key_constraint(:assistant_id, name: :aw_kill_switches_assistant_id_fkey)
    |> foreign_key_constraint(:set_by_id, name: :aw_kill_switches_set_by_id_fkey)
    |> check_constraint(:owner_scope_type, name: :aw_kill_switches_owner_scope_type_check)
    |> check_constraint(:owner_scope_type, name: :aw_kill_switches_owner_scope_check)
    |> check_constraint(:assistant_surface, name: :aw_kill_switches_surface_check)
    |> check_constraint(:environment, name: :aw_kill_switches_environment_check)
    |> check_constraint(:status, name: :aw_kill_switches_status_check)
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :owner_scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id)} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant kill switches")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant kill switches")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization kill switches")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization kill switches")

      _other ->
        changeset
    end
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
