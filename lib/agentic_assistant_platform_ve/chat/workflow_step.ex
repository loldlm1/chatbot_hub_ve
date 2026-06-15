defmodule AgenticAssistantPlatformVe.Chat.WorkflowStep do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @stages ~w(compaction planner tool answer final_answer)
  @statuses ~w(started succeeded failed skipped)
  @scope_types ~w(tenant organization)

  schema "chat_turn_workflow_steps" do
    field :scope_type, :string, default: "tenant"
    field :step_index, :integer
    field :stage, :string
    field :status, :string, default: "started"
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :turn, Turn, foreign_key: :chat_turn_id
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  def stages, do: @stages
  def statuses, do: @statuses

  def create_changeset(step, attrs) do
    step
    |> cast(attrs, [
      :scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :chat_turn_id,
      :llm_attempt_id,
      :step_index,
      :stage,
      :status,
      :metadata
    ])
    |> validate_common()
  end

  def update_changeset(step, attrs) do
    step
    |> cast(attrs, [:llm_attempt_id, :status, :metadata])
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:scope_type, :chat_turn_id, :step_index, :stage, :status])
    |> validate_number(:step_index, greater_than: 0)
    |> validate_inclusion(:scope_type, @scope_types)
    |> validate_inclusion(:stage, @stages)
    |> validate_inclusion(:status, @statuses)
    |> validate_metadata()
    |> validate_owner()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:chat_turn_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> unique_constraint([:chat_turn_id, :step_index],
      name: :chat_turn_workflow_steps_turn_step_index
    )
    |> check_constraint(:stage, name: :chat_turn_workflow_steps_stage_check)
    |> check_constraint(:status, name: :chat_turn_workflow_steps_status_check)
    |> check_constraint(:scope_type, name: :chat_turn_workflow_steps_scope_type_check)
    |> check_constraint(:tenant_id, name: :chat_turn_workflow_steps_owner_check)
    |> check_constraint(:step_index,
      name: :chat_turn_workflow_steps_step_index_positive_check
    )
  end

  defp validate_metadata(changeset) do
    validate_change(changeset, :metadata, fn :metadata, value ->
      if is_map(value), do: [], else: [metadata: "must be a map"]
    end)
  end

  defp validate_owner(changeset) do
    case get_field(changeset, :scope_type) do
      "tenant" ->
        changeset
        |> validate_required([:tenant_id])
        |> validate_absent(:organization_id)

      "organization" ->
        changeset
        |> validate_required([:organization_id, :assistant_id])
        |> validate_absent(:tenant_id)

      _other ->
        changeset
    end
  end

  defp validate_absent(changeset, field) do
    case get_field(changeset, field) do
      nil -> changeset
      _value -> add_error(changeset, field, "must be blank for this scope")
    end
  end
end
