defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Assignment do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @owner_scope_types ~w(tenant organization)
  @assistant_surfaces ~w(storefront organization_catalog tenant_admin organization_admin reporting)
  @environments ~w(development staging production)
  @statuses ~w(active replaced disabled)
  @activation_reasons ~w(initial upgrade rollback manual)
  @public_id_prefix "wfa_"
  @public_id_bytes 12

  schema "agentic_workflow_assignments" do
    field :public_id, :string
    field :owner_scope_type, :string
    field :assistant_surface, :string
    field :environment, :string, default: "development"
    field :rollout_scope, :string, default: "default"
    field :status, :string, default: "active"
    field :activation_reason, :string, default: "manual"
    field :activated_at, :utc_datetime
    field :deactivated_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :workflow, Workflow, foreign_key: :agentic_workflow_id
    belongs_to :workflow_version, WorkflowVersion, foreign_key: :agentic_workflow_version_id
    belongs_to :activated_by, User
    belongs_to :replaced_by_assignment, __MODULE__

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def owner_scope_types, do: @owner_scope_types
  def assistant_surfaces, do: @assistant_surfaces
  def environments, do: @environments
  def statuses, do: @statuses
  def activation_reasons, do: @activation_reasons

  def create_changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [
      :owner_scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :status,
      :activation_reason,
      :activated_by_id,
      :activated_at,
      :deactivated_at,
      :replaced_by_assignment_id,
      :metadata
    ])
    |> put_generated_public_id()
    |> put_default_activated_at()
    |> validate_common()
  end

  def replace_changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [:status, :deactivated_at, :replaced_by_assignment_id, :metadata])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> foreign_key_constraint(:replaced_by_assignment_id)
    |> check_constraint(:status, name: :agentic_workflow_assignments_status_check)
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

  defp put_default_activated_at(changeset) do
    case get_field(changeset, :activated_at) do
      %DateTime{} -> changeset
      _other -> put_change(changeset, :activated_at, DateTime.utc_now(:second))
    end
  end

  defp validate_common(changeset) do
    changeset
    |> normalize_text(:rollout_scope)
    |> validate_required([
      :public_id,
      :owner_scope_type,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :status,
      :activation_reason,
      :activated_at,
      :metadata
    ])
    |> validate_format(:public_id, ~r/^wfa_[A-Za-z0-9_-]+$/)
    |> validate_format(:rollout_scope, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_length(:rollout_scope, min: 1, max: 120)
    |> validate_inclusion(:owner_scope_type, @owner_scope_types)
    |> validate_inclusion(:assistant_surface, @assistant_surfaces)
    |> validate_inclusion(:environment, @environments)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:activation_reason, @activation_reasons)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> validate_owner()
    |> unique_constraint(:public_id)
    |> unique_constraint(
      [:tenant_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
      name: :agentic_workflow_assignments_active_tenant_index
    )
    |> unique_constraint(
      [:organization_id, :assistant_id, :assistant_surface, :environment, :rollout_scope],
      name: :agentic_workflow_assignments_active_organization_index
    )
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:agentic_workflow_id)
    |> foreign_key_constraint(:agentic_workflow_version_id)
    |> foreign_key_constraint(:activated_by_id)
    |> foreign_key_constraint(:replaced_by_assignment_id)
    |> check_constraint(:owner_scope_type,
      name: :agentic_workflow_assignments_owner_scope_type_check
    )
    |> check_constraint(:owner_scope_type, name: :agentic_workflow_assignments_owner_scope_check)
    |> check_constraint(:assistant_surface, name: :agentic_workflow_assignments_surface_check)
    |> check_constraint(:environment, name: :agentic_workflow_assignments_environment_check)
    |> check_constraint(:status, name: :agentic_workflow_assignments_status_check)
    |> check_constraint(:activation_reason,
      name: :agentic_workflow_assignments_activation_reason_check
    )
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :owner_scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id)} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant assignments")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant assignments")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization assignments")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization assignments")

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
