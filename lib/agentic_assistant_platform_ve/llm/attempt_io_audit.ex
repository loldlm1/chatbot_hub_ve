defmodule AgenticAssistantPlatformVe.LLM.AttemptIOAudit do
  @moduledoc """
  Short-lived, tenant-scoped provider request/response structural audit.

  JSON fields contain only allowlisted shape and control metadata. Provider
  request, response, and error bodies must never be persisted here.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  schema "llm_attempt_io_audits" do
    field :workflow_phase, :string
    field :provider, :string
    field :model, :string
    field :attempt_status, :string

    field :request_json_redacted, :map, default: %{}
    field :response_json_redacted, :map, default: %{}
    field :error_json_redacted, :map, default: %{}
    field :request_sha256, :string
    field :response_sha256, :string
    field :request_bytes, :integer
    field :response_bytes, :integer

    field :openrouter_provider_name, :string
    field :openrouter_endpoint_id, :string
    field :openrouter_model_permaslug, :string
    field :openrouter_status, :integer
    field :provider_generation_id, :string
    field :provider_body_id, :string
    field :provider_http_status, :integer
    field :finish_reason, :string
    field :contract_failure, :string
    field :failure_category, :string

    field :latency_ms, :integer
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :estimated_cost_micros, :integer
    field :metadata, :map, default: %{}
    field :retention_policy, :string, default: "seven_days"
    field :expires_at, :utc_datetime

    belongs_to :tenant, Tenant
    belongs_to :chat_session, Session
    belongs_to :user_message, Message
    belongs_to :llm_attempt, Attempt

    timestamps(type: :utc_datetime)
  end

  def create_changeset(audit, attrs) do
    audit
    |> cast(attrs, fields())
    |> validate_required([
      :tenant_id,
      :chat_session_id,
      :llm_attempt_id,
      :workflow_phase,
      :provider,
      :model,
      :attempt_status,
      :request_json_redacted,
      :response_json_redacted,
      :error_json_redacted,
      :metadata,
      :retention_policy,
      :expires_at
    ])
    |> validate_common()
    |> foreign_key_constraint(:tenant_id)
    |> foreign_key_constraint(:chat_session_id)
    |> foreign_key_constraint(:user_message_id)
    |> foreign_key_constraint(:llm_attempt_id)
    |> unique_constraint(:llm_attempt_id, name: :llm_attempt_io_audits_attempt_index)
    |> check_constraint(:request_bytes, name: :llm_attempt_io_audits_request_bytes_check)
    |> check_constraint(:response_bytes, name: :llm_attempt_io_audits_response_bytes_check)
    |> check_constraint(:latency_ms, name: :llm_attempt_io_audits_token_cost_check)
  end

  def update_changeset(audit, attrs) do
    audit
    |> cast(attrs, fields())
    |> validate_common()
    |> unique_constraint(:llm_attempt_id, name: :llm_attempt_io_audits_attempt_index)
    |> check_constraint(:request_bytes, name: :llm_attempt_io_audits_request_bytes_check)
    |> check_constraint(:response_bytes, name: :llm_attempt_io_audits_response_bytes_check)
    |> check_constraint(:latency_ms, name: :llm_attempt_io_audits_token_cost_check)
  end

  defp fields do
    [
      :tenant_id,
      :chat_session_id,
      :user_message_id,
      :llm_attempt_id,
      :workflow_phase,
      :provider,
      :model,
      :attempt_status,
      :request_json_redacted,
      :response_json_redacted,
      :error_json_redacted,
      :request_sha256,
      :response_sha256,
      :request_bytes,
      :response_bytes,
      :openrouter_provider_name,
      :openrouter_endpoint_id,
      :openrouter_model_permaslug,
      :openrouter_status,
      :provider_generation_id,
      :provider_body_id,
      :provider_http_status,
      :finish_reason,
      :contract_failure,
      :failure_category,
      :latency_ms,
      :input_tokens,
      :output_tokens,
      :estimated_cost_micros,
      :metadata,
      :retention_policy,
      :expires_at
    ]
  end

  defp validate_common(changeset) do
    changeset
    |> validate_length(:workflow_phase, min: 1, max: 80)
    |> validate_length(:provider, min: 1, max: 80)
    |> validate_length(:model, min: 1, max: 160)
    |> validate_length(:attempt_status, min: 1, max: 80)
    |> validate_length(:request_sha256, max: 64)
    |> validate_length(:response_sha256, max: 64)
    |> validate_length(:openrouter_provider_name, max: 160)
    |> validate_length(:openrouter_endpoint_id, max: 160)
    |> validate_length(:openrouter_model_permaslug, max: 220)
    |> validate_length(:provider_generation_id, max: 180)
    |> validate_length(:provider_body_id, max: 180)
    |> validate_length(:finish_reason, max: 80)
    |> validate_length(:contract_failure, max: 160)
    |> validate_length(:failure_category, max: 120)
    |> validate_length(:retention_policy, max: 80)
    |> validate_number(:request_bytes, greater_than_or_equal_to: 0)
    |> validate_number(:response_bytes, greater_than_or_equal_to: 0)
    |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
    |> validate_number(:input_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:output_tokens, greater_than_or_equal_to: 0)
    |> validate_number(:estimated_cost_micros, greater_than_or_equal_to: 0)
    |> validate_map(:request_json_redacted)
    |> validate_map(:response_json_redacted)
    |> validate_map(:error_json_redacted)
    |> validate_map(:metadata)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
