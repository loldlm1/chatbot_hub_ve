defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddPhase21WorkflowStateAndRoutes do
  use Ecto.Migration

  def change do
    alter table(:widget_settings) do
      add :workflow_contract, :string, null: false, default: "direct_answer"

      add :live_llm_routes, {:array, :string},
        null: false,
        default: ["openrouter/openai/gpt-oss-120b:free"]
    end

    execute("""
    UPDATE widget_settings
    SET workflow_contract =
      CASE runtime_profile
        WHEN 'live_agentic' THEN 'planned_tool_answer'
        WHEN 'live_production_like' THEN 'planned_answer'
        ELSE 'direct_answer'
      END,
      live_llm_routes =
        CASE
          WHEN live_llm_model LIKE 'cerebras/%' THEN ARRAY[live_llm_model]
          ELSE ARRAY['openrouter/' || live_llm_model]
        END
    """)

    drop constraint(:widget_settings, :widget_settings_live_llm_model_check)

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check:
               "live_llm_model in ('cerebras/gpt-oss-120b', 'nvidia/nemotron-nano-9b-v2:free', 'openai/gpt-oss-20b:free', 'google/gemma-4-26b-a4b-it:free', 'openai/gpt-oss-120b:free', 'openai/gpt-oss-20b', 'google/gemma-4-26b-a4b-it', 'openai/gpt-oss-120b', 'google/gemma-4-31b-it')"
           )

    create constraint(:widget_settings, :widget_settings_workflow_contract_check,
             check:
               "workflow_contract IN ('direct_answer', 'planned_answer', 'planned_tool_answer')"
           )

    create constraint(:widget_settings, :widget_settings_live_llm_routes_nonempty_check,
             check: "array_length(live_llm_routes, 1) >= 1"
           )

    create table(:chat_turn_workflow_steps) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :chat_turn_id, references(:chat_turns, on_delete: :delete_all), null: false
      add :llm_attempt_id, references(:llm_attempts, on_delete: :nilify_all)
      add :step_index, :integer, null: false
      add :stage, :string, null: false
      add :status, :string, null: false, default: "started"
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chat_turn_workflow_steps, [:chat_turn_id, :step_index],
             name: :chat_turn_workflow_steps_turn_step_index
           )

    create index(:chat_turn_workflow_steps, [:tenant_id, :chat_turn_id])
    create index(:chat_turn_workflow_steps, [:tenant_id, :stage])

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_stage_check,
             check: "stage IN ('planner', 'tool', 'answer')"
           )

    create constraint(:chat_turn_workflow_steps, :chat_turn_workflow_steps_status_check,
             check: "status IN ('started', 'succeeded', 'failed', 'skipped')"
           )

    create constraint(
             :chat_turn_workflow_steps,
             :chat_turn_workflow_steps_step_index_positive_check,
             check: "step_index > 0"
           )
  end
end
