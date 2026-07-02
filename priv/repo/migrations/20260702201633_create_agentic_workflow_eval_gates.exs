defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateAgenticWorkflowEvalGates do
  use Ecto.Migration

  def change do
    create table(:agentic_workflow_eval_runs) do
      add :public_id, :string, null: false
      add :owner_scope_type, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false

      add :agentic_workflow_id, references(:agentic_workflows, on_delete: :delete_all),
        null: false

      add :agentic_workflow_version_id,
          references(:agentic_workflow_versions, on_delete: :delete_all),
          null: false

      add :baseline_assignment_id,
          references(:agentic_workflow_assignments, on_delete: :nilify_all)

      add :baseline_workflow_version_id,
          references(:agentic_workflow_versions, on_delete: :nilify_all)

      add :assistant_surface, :string, null: false
      add :environment, :string, null: false, default: "development"
      add :rollout_scope, :string, null: false, default: "default"
      add :suite_ref, :string, null: false
      add :suite_version, :string, null: false
      add :runner, :string, null: false
      add :runner_version, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :conclusion, :string, null: false, default: "not_evaluated"
      add :required_case_count, :integer, null: false, default: 0
      add :optional_case_count, :integer, null: false, default: 0
      add :passed_case_count, :integer, null: false, default: 0
      add :failed_case_count, :integer, null: false, default: 0
      add :blocked_case_count, :integer, null: false, default: 0
      add :skipped_case_count, :integer, null: false, default: 0
      add :graph_hash, :string
      add :sidecar_hash, :string
      add :compiled_hash, :string
      add :schema_hash, :string
      add :prompt_hash, :string
      add :tool_grant_hash, :string
      add :context_policy_hash, :string
      add :eval_policy_hash, :string
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime
      add :generated_by_id, references(:accounts_users, on_delete: :nilify_all)
      add :report_json, :map, null: false, default: fragment("'{}'::jsonb")
      add :report_hash, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflow_eval_runs, [:public_id])
    create index(:agentic_workflow_eval_runs, [:tenant_id])
    create index(:agentic_workflow_eval_runs, [:organization_id])
    create index(:agentic_workflow_eval_runs, [:assistant_id])
    create index(:agentic_workflow_eval_runs, [:agentic_workflow_id])
    create index(:agentic_workflow_eval_runs, [:agentic_workflow_version_id])
    create index(:agentic_workflow_eval_runs, [:baseline_assignment_id])
    create index(:agentic_workflow_eval_runs, [:baseline_workflow_version_id])
    create index(:agentic_workflow_eval_runs, [:generated_by_id])

    create index(
             :agentic_workflow_eval_runs,
             [
               :owner_scope_type,
               :assistant_id,
               :agentic_workflow_version_id,
               :assistant_surface,
               :environment,
               :rollout_scope,
               :suite_ref,
               :status,
               :conclusion
             ],
             name: :agentic_workflow_eval_runs_gate_lookup_index
           )

    create constraint(
             :agentic_workflow_eval_runs,
             :agentic_workflow_eval_runs_owner_scope_type_check,
             check: "owner_scope_type IN ('tenant', 'organization')"
           )

    create constraint(:agentic_workflow_eval_runs, :agentic_workflow_eval_runs_owner_scope_check,
             check: """
             (
               owner_scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               owner_scope_type = 'organization'
               AND organization_id IS NOT NULL
               AND tenant_id IS NULL
             )
             """
           )

    create constraint(:agentic_workflow_eval_runs, :agentic_workflow_eval_runs_surface_check,
             check:
               "assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')"
           )

    create constraint(:agentic_workflow_eval_runs, :agentic_workflow_eval_runs_environment_check,
             check: "environment IN ('development', 'staging', 'production')"
           )

    create constraint(:agentic_workflow_eval_runs, :agentic_workflow_eval_runs_status_check,
             check: "status IN ('pending', 'running', 'completed', 'failed')"
           )

    create constraint(:agentic_workflow_eval_runs, :agentic_workflow_eval_runs_conclusion_check,
             check: "conclusion IN ('not_evaluated', 'passed', 'failed', 'blocked')"
           )

    create table(:agentic_workflow_eval_case_results) do
      add :agentic_workflow_eval_run_id,
          references(:agentic_workflow_eval_runs,
            on_delete: :delete_all,
            name: :aw_eval_case_results_eval_run_id_fkey
          ),
          null: false

      add :case_id, :string, null: false
      add :case_ref, :string, null: false
      add :case_version, :string, null: false
      add :required, :boolean, null: false, default: true
      add :category, :string, null: false
      add :status, :string, null: false
      add :reason_code, :string
      add :terminal_status, :string
      add :terminal_node_id, :string
      add :selected_node_count, :integer, null: false, default: 0
      add :selected_edge_count, :integer, null: false, default: 0
      add :trace_event_count, :integer, null: false, default: 0
      add :failure_labels, {:array, :string}, null: false, default: []
      add :budget_summary, :map, null: false, default: fragment("'{}'::jsonb")
      add :safe_result_json, :map, null: false, default: fragment("'{}'::jsonb")
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :agentic_workflow_eval_case_results,
             [:agentic_workflow_eval_run_id, :case_id],
             name: :agentic_workflow_eval_case_results_run_case_index
           )

    create index(:agentic_workflow_eval_case_results, [:agentic_workflow_eval_run_id],
             name: :aw_eval_case_results_eval_run_id_index
           )

    create index(:agentic_workflow_eval_case_results, [:status])

    create constraint(
             :agentic_workflow_eval_case_results,
             :agentic_workflow_eval_case_results_status_check,
             check: "status IN ('passed', 'failed', 'blocked', 'skipped')"
           )

    create table(:agentic_workflow_gate_decisions) do
      add :public_id, :string, null: false
      add :owner_scope_type, :string, null: false
      add :tenant_id, references(:tenants, on_delete: :delete_all)
      add :organization_id, references(:organizations, on_delete: :delete_all)
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false

      add :agentic_workflow_id, references(:agentic_workflows, on_delete: :delete_all),
        null: false

      add :agentic_workflow_version_id,
          references(:agentic_workflow_versions,
            on_delete: :delete_all,
            name: :aw_gate_decisions_workflow_version_id_fkey
          ),
          null: false

      add :agentic_workflow_eval_run_id,
          references(:agentic_workflow_eval_runs,
            on_delete: :nilify_all,
            name: :aw_gate_decisions_eval_run_id_fkey
          )

      add :baseline_assignment_id,
          references(:agentic_workflow_assignments, on_delete: :nilify_all)

      add :assistant_surface, :string, null: false
      add :environment, :string, null: false, default: "development"
      add :rollout_scope, :string, null: false, default: "default"
      add :gate_policy_ref, :string, null: false
      add :gate_mode, :string, null: false
      add :status, :string, null: false, default: "evaluated"
      add :decision, :string, null: false
      add :reason_codes, {:array, :string}, null: false, default: []
      add :stale, :boolean, null: false, default: false
      add :decided_at, :utc_datetime, null: false
      add :decided_by_id, references(:accounts_users, on_delete: :nilify_all)
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:agentic_workflow_gate_decisions, [:public_id])
    create index(:agentic_workflow_gate_decisions, [:tenant_id])
    create index(:agentic_workflow_gate_decisions, [:organization_id])
    create index(:agentic_workflow_gate_decisions, [:assistant_id])
    create index(:agentic_workflow_gate_decisions, [:agentic_workflow_id])

    create index(:agentic_workflow_gate_decisions, [:agentic_workflow_version_id],
             name: :aw_gate_decisions_workflow_version_id_index
           )

    create index(:agentic_workflow_gate_decisions, [:agentic_workflow_eval_run_id],
             name: :aw_gate_decisions_eval_run_id_index
           )

    create index(:agentic_workflow_gate_decisions, [:baseline_assignment_id])
    create index(:agentic_workflow_gate_decisions, [:decided_by_id])

    create index(
             :agentic_workflow_gate_decisions,
             [
               :owner_scope_type,
               :assistant_id,
               :agentic_workflow_version_id,
               :assistant_surface,
               :environment,
               :rollout_scope,
               :gate_policy_ref,
               :decision,
               :inserted_at
             ],
             name: :agentic_workflow_gate_decisions_latest_index
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_owner_scope_type_check,
             check: "owner_scope_type IN ('tenant', 'organization')"
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_owner_scope_check,
             check: """
             (
               owner_scope_type = 'tenant'
               AND tenant_id IS NOT NULL
               AND organization_id IS NULL
             )
             OR
             (
               owner_scope_type = 'organization'
               AND organization_id IS NOT NULL
               AND tenant_id IS NULL
             )
             """
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_surface_check,
             check:
               "assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')"
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_environment_check,
             check: "environment IN ('development', 'staging', 'production')"
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_gate_mode_check,
             check: "gate_mode IN ('default_scope', 'metadata_only', 'disabled_by_kill_switch')"
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_status_check,
             check: "status IN ('evaluated', 'blocked', 'superseded')"
           )

    create constraint(
             :agentic_workflow_gate_decisions,
             :agentic_workflow_gate_decisions_decision_check,
             check:
               "decision IN ('passed', 'failed', 'missing_eval', 'stale_eval', 'blocked_by_kill_switch', 'disabled', 'rollback_allowed')"
           )
  end
end
