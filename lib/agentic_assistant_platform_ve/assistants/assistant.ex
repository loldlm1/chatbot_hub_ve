defmodule AgenticAssistantPlatformVe.Assistants.Assistant do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @scope_types ~w(tenant organization)
  @roles ~w(tenant_ecommerce organization_catalog)
  @statuses ~w(active disabled)
  @public_id_prefix "asst_"
  @public_id_bytes 12

  schema "agentic_assistants" do
    field :public_id, :string
    field :scope_type, :string
    field :role, :string
    field :name, :string
    field :status, :string, default: "active"
    field :settings, :map, default: %{}
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :default_knowledge_scope, KnowledgeScope

    has_many :knowledge_scopes, KnowledgeScope
    has_one :expertise_profile, ExpertiseProfile

    timestamps(type: :utc_datetime)
  end

  def scope_types, do: @scope_types
  def roles, do: @roles
  def statuses, do: @statuses

  def create_changeset(assistant, attrs) do
    assistant
    |> cast(attrs, [
      :scope_type,
      :tenant_id,
      :organization_id,
      :role,
      :name,
      :status,
      :default_knowledge_scope_id,
      :settings,
      :metadata
    ])
    |> put_generated_public_id()
    |> validate_common()
  end

  def update_changeset(assistant, attrs) do
    assistant
    |> cast(attrs, [:name, :status, :default_knowledge_scope_id, :settings, :metadata])
    |> validate_common()
  end

  def system_changeset(assistant, attrs) do
    assistant
    |> cast(attrs, [
      :public_id,
      :scope_type,
      :tenant_id,
      :organization_id,
      :role,
      :name,
      :status,
      :default_knowledge_scope_id,
      :settings,
      :metadata
    ])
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
    |> normalize_text(:name)
    |> validate_required([:public_id, :scope_type, :role, :name, :status, :settings, :metadata])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_format(:public_id, ~r/^asst_[A-Za-z0-9_-]+$/)
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_inclusion(:role, @roles)
    |> validate_inclusion(:status, @statuses)
    |> validate_scope_owner()
    |> validate_scope_role()
    |> validate_map(:settings)
    |> validate_map(:metadata)
    |> unique_constraint(:public_id)
    |> unique_constraint([:tenant_id, :role],
      name: :agentic_assistants_unique_tenant_role_index
    )
    |> unique_constraint([:organization_id, :role],
      name: :agentic_assistants_unique_organization_role_index
    )
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:default_knowledge_scope_id)
    |> check_constraint(:scope_type, name: :agentic_assistants_scope_type_check)
    |> check_constraint(:role, name: :agentic_assistants_role_check)
    |> check_constraint(:status, name: :agentic_assistants_status_check)
    |> check_constraint(:scope_type, name: :agentic_assistants_scope_owner_check)
    |> check_constraint(:role, name: :agentic_assistants_scope_role_check)
  end

  defp validate_scope_owner(changeset) do
    scope_type = get_field(changeset, :scope_type)
    tenant_id = get_field(changeset, :tenant_id)
    organization_id = get_field(changeset, :organization_id)

    case {scope_type, tenant_id, organization_id} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant assistants")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant assistants")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization assistants")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization assistants")

      _other ->
        changeset
    end
  end

  defp validate_scope_role(changeset) do
    case {get_field(changeset, :scope_type), get_field(changeset, :role)} do
      {"tenant", "tenant_ecommerce"} ->
        changeset

      {"organization", "organization_catalog"} ->
        changeset

      {scope_type, role} when scope_type in @scope_types and role in @roles ->
        add_error(changeset, :role, "is not valid for #{scope_type} assistants")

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
