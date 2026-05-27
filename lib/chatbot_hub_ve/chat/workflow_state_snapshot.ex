defmodule ChatbotHubVe.Chat.WorkflowStateSnapshot do
  @moduledoc """
  Short-lived, sanitized workflow-state snapshot for one chat turn phase.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.WorkflowStep
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.Tenants.Tenant

  @phases ~w(planner tool_orchestrator final_answer)
  @max_snapshot_bytes 32_768
  @max_metadata_bytes 8_192

  schema "chat_turn_workflow_state_snapshots" do
    field :phase, :string
    field :phase_index, :integer
    field :state_version, :string
    field :state_hash, :string
    field :snapshot, :map, default: %{}
    field :metadata, :map, default: %{}
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :session, Session, foreign_key: :chat_session_id
    belongs_to :turn, Turn, foreign_key: :chat_turn_id
    belongs_to :workflow_step, WorkflowStep, foreign_key: :chat_turn_workflow_step_id
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  def phases, do: @phases

  def create_changeset(snapshot, attrs) do
    snapshot
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :chat_turn_id,
      :chat_turn_workflow_step_id,
      :llm_attempt_id,
      :phase,
      :phase_index,
      :state_version,
      :state_hash,
      :snapshot,
      :metadata,
      :expires_at
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :chat_turn_id,
      :phase,
      :phase_index,
      :state_version,
      :state_hash,
      :snapshot,
      :metadata,
      :expires_at
    ])
    |> validate_inclusion(:phase, @phases)
    |> validate_number(:phase_index, greater_than: 0)
    |> validate_length(:state_version, min: 1, max: 80)
    |> validate_format(:state_hash, ~r/\A[a-f0-9]{64}\z/)
    |> validate_map(:snapshot)
    |> validate_map(:metadata)
    |> validate_json_size(:snapshot, @max_snapshot_bytes)
    |> validate_json_size(:metadata, @max_metadata_bytes)
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:chat_turn_id)
    |> foreign_key_constraint(:chat_turn_workflow_step_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> check_constraint(:phase, name: :chat_turn_workflow_state_snapshots_phase_check)
    |> check_constraint(:phase_index,
      name: :chat_turn_workflow_state_snapshots_phase_index_positive_check
    )
    |> check_constraint(:state_version,
      name: :chat_turn_workflow_state_snapshots_state_version_length_check
    )
    |> check_constraint(:state_hash, name: :chat_turn_workflow_state_snapshots_state_hash_check)
    |> check_constraint(:snapshot, name: :chat_turn_workflow_state_snapshots_json_size_check)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end

  defp validate_json_size(changeset, field, max_bytes) do
    validate_change(changeset, field, fn ^field, value ->
      with %{} <- value,
           {:ok, encoded} <- Jason.encode(value),
           true <- byte_size(encoded) <= max_bytes do
        []
      else
        false -> [{field, "is too large"}]
        _other -> []
      end
    end)
  end
end
