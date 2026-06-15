defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateLlmAttemptIoAudits do
  use Ecto.Migration

  def change do
    create table(:llm_attempt_io_audits) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :llm_attempt_id, references(:llm_attempts, on_delete: :delete_all), null: false

      add :workflow_phase, :string, null: false
      add :provider, :string, null: false
      add :model, :string, null: false
      add :attempt_status, :string, null: false

      add :request_json_redacted, :map, null: false, default: fragment("'{}'::jsonb")
      add :response_json_redacted, :map, null: false, default: fragment("'{}'::jsonb")
      add :error_json_redacted, :map, null: false, default: fragment("'{}'::jsonb")
      add :request_sha256, :string
      add :response_sha256, :string
      add :request_bytes, :integer
      add :response_bytes, :integer

      add :openrouter_provider_name, :string
      add :openrouter_endpoint_id, :string
      add :openrouter_model_permaslug, :string
      add :openrouter_status, :integer
      add :provider_generation_id, :string
      add :provider_body_id, :string
      add :provider_http_status, :integer
      add :finish_reason, :string
      add :contract_failure, :string
      add :failure_category, :string

      add :latency_ms, :integer
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :estimated_cost_micros, :integer
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :retention_policy, :string, null: false, default: "seven_days"
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:llm_attempt_io_audits, [:llm_attempt_id],
             name: :llm_attempt_io_audits_attempt_index
           )

    create index(:llm_attempt_io_audits, [:tenant_id, :chat_session_id],
             name: :llm_attempt_io_audits_tenant_session_index
           )

    create index(:llm_attempt_io_audits, [:tenant_id, :provider, :model, :attempt_status],
             name: :llm_attempt_io_audits_tenant_provider_status_index
           )

    create index(
             :llm_attempt_io_audits,
             [:tenant_id, :openrouter_provider_name, :failure_category],
             name: :llm_attempt_io_audits_tenant_openrouter_failure_index
           )

    create index(:llm_attempt_io_audits, [:expires_at],
             name: :llm_attempt_io_audits_expires_at_index
           )

    create constraint(:llm_attempt_io_audits, :llm_attempt_io_audits_request_bytes_check,
             check: "request_bytes IS NULL OR request_bytes >= 0"
           )

    create constraint(:llm_attempt_io_audits, :llm_attempt_io_audits_response_bytes_check,
             check: "response_bytes IS NULL OR response_bytes >= 0"
           )

    create constraint(:llm_attempt_io_audits, :llm_attempt_io_audits_token_cost_check,
             check: """
             (latency_ms IS NULL OR latency_ms >= 0)
             AND (input_tokens IS NULL OR input_tokens >= 0)
             AND (output_tokens IS NULL OR output_tokens >= 0)
             AND (estimated_cost_micros IS NULL OR estimated_cost_micros >= 0)
             """
           )
  end
end
