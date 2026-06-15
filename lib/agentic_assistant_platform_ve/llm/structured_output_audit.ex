defmodule AgenticAssistantPlatformVe.LLM.StructuredOutputAudit do
  @moduledoc """
  Sanitized, short-lived audit record for strict structured-output provider data.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @parse_statuses ~w(valid invalid_json invalid_contract missing)
  @workflow_phases ~w(planner answer final_answer compaction)

  @type t :: %__MODULE__{}

  schema "llm_structured_output_audits" do
    field :workflow_phase, :string
    field :schema_name, :string
    field :schema_sha256, :string
    field :output_sha256, :string
    field :output_redacted, :map, default: %{}
    field :output_excerpt_redacted, :string
    field :parse_status, :string
    field :contract_failure, :string
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :chat_session, Session
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  @doc """
  Builds a create changeset for a tenant-scoped structured-output audit record.
  """
  def create_changeset(audit, attrs) do
    audit
    |> cast(attrs, [
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :schema_name,
      :schema_sha256,
      :output_sha256,
      :output_redacted,
      :output_excerpt_redacted,
      :parse_status,
      :contract_failure,
      :expires_at
    ])
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :output_redacted,
      :parse_status,
      :expires_at
    ])
    |> validate_inclusion(:workflow_phase, @workflow_phases)
    |> validate_inclusion(:parse_status, @parse_statuses)
    |> validate_length(:schema_name, max: 120)
    |> validate_length(:schema_sha256, max: 64)
    |> validate_length(:output_sha256, max: 64)
    |> validate_length(:output_excerpt_redacted, max: 4_000)
    |> validate_length(:contract_failure, max: 120)
    |> validate_metadata_map()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> check_constraint(:workflow_phase, name: :llm_structured_output_audits_phase_check)
    |> check_constraint(:parse_status, name: :llm_structured_output_audits_parse_status_check)
    |> check_constraint(:output_excerpt_redacted,
      name: :llm_structured_output_audits_output_excerpt_length_check
    )
  end

  defp validate_metadata_map(changeset) do
    validate_change(changeset, :output_redacted, fn :output_redacted, value ->
      if is_map(value), do: [], else: [output_redacted: "must be a map"]
    end)
  end
end
