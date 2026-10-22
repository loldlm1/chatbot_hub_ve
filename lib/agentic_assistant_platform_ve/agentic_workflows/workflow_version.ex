defmodule AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow

  @validation_statuses ~w(pending valid invalid)
  @hash_statuses ~w(placeholder computed)
  @public_id_prefix "wfv_"
  @public_id_bytes 12

  schema "agentic_workflow_versions" do
    field :public_id, :string
    field :version_number, :integer
    field :version_label, :string
    field :validation_status, :string, default: "pending"
    field :mermaid_source, :string
    field :sidecar_json, :map, default: %{}
    field :compiled_workflow_json, :map, default: %{}
    field :validation_report_json, :map, default: %{}
    field :source_manifest, :map, default: %{}
    field :graph_hash, :string
    field :sidecar_hash, :string
    field :compiled_hash, :string
    field :hash_status, :string, default: "placeholder"
    field :schema_refs, :map, default: %{}
    field :prompt_refs, :map, default: %{}
    field :tool_grant_refs, :map, default: %{}
    field :model_route_policy, :map, default: %{}
    field :context_memory_policy, :map, default: %{}
    field :retry_timeout_budget_policy, :map, default: %{}
    field :approval_policy, :map, default: %{}
    field :compiler_name, :string
    field :compiler_version, :string
    field :compiler_contract_version, :string
    field :reviewed_at, :utc_datetime
    field :metadata, :map, default: %{}

    belongs_to :workflow, Workflow, foreign_key: :agentic_workflow_id
    belongs_to :created_by, User
    belongs_to :reviewed_by, User

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def validation_statuses, do: @validation_statuses
  def hash_statuses, do: @hash_statuses

  def create_changeset(version, attrs) do
    version
    |> cast(attrs, [
      :agentic_workflow_id,
      :version_number,
      :version_label,
      :validation_status,
      :mermaid_source,
      :sidecar_json,
      :compiled_workflow_json,
      :validation_report_json,
      :source_manifest,
      :graph_hash,
      :sidecar_hash,
      :compiled_hash,
      :hash_status,
      :schema_refs,
      :prompt_refs,
      :tool_grant_refs,
      :model_route_policy,
      :context_memory_policy,
      :retry_timeout_budget_policy,
      :approval_policy,
      :compiler_name,
      :compiler_version,
      :compiler_contract_version,
      :created_by_id,
      :reviewed_by_id,
      :reviewed_at,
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
    |> normalize_text(:version_label)
    |> normalize_text(:graph_hash)
    |> normalize_text(:sidecar_hash)
    |> normalize_text(:compiled_hash)
    |> normalize_text(:compiler_name)
    |> normalize_text(:compiler_version)
    |> normalize_text(:compiler_contract_version)
    |> validate_required([
      :public_id,
      :agentic_workflow_id,
      :version_number,
      :validation_status,
      :mermaid_source,
      :sidecar_json,
      :compiled_workflow_json,
      :validation_report_json,
      :source_manifest,
      :graph_hash,
      :sidecar_hash,
      :compiled_hash,
      :hash_status,
      :schema_refs,
      :prompt_refs,
      :tool_grant_refs,
      :model_route_policy,
      :context_memory_policy,
      :retry_timeout_budget_policy,
      :approval_policy,
      :compiler_name,
      :compiler_version,
      :compiler_contract_version,
      :metadata
    ])
    |> validate_format(:public_id, ~r/^wfv_[A-Za-z0-9_-]+$/)
    |> validate_number(:version_number, greater_than: 0)
    |> validate_length(:version_label, max: 120)
    |> validate_inclusion(:validation_status, @validation_statuses)
    |> validate_inclusion(:hash_status, @hash_statuses)
    |> validate_length(:graph_hash, min: 1, max: 256)
    |> validate_length(:sidecar_hash, min: 1, max: 256)
    |> validate_length(:compiled_hash, min: 1, max: 256)
    |> validate_length(:compiler_name, min: 1, max: 120)
    |> validate_length(:compiler_version, min: 1, max: 120)
    |> validate_length(:compiler_contract_version, min: 1, max: 120)
    |> validate_map_fields()
    |> validate_schema_refs_for_valid_status()
    |> validate_tool_grant_refs_for_valid_status()
    |> ArtifactSafety.validate_artifact_fields([
      :mermaid_source,
      :sidecar_json,
      :compiled_workflow_json,
      :validation_report_json,
      :source_manifest,
      :schema_refs,
      :prompt_refs,
      :tool_grant_refs,
      :model_route_policy,
      :context_memory_policy,
      :retry_timeout_budget_policy,
      :approval_policy,
      :metadata
    ])
    |> unique_constraint(:public_id)
    |> unique_constraint([:agentic_workflow_id, :version_number],
      name: :agentic_workflow_versions_workflow_version_number_index
    )
    |> foreign_key_constraint(:agentic_workflow_id)
    |> foreign_key_constraint(:created_by_id)
    |> foreign_key_constraint(:reviewed_by_id)
    |> check_constraint(:version_number, name: :agentic_workflow_versions_number_check)
    |> check_constraint(:validation_status, name: :agentic_workflow_versions_status_check)
    |> check_constraint(:hash_status, name: :agentic_workflow_versions_hash_status_check)
  end

  defp validate_map_fields(changeset) do
    Enum.reduce(
      [
        :sidecar_json,
        :compiled_workflow_json,
        :validation_report_json,
        :source_manifest,
        :schema_refs,
        :prompt_refs,
        :tool_grant_refs,
        :model_route_policy,
        :context_memory_policy,
        :retry_timeout_budget_policy,
        :approval_policy,
        :metadata
      ],
      changeset,
      &validate_map(&2, &1)
    )
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end

  defp validate_schema_refs_for_valid_status(changeset) do
    validate_change(changeset, :schema_refs, fn :schema_refs, value ->
      if get_field(changeset, :validation_status) == "valid" do
        validate_schema_refs(value)
      else
        []
      end
    end)
  end

  defp validate_schema_refs(%{"items" => items}) when is_list(items) and items != [] do
    if Enum.all?(items, &valid_schema_ref?/1) do
      []
    else
      [schema_refs: "must contain safe schema refs with computed hashes"]
    end
  end

  defp validate_schema_refs(_value),
    do: [schema_refs: "must contain at least one schema ref for valid workflow versions"]

  defp valid_schema_ref?(%{} = ref) do
    Enum.all?(["name", "version", "source", "hash"], &present_string?(Map.get(ref, &1))) and
      not SchemaDefinition.placeholder_hash?(Map.get(ref, "hash"))
  end

  defp valid_schema_ref?(_ref), do: false

  defp validate_tool_grant_refs_for_valid_status(changeset) do
    validate_change(changeset, :tool_grant_refs, fn :tool_grant_refs, value ->
      if get_field(changeset, :validation_status) == "valid" do
        validate_tool_grant_refs(value)
      else
        []
      end
    end)
  end

  defp validate_tool_grant_refs(%{"items" => items}) when is_list(items) and items != [] do
    if Enum.all?(items, &valid_tool_grant_ref?/1) do
      []
    else
      [tool_grant_refs: "must contain safe tool grant refs with computed tool schema hashes"]
    end
  end

  defp validate_tool_grant_refs(_value),
    do: [tool_grant_refs: "must contain at least one tool grant ref for valid workflow versions"]

  defp valid_tool_grant_ref?(%{} = grant) do
    Enum.all?(
      ["id", "side_effect_class", "argument_policy", "result_projection"],
      &present_string?(Map.get(grant, &1))
    ) and is_boolean(Map.get(grant, "approval_required")) and
      valid_tool_refs?(Map.get(grant, "tools"))
  end

  defp valid_tool_grant_ref?(_grant), do: false

  defp valid_tool_refs?(tools) when is_list(tools) and tools != [] do
    Enum.all?(tools, fn
      %{} = tool ->
        Enum.all?(["name", "schema_version", "source", "schema_hash"], fn field ->
          present_string?(Map.get(tool, field))
        end) and not SchemaDefinition.placeholder_hash?(Map.get(tool, "schema_hash"))

      _tool ->
        false
    end)
  end

  defp valid_tool_refs?(_tools), do: false

  defp present_string?(value) when is_binary(value), do: String.trim(value) != ""
  defp present_string?(_value), do: false

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end
end
