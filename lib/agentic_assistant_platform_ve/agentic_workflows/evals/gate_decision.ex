defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @owner_scope_types ~w(tenant organization)
  @assistant_surfaces ~w(storefront organization_catalog tenant_admin organization_admin reporting)
  @environments ~w(development staging production)
  @gate_modes ~w(default_scope metadata_only disabled_by_kill_switch)
  @statuses ~w(evaluated blocked superseded)
  @decisions ~w(passed failed missing_eval stale_eval blocked_by_kill_switch disabled rollback_allowed)
  @public_id_prefix "wfg_"
  @public_id_bytes 12

  schema "agentic_workflow_gate_decisions" do
    field :public_id, :string
    field :owner_scope_type, :string
    field :assistant_surface, :string
    field :environment, :string, default: "development"
    field :rollout_scope, :string, default: "default"
    field :gate_policy_ref, :string
    field :gate_mode, :string
    field :status, :string, default: "evaluated"
    field :decision, :string
    field :reason_codes, {:array, :string}, default: []
    field :stale, :boolean, default: false
    field :decided_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :workflow, Workflow, foreign_key: :agentic_workflow_id
    belongs_to :workflow_version, WorkflowVersion, foreign_key: :agentic_workflow_version_id
    belongs_to :eval_run, EvalRun, foreign_key: :agentic_workflow_eval_run_id
    belongs_to :baseline_assignment, Assignment
    belongs_to :decided_by, User

    timestamps(type: :utc_datetime)
  end

  def owner_scope_types, do: @owner_scope_types
  def assistant_surfaces, do: @assistant_surfaces
  def environments, do: @environments
  def gate_modes, do: @gate_modes
  def statuses, do: @statuses
  def decisions, do: @decisions

  def create_changeset(gate_decision, attrs) do
    gate_decision
    |> cast(attrs, [
      :owner_scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :agentic_workflow_eval_run_id,
      :baseline_assignment_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :gate_policy_ref,
      :gate_mode,
      :status,
      :decision,
      :reason_codes,
      :stale,
      :decided_at,
      :decided_by_id,
      :metadata
    ])
    |> put_generated_public_id()
    |> put_default_decided_at()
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

  defp put_default_decided_at(changeset) do
    case get_field(changeset, :decided_at) do
      %DateTime{} -> changeset
      _other -> put_change(changeset, :decided_at, DateTime.utc_now(:second))
    end
  end

  defp validate_common(changeset) do
    changeset
    |> normalize_text(:rollout_scope)
    |> normalize_text(:gate_policy_ref)
    |> validate_required([
      :public_id,
      :owner_scope_type,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :gate_policy_ref,
      :gate_mode,
      :status,
      :decision,
      :reason_codes,
      :stale,
      :decided_at,
      :metadata
    ])
    |> validate_format(:public_id, ~r/^wfg_[A-Za-z0-9_-]+$/)
    |> validate_format(:rollout_scope, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_length(:rollout_scope, min: 1, max: 120)
    |> validate_length(:gate_policy_ref, min: 1, max: 240)
    |> validate_inclusion(:owner_scope_type, @owner_scope_types)
    |> validate_inclusion(:assistant_surface, @assistant_surfaces)
    |> validate_inclusion(:environment, @environments)
    |> validate_inclusion(:gate_mode, @gate_modes)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:decision, @decisions)
    |> validate_string_list(:reason_codes)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:metadata])
    |> validate_owner()
    |> unique_constraint(:public_id)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:agentic_workflow_id)
    |> foreign_key_constraint(:agentic_workflow_version_id,
      name: :aw_gate_decisions_workflow_version_id_fkey
    )
    |> foreign_key_constraint(:agentic_workflow_eval_run_id,
      name: :aw_gate_decisions_eval_run_id_fkey
    )
    |> foreign_key_constraint(:baseline_assignment_id)
    |> foreign_key_constraint(:decided_by_id)
    |> check_constraint(:owner_scope_type,
      name: :agentic_workflow_gate_decisions_owner_scope_type_check
    )
    |> check_constraint(:owner_scope_type,
      name: :agentic_workflow_gate_decisions_owner_scope_check
    )
    |> check_constraint(:assistant_surface, name: :agentic_workflow_gate_decisions_surface_check)
    |> check_constraint(:environment, name: :agentic_workflow_gate_decisions_environment_check)
    |> check_constraint(:gate_mode, name: :agentic_workflow_gate_decisions_gate_mode_check)
    |> check_constraint(:status, name: :agentic_workflow_gate_decisions_status_check)
    |> check_constraint(:decision, name: :agentic_workflow_gate_decisions_decision_check)
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :owner_scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id)} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant gate decisions")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant gate decisions")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization gate decisions")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization gate decisions")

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

  defp validate_string_list(changeset, field) do
    validate_change(changeset, field, fn ^field, values ->
      if is_list(values) and Enum.all?(values, &safe_label?/1) do
        []
      else
        [{field, "must be a list of safe reason codes"}]
      end
    end)
  end

  defp safe_label?(value) when is_binary(value) do
    String.match?(value, ~r/^[a-z][a-z0-9_.-]*$/) and String.length(value) <= 160
  end

  defp safe_label?(_value), do: false

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
