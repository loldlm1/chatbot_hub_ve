defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Workflow do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @owner_scope_types ~w(tenant organization)
  @statuses ~w(active disabled archived)
  @public_id_prefix "wf_"
  @public_id_bytes 12

  schema "agentic_workflows" do
    field :public_id, :string
    field :key, :string
    field :name, :string
    field :description, :string
    field :owner_scope_type, :string
    field :status, :string, default: "active"
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    has_many :versions, WorkflowVersion, foreign_key: :agentic_workflow_id

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def owner_scope_types, do: @owner_scope_types
  def statuses, do: @statuses

  def create_changeset(workflow, attrs) do
    workflow
    |> cast(attrs, [
      :owner_scope_type,
      :tenant_id,
      :organization_id,
      :key,
      :name,
      :description,
      :status,
      :metadata
    ])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(workflow, attrs) do
    workflow
    |> cast(attrs, [:name, :description, :status, :metadata])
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

  defp validate_common(changeset) do
    changeset
    |> normalize_text(:key)
    |> normalize_text(:name)
    |> validate_required([:public_id, :owner_scope_type, :key, :name, :status, :metadata])
    |> validate_format(:public_id, ~r/^wf_[A-Za-z0-9_-]+$/)
    |> validate_format(:key, ~r/^[a-z][a-z0-9_]*$/)
    |> validate_length(:key, min: 2, max: 120)
    |> validate_length(:name, min: 2, max: 160)
    |> validate_length(:description, max: 2_000)
    |> validate_inclusion(:owner_scope_type, @owner_scope_types)
    |> validate_inclusion(:status, @statuses)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> validate_owner()
    |> unique_constraint(:public_id)
    |> unique_constraint([:tenant_id, :key], name: :agentic_workflows_unique_tenant_key_index)
    |> unique_constraint([:organization_id, :key],
      name: :agentic_workflows_unique_organization_key_index
    )
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> check_constraint(:owner_scope_type, name: :agentic_workflows_owner_scope_type_check)
    |> check_constraint(:status, name: :agentic_workflows_status_check)
    |> check_constraint(:owner_scope_type, name: :agentic_workflows_owner_scope_check)
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :owner_scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id)} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant workflows")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant workflows")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization workflows")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization workflows")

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
