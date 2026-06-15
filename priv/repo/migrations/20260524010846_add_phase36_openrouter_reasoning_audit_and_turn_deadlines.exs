defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPhase36OpenrouterReasoningAuditAndTurnDeadlines do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :planner_reasoning_effort, :string, null: false, default: "medium"
      add :final_answer_reasoning_min_effort, :string, null: false, default: "medium"
      add :final_answer_reasoning_max_effort, :string, null: false, default: "high"

      add :openrouter_model_fallbacks, {:array, :string},
        null: false,
        default: ["openai/gpt-oss-120b", "openai/gpt-oss-20b", "google/gemma-4-26b-a4b-it"]

      add :openrouter_provider_strategy, :string,
        null: false,
        default: "capability_throughput_price"
    end

    create constraint(:widget_settings, :widget_settings_planner_reasoning_effort_check,
             check: "planner_reasoning_effort IN ('low', 'medium', 'high')"
           )

    create constraint(
             :widget_settings,
             :widget_settings_final_answer_reasoning_min_effort_check,
             check: "final_answer_reasoning_min_effort IN ('low', 'medium', 'high')"
           )

    create constraint(
             :widget_settings,
             :widget_settings_final_answer_reasoning_max_effort_check,
             check: "final_answer_reasoning_max_effort IN ('low', 'medium', 'high')"
           )

    create constraint(
             :widget_settings,
             :widget_settings_final_answer_reasoning_bounds_check,
             check: """
             (final_answer_reasoning_min_effort = 'low' AND final_answer_reasoning_max_effort IN ('low', 'medium', 'high'))
             OR (final_answer_reasoning_min_effort = 'medium' AND final_answer_reasoning_max_effort IN ('medium', 'high'))
             OR (final_answer_reasoning_min_effort = 'high' AND final_answer_reasoning_max_effort = 'high')
             """
           )

    create constraint(
             :widget_settings,
             :widget_settings_openrouter_model_fallbacks_nonempty_check,
             check: "coalesce(array_length(openrouter_model_fallbacks, 1), 0) BETWEEN 1 AND 5"
           )

    create constraint(
             :widget_settings,
             :widget_settings_openrouter_provider_strategy_check,
             check:
               "openrouter_provider_strategy IN ('capability_only', 'capability_throughput_price')"
           )

    alter table(:chat_turns) do
      add :deadline_at, :utc_datetime
    end

    create index(:chat_turns, [:tenant_id, :deadline_at],
             name: :chat_turns_tenant_deadline_running_index,
             where: "deadline_at IS NOT NULL AND status IN ('queued', 'running')"
           )

    create table(:llm_structured_output_audits) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_session_id, references(:chat_sessions, on_delete: :delete_all), null: false
      add :llm_attempt_id, references(:llm_attempts, on_delete: :delete_all), null: false
      add :workflow_phase, :string, null: false
      add :schema_name, :string
      add :schema_sha256, :string
      add :output_sha256, :string
      add :output_redacted, :map, null: false, default: fragment("'{}'::jsonb")
      add :output_excerpt_redacted, :text
      add :parse_status, :string, null: false
      add :contract_failure, :string
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:llm_structured_output_audits, [:tenant_id, :chat_session_id],
             name: :llm_structured_output_audits_tenant_session_index
           )

    create index(:llm_structured_output_audits, [:tenant_id, :llm_attempt_id],
             name: :llm_structured_output_audits_tenant_attempt_index
           )

    create index(:llm_structured_output_audits, [:expires_at],
             name: :llm_structured_output_audits_expires_at_index
           )

    create constraint(:llm_structured_output_audits, :llm_structured_output_audits_phase_check,
             check: "workflow_phase IN ('planner', 'answer', 'compaction')"
           )

    create constraint(
             :llm_structured_output_audits,
             :llm_structured_output_audits_parse_status_check,
             check: "parse_status IN ('valid', 'invalid_json', 'invalid_contract', 'missing')"
           )

    create constraint(
             :llm_structured_output_audits,
             :llm_structured_output_audits_output_excerpt_length_check,
             check: "output_excerpt_redacted IS NULL OR length(output_excerpt_redacted) <= 4000"
           )
  end
end
