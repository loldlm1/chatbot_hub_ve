defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalCaseResult do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun

  @statuses ~w(passed failed blocked skipped)

  schema "agentic_workflow_eval_case_results" do
    field :case_id, :string
    field :case_ref, :string
    field :case_version, :string
    field :required, :boolean, default: true
    field :category, :string
    field :status, :string
    field :reason_code, :string
    field :terminal_status, :string
    field :terminal_node_id, :string
    field :selected_node_count, :integer, default: 0
    field :selected_edge_count, :integer, default: 0
    field :trace_event_count, :integer, default: 0
    field :failure_labels, {:array, :string}, default: []
    field :budget_summary, :map, default: %{}
    field :safe_result_json, :map, default: %{}
    field :metadata, :map, default: %{}

    belongs_to :eval_run, EvalRun, foreign_key: :agentic_workflow_eval_run_id

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def create_changeset(case_result, attrs) do
    case_result
    |> cast(attrs, [
      :agentic_workflow_eval_run_id,
      :case_id,
      :case_ref,
      :case_version,
      :required,
      :category,
      :status,
      :reason_code,
      :terminal_status,
      :terminal_node_id,
      :selected_node_count,
      :selected_edge_count,
      :trace_event_count,
      :failure_labels,
      :budget_summary,
      :safe_result_json,
      :metadata
    ])
    |> normalize_text(:case_id)
    |> normalize_text(:case_ref)
    |> normalize_text(:case_version)
    |> normalize_text(:category)
    |> normalize_text(:reason_code)
    |> normalize_text(:terminal_status)
    |> normalize_text(:terminal_node_id)
    |> validate_required([
      :agentic_workflow_eval_run_id,
      :case_id,
      :case_ref,
      :case_version,
      :required,
      :category,
      :status,
      :selected_node_count,
      :selected_edge_count,
      :trace_event_count,
      :failure_labels,
      :budget_summary,
      :safe_result_json,
      :metadata
    ])
    |> validate_format(:case_id, ~r/^[a-z][a-z0-9_.-]*$/)
    |> validate_length(:case_id, min: 1, max: 160)
    |> validate_length(:case_ref, min: 1, max: 240)
    |> validate_length(:case_version, min: 1, max: 120)
    |> validate_length(:category, min: 1, max: 120)
    |> validate_length(:reason_code, max: 160)
    |> validate_length(:terminal_status, max: 160)
    |> validate_length(:terminal_node_id, max: 160)
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:selected_node_count, greater_than_or_equal_to: 0)
    |> validate_number(:selected_edge_count, greater_than_or_equal_to: 0)
    |> validate_number(:trace_event_count, greater_than_or_equal_to: 0)
    |> validate_string_list(:failure_labels)
    |> validate_map(:budget_summary)
    |> validate_map(:safe_result_json)
    |> validate_map(:metadata)
    |> ArtifactSafety.validate_artifact_fields([:budget_summary, :safe_result_json, :metadata])
    |> unique_constraint([:agentic_workflow_eval_run_id, :case_id],
      name: :agentic_workflow_eval_case_results_run_case_index
    )
    |> foreign_key_constraint(:agentic_workflow_eval_run_id,
      name: :aw_eval_case_results_eval_run_id_fkey
    )
    |> check_constraint(:status, name: :agentic_workflow_eval_case_results_status_check)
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
        [{field, "must be a list of safe labels"}]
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
