defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalCaseResult
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @owner_scope_types ~w(tenant organization)
  @assistant_surfaces ~w(storefront organization_catalog tenant_admin organization_admin reporting)
  @environments ~w(development staging production)
  @statuses ~w(pending running completed failed)
  @conclusions ~w(not_evaluated passed failed blocked)
  @public_id_prefix "wfe_"
  @public_id_bytes 12

  schema "agentic_workflow_eval_runs" do
    field :public_id, :string
    field :owner_scope_type, :string
    field :assistant_surface, :string
    field :environment, :string, default: "development"
    field :rollout_scope, :string, default: "default"
    field :suite_ref, :string
    field :suite_version, :string
    field :runner, :string
    field :runner_version, :string
    field :status, :string, default: "pending"
    field :conclusion, :string, default: "not_evaluated"
    field :required_case_count, :integer, default: 0
    field :optional_case_count, :integer, default: 0
    field :passed_case_count, :integer, default: 0
    field :failed_case_count, :integer, default: 0
    field :blocked_case_count, :integer, default: 0
    field :skipped_case_count, :integer, default: 0
    field :graph_hash, :string
    field :sidecar_hash, :string
    field :compiled_hash, :string
    field :schema_hash, :string
    field :prompt_hash, :string
    field :tool_grant_hash, :string
    field :context_policy_hash, :string
    field :eval_policy_hash, :string
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :report_json, :map, default: %{}
    field :report_hash, :string
    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant
    belongs_to :organization, Organization
    belongs_to :assistant, Assistant
    belongs_to :workflow, Workflow, foreign_key: :agentic_workflow_id
    belongs_to :workflow_version, WorkflowVersion, foreign_key: :agentic_workflow_version_id
    belongs_to :baseline_assignment, Assignment
    belongs_to :baseline_workflow_version, WorkflowVersion
    belongs_to :generated_by, User
    has_many :case_results, EvalCaseResult, foreign_key: :agentic_workflow_eval_run_id

    timestamps(type: :utc_datetime)
  end

  def owner_scope_types, do: @owner_scope_types
  def assistant_surfaces, do: @assistant_surfaces
  def environments, do: @environments
  def statuses, do: @statuses
  def conclusions, do: @conclusions

  def create_changeset(eval_run, attrs) do
    eval_run
    |> cast(attrs, [
      :owner_scope_type,
      :tenant_id,
      :organization_id,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :baseline_assignment_id,
      :baseline_workflow_version_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :suite_ref,
      :suite_version,
      :runner,
      :runner_version,
      :status,
      :conclusion,
      :required_case_count,
      :optional_case_count,
      :passed_case_count,
      :failed_case_count,
      :blocked_case_count,
      :skipped_case_count,
      :graph_hash,
      :sidecar_hash,
      :compiled_hash,
      :schema_hash,
      :prompt_hash,
      :tool_grant_hash,
      :context_policy_hash,
      :eval_policy_hash,
      :started_at,
      :completed_at,
      :generated_by_id,
      :report_json,
      :report_hash,
      :metadata
    ])
    |> put_generated_public_id()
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
    |> normalize_text(:rollout_scope)
    |> normalize_text(:suite_ref)
    |> normalize_text(:suite_version)
    |> normalize_text(:runner)
    |> normalize_text(:runner_version)
    |> normalize_hash_fields()
    |> validate_required([
      :public_id,
      :owner_scope_type,
      :assistant_id,
      :agentic_workflow_id,
      :agentic_workflow_version_id,
      :assistant_surface,
      :environment,
      :rollout_scope,
      :suite_ref,
      :suite_version,
      :runner,
      :runner_version,
      :status,
      :conclusion,
      :required_case_count,
      :optional_case_count,
      :passed_case_count,
      :failed_case_count,
      :blocked_case_count,
      :skipped_case_count,
      :report_json,
      :metadata
    ])
    |> validate_format(:public_id, ~r/^wfe_[A-Za-z0-9_-]+$/)
    |> validate_format(:rollout_scope, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_format(:suite_ref, ~r/^workflow_eval\.[a-z][a-z0-9_.-]*$/)
    |> validate_length(:rollout_scope, min: 1, max: 120)
    |> validate_length(:suite_ref, min: 1, max: 240)
    |> validate_length(:suite_version, min: 1, max: 120)
    |> validate_length(:runner, min: 1, max: 120)
    |> validate_length(:runner_version, min: 1, max: 120)
    |> validate_length(:report_hash, max: 256)
    |> validate_inclusion(:owner_scope_type, @owner_scope_types)
    |> validate_inclusion(:assistant_surface, @assistant_surfaces)
    |> validate_inclusion(:environment, @environments)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:conclusion, @conclusions)
    |> validate_number(:required_case_count, greater_than_or_equal_to: 0)
    |> validate_number(:optional_case_count, greater_than_or_equal_to: 0)
    |> validate_number(:passed_case_count, greater_than_or_equal_to: 0)
    |> validate_number(:failed_case_count, greater_than_or_equal_to: 0)
    |> validate_number(:blocked_case_count, greater_than_or_equal_to: 0)
    |> validate_number(:skipped_case_count, greater_than_or_equal_to: 0)
    |> validate_hash_lengths()
    |> validate_map(:report_json)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:report_json, :metadata])
    |> validate_owner()
    |> unique_constraint(:public_id)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> foreign_key_constraint(:agentic_workflow_id)
    |> foreign_key_constraint(:agentic_workflow_version_id)
    |> foreign_key_constraint(:baseline_assignment_id)
    |> foreign_key_constraint(:baseline_workflow_version_id)
    |> foreign_key_constraint(:generated_by_id)
    |> check_constraint(:owner_scope_type,
      name: :agentic_workflow_eval_runs_owner_scope_type_check
    )
    |> check_constraint(:owner_scope_type, name: :agentic_workflow_eval_runs_owner_scope_check)
    |> check_constraint(:assistant_surface, name: :agentic_workflow_eval_runs_surface_check)
    |> check_constraint(:environment, name: :agentic_workflow_eval_runs_environment_check)
    |> check_constraint(:status, name: :agentic_workflow_eval_runs_status_check)
    |> check_constraint(:conclusion, name: :agentic_workflow_eval_runs_conclusion_check)
  end

  defp validate_owner(changeset) do
    case {get_field(changeset, :owner_scope_type), get_field(changeset, :tenant_id),
          get_field(changeset, :organization_id)} do
      {"tenant", tenant_id, nil} when is_integer(tenant_id) ->
        changeset

      {"organization", nil, organization_id} when is_integer(organization_id) ->
        changeset

      {"tenant", nil, _organization_id} ->
        add_error(changeset, :tenant_id, "is required for tenant eval runs")

      {"tenant", _tenant_id, _organization_id} ->
        add_error(changeset, :organization_id, "must be blank for tenant eval runs")

      {"organization", _tenant_id, nil} ->
        add_error(changeset, :organization_id, "is required for organization eval runs")

      {"organization", _tenant_id, _organization_id} ->
        add_error(changeset, :tenant_id, "must be blank for organization eval runs")

      _other ->
        changeset
    end
  end

  defp normalize_hash_fields(changeset) do
    Enum.reduce(
      [
        :graph_hash,
        :sidecar_hash,
        :compiled_hash,
        :schema_hash,
        :prompt_hash,
        :tool_grant_hash,
        :context_policy_hash,
        :eval_policy_hash,
        :report_hash
      ],
      changeset,
      &normalize_text(&2, &1)
    )
  end

  defp validate_hash_lengths(changeset) do
    Enum.reduce(
      [
        :graph_hash,
        :sidecar_hash,
        :compiled_hash,
        :schema_hash,
        :prompt_hash,
        :tool_grant_hash,
        :context_policy_hash,
        :eval_policy_hash
      ],
      changeset,
      &validate_length(&2, &1, max: 256)
    )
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
