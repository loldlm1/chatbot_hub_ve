defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateLlmProviderPathEvents do
  use Ecto.Migration

  def change do
    create table(:llm_provider_path_events) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :user_message_id, references(:chat_messages, on_delete: :nilify_all)
      add :llm_attempt_id, references(:llm_attempts, on_delete: :delete_all), null: false

      add :source_index, :integer, null: false, default: 0
      add :workflow_phase, :string, null: false
      add :provider, :string, null: false
      add :requested_model, :string, null: false
      add :response_model, :string
      add :route_id, :string
      add :route_candidate_id, :string
      add :route_candidate_role, :string
      add :provider_strategy, :string

      add :openrouter_provider_name, :string
      add :openrouter_endpoint_id, :string
      add :openrouter_model_permaslug, :string
      add :openrouter_status, :integer

      add :attempt_status, :string, null: false
      add :path_status, :string, null: false
      add :failure_category, :string
      add :error_type, :string
      add :contract_failure, :string

      add :latency_ms, :integer
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :estimated_cost_micros, :integer
      add :request_flags, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:llm_provider_path_events, [:llm_attempt_id, :source_index],
             name: :llm_provider_path_events_attempt_source_index
           )

    create index(:llm_provider_path_events, [:tenant_id, :chat_session_id],
             name: :llm_provider_path_events_tenant_session_index
           )

    create index(
             :llm_provider_path_events,
             [:tenant_id, :provider, :requested_model, :attempt_status, :inserted_at],
             name: :llm_provider_path_events_tenant_provider_model_status_index
           )

    create index(
             :llm_provider_path_events,
             [:tenant_id, :openrouter_provider_name, :path_status, :inserted_at],
             name: :llm_provider_path_events_tenant_or_provider_status_index
           )

    create index(:llm_provider_path_events, [:expires_at],
             name: :llm_provider_path_events_expires_at_index
           )

    create constraint(:llm_provider_path_events, :llm_provider_path_events_source_index_check,
             check: "source_index >= 0"
           )

    create constraint(:llm_provider_path_events, :llm_provider_path_events_attempt_status_check,
             check: "attempt_status IN ('succeeded', 'failed', 'retrying')"
           )

    create constraint(:llm_provider_path_events, :llm_provider_path_events_path_status_check,
             check: "path_status IN ('succeeded', 'failed', 'unknown')"
           )

    create constraint(
             :llm_provider_path_events,
             :llm_provider_path_events_tokens_nonnegative_check,
             check: """
             (latency_ms IS NULL OR latency_ms >= 0)
             AND (input_tokens IS NULL OR input_tokens >= 0)
             AND (output_tokens IS NULL OR output_tokens >= 0)
             AND (estimated_cost_micros IS NULL OR estimated_cost_micros >= 0)
             """
           )
  end
end
