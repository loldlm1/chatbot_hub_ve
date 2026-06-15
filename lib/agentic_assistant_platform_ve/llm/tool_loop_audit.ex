defmodule AgenticAssistantPlatformVe.LLM.ToolLoopAudit do
  @moduledoc """
  Sanitized, short-lived audit record for native tool-loop conclusions.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @workflow_phases ~w(tool_orchestrator native_tool_loop)

  schema "llm_tool_loop_audits" do
    field :workflow_phase, :string
    field :native_tool_round, :integer, default: 0
    field :evidence_status, :string
    field :tool_names, {:array, :string}, default: []
    field :summary_redacted, :map, default: %{}
    field :conclusion_sha256, :string
    field :conclusion_redacted, :string
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :chat_session, Session
    belongs_to :user_message, Message
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  def create_changeset(audit, attrs) do
    audit
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :user_message_id,
      :llm_attempt_id,
      :workflow_phase,
      :native_tool_round,
      :evidence_status,
      :tool_names,
      :summary_redacted,
      :conclusion_sha256,
      :conclusion_redacted,
      :expires_at
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :native_tool_round,
      :tool_names,
      :summary_redacted,
      :expires_at
    ])
    |> validate_inclusion(:workflow_phase, @workflow_phases)
    |> validate_number(:native_tool_round, greater_than_or_equal_to: 0)
    |> validate_length(:evidence_status, max: 80)
    |> validate_length(:conclusion_sha256, max: 64)
    |> validate_length(:conclusion_redacted, max: 1_200)
    |> validate_tool_names()
    |> validate_summary_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> check_constraint(:native_tool_round, name: :llm_tool_loop_audits_round_check)
    |> check_constraint(:workflow_phase, name: :llm_tool_loop_audits_phase_check)
    |> check_constraint(:conclusion_redacted,
      name: :llm_tool_loop_audits_conclusion_length_check
    )
  end

  defp validate_tool_names(changeset) do
    validate_change(changeset, :tool_names, fn :tool_names, values ->
      if is_list(values) and Enum.all?(values, &is_binary/1) do
        []
      else
        [tool_names: "must be a list of strings"]
      end
    end)
  end

  defp validate_summary_map(changeset) do
    validate_change(changeset, :summary_redacted, fn :summary_redacted, value ->
      if is_map(value), do: [], else: [summary_redacted: "must be a map"]
    end)
  end
end
