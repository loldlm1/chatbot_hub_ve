defmodule AgenticAssistantPlatformVe.Assistants.KnowledgeScopeTenant do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active disabled)

  schema "knowledge_scope_tenants" do
    field :status, :string, default: "active"
    field :priority, :integer, default: 0
    field :metadata, :map, default: %{}

    belongs_to :knowledge_scope, KnowledgeScope
    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(scope_tenant, attrs) do
    scope_tenant
    |> cast(attrs, [:knowledge_scope_id, :tenant_id, :status, :priority, :metadata])
    |> validate_common()
  end

  def update_changeset(scope_tenant, attrs) do
    scope_tenant
    |> cast(attrs, [:status, :priority, :metadata])
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:knowledge_scope_id, :tenant_id, :status, :priority, :metadata])
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:priority, greater_than_or_equal_to: 0)
    |> validate_map(:metadata)
    |> foreign_key_constraint(:knowledge_scope_id)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint([:knowledge_scope_id, :tenant_id])
    |> check_constraint(:status, name: :knowledge_scope_tenants_status_check)
    |> check_constraint(:priority, name: :knowledge_scope_tenants_priority_check)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
