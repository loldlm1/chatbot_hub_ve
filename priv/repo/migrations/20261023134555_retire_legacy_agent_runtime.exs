defmodule AgenticAssistantPlatformVe.Repo.Migrations.RetireLegacyAgentRuntime do
  use Ecto.Migration

  # Scope proven from the owned schema, runtime/test consumer searches and explicit
  # fresh assistant-data authorization. Historical migrations remain unchanged.
  # Down restores the prior empty schema only; it cannot restore deleted content/jobs.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("LOCK TABLE public.oban_jobs IN SHARE ROW EXCLUSIVE MODE")

    execute(~S"""
    DO $$ BEGIN
      IF EXISTS (SELECT 1 FROM public.oban_jobs WHERE state = 'executing' AND worker IN ('AgenticAssistantPlatformVe.Chat.Workers.TurnWorker', 'AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterGenerationReconciliationWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker')) THEN
        RAISE EXCEPTION 'Stop legacy assistant workers before runtime retirement';
      END IF;
    END $$;
    """)

    execute(
      "DELETE FROM public.oban_jobs WHERE worker IN ('AgenticAssistantPlatformVe.Chat.Workers.TurnWorker', 'AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterGenerationReconciliationWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker', 'AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker')"
    )

    execute("ALTER TABLE public.agent_memory_context_manifests DROP COLUMN llm_attempt_id")
    execute("ALTER TABLE public.agent_memory_reasoning_attempts DROP COLUMN llm_attempt_id")
    execute("ALTER TABLE public.rag_retrieval_traces DROP COLUMN llm_attempt_id")

    execute(
      "DROP TABLE public.agentic_workflow_activation_kill_switches, public.agentic_workflow_assignments, public.agentic_workflow_eval_case_results, public.agentic_workflow_eval_runs, public.agentic_workflow_gate_decisions, public.agentic_workflow_versions, public.agentic_workflows, public.chat_turn_workflow_state_snapshots, public.chat_turn_workflow_steps, public.llm_attempt_context_manifests, public.llm_attempt_io_audits, public.llm_attempts, public.llm_provider_path_events, public.llm_structured_output_audits, public.llm_tool_loop_audits, public.open_router_models, public.open_router_provider_endpoints, public.open_router_model_validation_runs"
    )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    execute(~S"""
    CREATE TABLE public.agentic_workflow_activation_kill_switches (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        owner_scope_type character varying(255) NOT NULL,
        tenant_id bigint,
        organization_id bigint,
        assistant_id bigint NOT NULL,
        assistant_surface character varying(255) NOT NULL,
        environment character varying(255) DEFAULT 'development'::character varying NOT NULL,
        rollout_scope character varying(255) DEFAULT 'default'::character varying NOT NULL,
        status character varying(255) DEFAULT 'active'::character varying NOT NULL,
        reason_code character varying(255) NOT NULL,
        set_at timestamp(0) without time zone NOT NULL,
        set_by_id bigint,
        cleared_at timestamp(0) without time zone,
        cleared_by_id bigint,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT aw_kill_switches_environment_check CHECK ((environment IN ('development', 'staging', 'production'))),
        CONSTRAINT aw_kill_switches_owner_scope_check CHECK (((((owner_scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((owner_scope_type)::text = 'organization'::text) AND (organization_id IS NOT NULL) AND (tenant_id IS NULL)))),
        CONSTRAINT aw_kill_switches_owner_scope_type_check CHECK ((owner_scope_type IN ('tenant', 'organization'))),
        CONSTRAINT aw_kill_switches_status_check CHECK ((status IN ('active', 'cleared'))),
        CONSTRAINT aw_kill_switches_surface_check CHECK ((assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_activation_kill_switches_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_activation_kill_switches_id_seq OWNED BY public.agentic_workflow_activation_kill_switches.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflow_assignments (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        owner_scope_type character varying(255) NOT NULL,
        tenant_id bigint,
        organization_id bigint,
        assistant_id bigint NOT NULL,
        agentic_workflow_id bigint NOT NULL,
        agentic_workflow_version_id bigint NOT NULL,
        assistant_surface character varying(255) NOT NULL,
        environment character varying(255) DEFAULT 'development'::character varying NOT NULL,
        rollout_scope character varying(255) DEFAULT 'default'::character varying NOT NULL,
        status character varying(255) DEFAULT 'active'::character varying NOT NULL,
        activation_reason character varying(255) DEFAULT 'manual'::character varying NOT NULL,
        activated_by_id bigint,
        activated_at timestamp(0) without time zone NOT NULL,
        deactivated_at timestamp(0) without time zone,
        replaced_by_assignment_id bigint,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflow_assignments_activation_reason_check CHECK ((activation_reason IN ('initial', 'upgrade', 'rollback', 'manual'))),
        CONSTRAINT agentic_workflow_assignments_environment_check CHECK ((environment IN ('development', 'staging', 'production'))),
        CONSTRAINT agentic_workflow_assignments_owner_scope_check CHECK (((((owner_scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((owner_scope_type)::text = 'organization'::text) AND (organization_id IS NOT NULL) AND (tenant_id IS NULL)))),
        CONSTRAINT agentic_workflow_assignments_owner_scope_type_check CHECK ((owner_scope_type IN ('tenant', 'organization'))),
        CONSTRAINT agentic_workflow_assignments_status_check CHECK ((status IN ('active', 'replaced', 'disabled'))),
        CONSTRAINT agentic_workflow_assignments_surface_check CHECK ((assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_assignments_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_assignments_id_seq OWNED BY public.agentic_workflow_assignments.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflow_eval_case_results (
        id bigint NOT NULL,
        agentic_workflow_eval_run_id bigint NOT NULL,
        case_id character varying(255) NOT NULL,
        case_ref character varying(255) NOT NULL,
        case_version character varying(255) NOT NULL,
        required boolean DEFAULT true NOT NULL,
        category character varying(255) NOT NULL,
        status character varying(255) NOT NULL,
        reason_code character varying(255),
        terminal_status character varying(255),
        terminal_node_id character varying(255),
        selected_node_count integer DEFAULT 0 NOT NULL,
        selected_edge_count integer DEFAULT 0 NOT NULL,
        trace_event_count integer DEFAULT 0 NOT NULL,
        failure_labels character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
        budget_summary jsonb DEFAULT '{}'::jsonb NOT NULL,
        safe_result_json jsonb DEFAULT '{}'::jsonb NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflow_eval_case_results_status_check CHECK ((status IN ('passed', 'failed', 'blocked', 'skipped')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_eval_case_results_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_eval_case_results_id_seq OWNED BY public.agentic_workflow_eval_case_results.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflow_eval_runs (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        owner_scope_type character varying(255) NOT NULL,
        tenant_id bigint,
        organization_id bigint,
        assistant_id bigint NOT NULL,
        agentic_workflow_id bigint NOT NULL,
        agentic_workflow_version_id bigint NOT NULL,
        baseline_assignment_id bigint,
        baseline_workflow_version_id bigint,
        assistant_surface character varying(255) NOT NULL,
        environment character varying(255) DEFAULT 'development'::character varying NOT NULL,
        rollout_scope character varying(255) DEFAULT 'default'::character varying NOT NULL,
        suite_ref character varying(255) NOT NULL,
        suite_version character varying(255) NOT NULL,
        runner character varying(255) NOT NULL,
        runner_version character varying(255) NOT NULL,
        status character varying(255) DEFAULT 'pending'::character varying NOT NULL,
        conclusion character varying(255) DEFAULT 'not_evaluated'::character varying NOT NULL,
        required_case_count integer DEFAULT 0 NOT NULL,
        optional_case_count integer DEFAULT 0 NOT NULL,
        passed_case_count integer DEFAULT 0 NOT NULL,
        failed_case_count integer DEFAULT 0 NOT NULL,
        blocked_case_count integer DEFAULT 0 NOT NULL,
        skipped_case_count integer DEFAULT 0 NOT NULL,
        graph_hash character varying(255),
        sidecar_hash character varying(255),
        compiled_hash character varying(255),
        schema_hash character varying(255),
        prompt_hash character varying(255),
        tool_grant_hash character varying(255),
        context_policy_hash character varying(255),
        eval_policy_hash character varying(255),
        started_at timestamp(0) without time zone,
        completed_at timestamp(0) without time zone,
        generated_by_id bigint,
        report_json jsonb DEFAULT '{}'::jsonb NOT NULL,
        report_hash character varying(255),
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflow_eval_runs_conclusion_check CHECK ((conclusion IN ('not_evaluated', 'passed', 'failed', 'blocked'))),
        CONSTRAINT agentic_workflow_eval_runs_environment_check CHECK ((environment IN ('development', 'staging', 'production'))),
        CONSTRAINT agentic_workflow_eval_runs_owner_scope_check CHECK (((((owner_scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((owner_scope_type)::text = 'organization'::text) AND (organization_id IS NOT NULL) AND (tenant_id IS NULL)))),
        CONSTRAINT agentic_workflow_eval_runs_owner_scope_type_check CHECK ((owner_scope_type IN ('tenant', 'organization'))),
        CONSTRAINT agentic_workflow_eval_runs_status_check CHECK ((status IN ('pending', 'running', 'completed', 'failed'))),
        CONSTRAINT agentic_workflow_eval_runs_surface_check CHECK ((assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_eval_runs_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_eval_runs_id_seq OWNED BY public.agentic_workflow_eval_runs.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflow_gate_decisions (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        owner_scope_type character varying(255) NOT NULL,
        tenant_id bigint,
        organization_id bigint,
        assistant_id bigint NOT NULL,
        agentic_workflow_id bigint NOT NULL,
        agentic_workflow_version_id bigint NOT NULL,
        agentic_workflow_eval_run_id bigint,
        baseline_assignment_id bigint,
        assistant_surface character varying(255) NOT NULL,
        environment character varying(255) DEFAULT 'development'::character varying NOT NULL,
        rollout_scope character varying(255) DEFAULT 'default'::character varying NOT NULL,
        gate_policy_ref character varying(255) NOT NULL,
        gate_mode character varying(255) NOT NULL,
        status character varying(255) DEFAULT 'evaluated'::character varying NOT NULL,
        decision character varying(255) NOT NULL,
        reason_codes character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
        stale boolean DEFAULT false NOT NULL,
        decided_at timestamp(0) without time zone NOT NULL,
        decided_by_id bigint,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflow_gate_decisions_decision_check CHECK ((decision IN ('passed', 'failed', 'missing_eval', 'stale_eval', 'blocked_by_kill_switch', 'disabled', 'rollback_allowed'))),
        CONSTRAINT agentic_workflow_gate_decisions_environment_check CHECK ((environment IN ('development', 'staging', 'production'))),
        CONSTRAINT agentic_workflow_gate_decisions_gate_mode_check CHECK ((gate_mode IN ('default_scope', 'metadata_only', 'disabled_by_kill_switch'))),
        CONSTRAINT agentic_workflow_gate_decisions_owner_scope_check CHECK (((((owner_scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((owner_scope_type)::text = 'organization'::text) AND (organization_id IS NOT NULL) AND (tenant_id IS NULL)))),
        CONSTRAINT agentic_workflow_gate_decisions_owner_scope_type_check CHECK ((owner_scope_type IN ('tenant', 'organization'))),
        CONSTRAINT agentic_workflow_gate_decisions_status_check CHECK ((status IN ('evaluated', 'blocked', 'superseded'))),
        CONSTRAINT agentic_workflow_gate_decisions_surface_check CHECK ((assistant_surface IN ('storefront', 'organization_catalog', 'tenant_admin', 'organization_admin', 'reporting')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_gate_decisions_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_gate_decisions_id_seq OWNED BY public.agentic_workflow_gate_decisions.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflow_versions (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        agentic_workflow_id bigint NOT NULL,
        version_number integer NOT NULL,
        version_label character varying(255),
        validation_status character varying(255) DEFAULT 'pending'::character varying NOT NULL,
        mermaid_source text NOT NULL,
        sidecar_json jsonb DEFAULT '{}'::jsonb NOT NULL,
        compiled_workflow_json jsonb DEFAULT '{}'::jsonb NOT NULL,
        validation_report_json jsonb DEFAULT '{}'::jsonb NOT NULL,
        source_manifest jsonb DEFAULT '{}'::jsonb NOT NULL,
        graph_hash character varying(255) NOT NULL,
        sidecar_hash character varying(255) NOT NULL,
        compiled_hash character varying(255) NOT NULL,
        hash_status character varying(255) DEFAULT 'placeholder'::character varying NOT NULL,
        schema_refs jsonb DEFAULT '{}'::jsonb NOT NULL,
        prompt_refs jsonb DEFAULT '{}'::jsonb NOT NULL,
        tool_grant_refs jsonb DEFAULT '{}'::jsonb NOT NULL,
        model_route_policy jsonb DEFAULT '{}'::jsonb NOT NULL,
        context_memory_policy jsonb DEFAULT '{}'::jsonb NOT NULL,
        retry_timeout_budget_policy jsonb DEFAULT '{}'::jsonb NOT NULL,
        approval_policy jsonb DEFAULT '{}'::jsonb NOT NULL,
        compiler_name character varying(255) NOT NULL,
        compiler_version character varying(255) NOT NULL,
        compiler_contract_version character varying(255) NOT NULL,
        created_by_id bigint,
        reviewed_by_id bigint,
        reviewed_at timestamp(0) without time zone,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflow_versions_hash_status_check CHECK ((hash_status IN ('placeholder', 'computed'))),
        CONSTRAINT agentic_workflow_versions_number_check CHECK ((version_number > 0)),
        CONSTRAINT agentic_workflow_versions_status_check CHECK ((validation_status IN ('pending', 'valid', 'invalid')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflow_versions_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflow_versions_id_seq OWNED BY public.agentic_workflow_versions.id;
    """)

    execute(~S"""
    CREATE TABLE public.agentic_workflows (
        id bigint NOT NULL,
        public_id character varying(255) NOT NULL,
        key character varying(255) NOT NULL,
        name character varying(255) NOT NULL,
        description text,
        owner_scope_type character varying(255) NOT NULL,
        tenant_id bigint,
        organization_id bigint,
        status character varying(255) DEFAULT 'active'::character varying NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT agentic_workflows_owner_scope_check CHECK (((((owner_scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((owner_scope_type)::text = 'organization'::text) AND (organization_id IS NOT NULL) AND (tenant_id IS NULL)))),
        CONSTRAINT agentic_workflows_owner_scope_type_check CHECK ((owner_scope_type IN ('tenant', 'organization'))),
        CONSTRAINT agentic_workflows_status_check CHECK ((status IN ('active', 'disabled', 'archived')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.agentic_workflows_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.agentic_workflows_id_seq OWNED BY public.agentic_workflows.id;
    """)

    execute(~S"""
    CREATE TABLE public.chat_turn_workflow_state_snapshots (
        id bigint NOT NULL,
        tenant_id bigint,
        chat_session_id bigint NOT NULL,
        chat_turn_id bigint NOT NULL,
        chat_turn_workflow_step_id bigint,
        llm_attempt_id bigint,
        phase character varying(255) NOT NULL,
        phase_index integer NOT NULL,
        state_version character varying(255) NOT NULL,
        state_hash character varying(255) NOT NULL,
        snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        expires_at timestamp(0) without time zone NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        scope_type character varying(255) DEFAULT 'tenant'::character varying NOT NULL,
        organization_id bigint,
        assistant_id bigint,
        CONSTRAINT chat_turn_workflow_state_snapshots_json_size_check CHECK (((pg_column_size(snapshot) <= 32768) AND (pg_column_size(metadata) <= 8192))),
        CONSTRAINT chat_turn_workflow_state_snapshots_owner_check CHECK (((((scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((scope_type)::text = 'organization'::text) AND (tenant_id IS NULL) AND (organization_id IS NOT NULL) AND (assistant_id IS NOT NULL)))),
        CONSTRAINT chat_turn_workflow_state_snapshots_phase_check CHECK ((phase IN ('planner', 'tool_orchestrator', 'final_answer'))),
        CONSTRAINT chat_turn_workflow_state_snapshots_phase_index_positive_check CHECK ((phase_index > 0)),
        CONSTRAINT chat_turn_workflow_state_snapshots_scope_type_check CHECK ((scope_type IN ('tenant', 'organization'))),
        CONSTRAINT chat_turn_workflow_state_snapshots_state_hash_check CHECK (((state_hash)::text ~ '^[a-f0-9]{64}$'::text)),
        CONSTRAINT chat_turn_workflow_state_snapshots_state_version_length_check CHECK (((length((state_version)::text) >= 1) AND (length((state_version)::text) <= 80)))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.chat_turn_workflow_state_snapshots_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.chat_turn_workflow_state_snapshots_id_seq OWNED BY public.chat_turn_workflow_state_snapshots.id;
    """)

    execute(~S"""
    CREATE TABLE public.chat_turn_workflow_steps (
        id bigint NOT NULL,
        tenant_id bigint,
        chat_turn_id bigint NOT NULL,
        llm_attempt_id bigint,
        step_index integer NOT NULL,
        stage character varying(255) NOT NULL,
        status character varying(255) DEFAULT 'started'::character varying NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        scope_type character varying(255) DEFAULT 'tenant'::character varying NOT NULL,
        organization_id bigint,
        assistant_id bigint,
        CONSTRAINT chat_turn_workflow_steps_owner_check CHECK (((((scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((scope_type)::text = 'organization'::text) AND (tenant_id IS NULL) AND (organization_id IS NOT NULL) AND (assistant_id IS NOT NULL)))),
        CONSTRAINT chat_turn_workflow_steps_scope_type_check CHECK ((scope_type IN ('tenant', 'organization'))),
        CONSTRAINT chat_turn_workflow_steps_stage_check CHECK ((stage IN ('compaction', 'planner', 'tool', 'answer', 'final_answer'))),
        CONSTRAINT chat_turn_workflow_steps_status_check CHECK ((status IN ('started', 'succeeded', 'failed', 'skipped'))),
        CONSTRAINT chat_turn_workflow_steps_step_index_positive_check CHECK ((step_index > 0))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.chat_turn_workflow_steps_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.chat_turn_workflow_steps_id_seq OWNED BY public.chat_turn_workflow_steps.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_attempt_context_manifests (
        id bigint NOT NULL,
        tenant_id bigint NOT NULL,
        chat_session_id bigint NOT NULL,
        llm_attempt_id bigint NOT NULL,
        workflow_phase character varying(255) NOT NULL,
        prompt_hash bytea NOT NULL,
        input_message_count integer NOT NULL,
        input_token_estimate integer NOT NULL,
        layers jsonb[] DEFAULT ARRAY[]::jsonb[] NOT NULL,
        source_tokens jsonb DEFAULT '{}'::jsonb NOT NULL,
        memory_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
        summary_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
        transcript_range jsonb DEFAULT '{}'::jsonb NOT NULL,
        recall jsonb DEFAULT '{}'::jsonb NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT llm_attempt_context_manifests_input_message_count_nonnegative_c CHECK ((input_message_count >= 0)),
        CONSTRAINT llm_attempt_context_manifests_input_token_estimate_nonnegative_ CHECK ((input_token_estimate >= 0))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_attempt_context_manifests_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_attempt_context_manifests_id_seq OWNED BY public.llm_attempt_context_manifests.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_attempt_io_audits (
        id bigint NOT NULL,
        tenant_id bigint NOT NULL,
        chat_session_id bigint NOT NULL,
        user_message_id bigint,
        llm_attempt_id bigint NOT NULL,
        workflow_phase character varying(255) NOT NULL,
        provider character varying(255) NOT NULL,
        model character varying(255) NOT NULL,
        attempt_status character varying(255) NOT NULL,
        request_json_redacted jsonb DEFAULT '{}'::jsonb NOT NULL,
        response_json_redacted jsonb DEFAULT '{}'::jsonb NOT NULL,
        error_json_redacted jsonb DEFAULT '{}'::jsonb NOT NULL,
        request_sha256 character varying(255),
        response_sha256 character varying(255),
        request_bytes integer,
        response_bytes integer,
        openrouter_provider_name character varying(255),
        openrouter_endpoint_id character varying(255),
        openrouter_model_permaslug character varying(255),
        openrouter_status integer,
        provider_generation_id character varying(255),
        provider_body_id character varying(255),
        provider_http_status integer,
        finish_reason character varying(255),
        contract_failure character varying(255),
        failure_category character varying(255),
        latency_ms integer,
        input_tokens integer,
        output_tokens integer,
        estimated_cost_micros integer,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        retention_policy character varying(255) DEFAULT 'seven_days'::character varying NOT NULL,
        expires_at timestamp(0) without time zone NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT llm_attempt_io_audits_request_bytes_check CHECK (((request_bytes IS NULL) OR (request_bytes >= 0))),
        CONSTRAINT llm_attempt_io_audits_response_bytes_check CHECK (((response_bytes IS NULL) OR (response_bytes >= 0))),
        CONSTRAINT llm_attempt_io_audits_token_cost_check CHECK ((((latency_ms IS NULL) OR (latency_ms >= 0)) AND ((input_tokens IS NULL) OR (input_tokens >= 0)) AND ((output_tokens IS NULL) OR (output_tokens >= 0)) AND ((estimated_cost_micros IS NULL) OR (estimated_cost_micros >= 0))))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_attempt_io_audits_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_attempt_io_audits_id_seq OWNED BY public.llm_attempt_io_audits.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_attempts (
        id bigint NOT NULL,
        tenant_id bigint,
        chat_session_id bigint NOT NULL,
        user_message_id bigint,
        assistant_message_id bigint,
        provider character varying(255) NOT NULL,
        model character varying(255) NOT NULL,
        status character varying(255) NOT NULL,
        attempt_number integer NOT NULL,
        input_hash bytea NOT NULL,
        input_message_count integer NOT NULL,
        latency_ms integer,
        input_tokens integer,
        output_tokens integer,
        estimated_cost_micros integer,
        error_type character varying(255),
        error_message character varying(255),
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        provider_actual_cost_micros integer,
        scope_type character varying(255) DEFAULT 'tenant'::character varying NOT NULL,
        organization_id bigint,
        assistant_id bigint,
        CONSTRAINT llm_attempts_attempt_number_positive_check CHECK ((attempt_number > 0)),
        CONSTRAINT llm_attempts_input_message_count_nonnegative_check CHECK ((input_message_count >= 0)),
        CONSTRAINT llm_attempts_owner_check CHECK (((((scope_type)::text = 'tenant'::text) AND (tenant_id IS NOT NULL) AND (organization_id IS NULL)) OR (((scope_type)::text = 'organization'::text) AND (tenant_id IS NULL) AND (organization_id IS NOT NULL) AND (assistant_id IS NOT NULL)))),
        CONSTRAINT llm_attempts_provider_actual_cost_nonnegative_check CHECK (((provider_actual_cost_micros IS NULL) OR (provider_actual_cost_micros >= 0))),
        CONSTRAINT llm_attempts_scope_type_check CHECK ((scope_type IN ('tenant', 'organization'))),
        CONSTRAINT llm_attempts_status_check CHECK ((status IN ('started', 'succeeded', 'failed', 'retrying')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_attempts_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_attempts_id_seq OWNED BY public.llm_attempts.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_provider_path_events (
        id bigint NOT NULL,
        tenant_id bigint NOT NULL,
        chat_session_id bigint NOT NULL,
        user_message_id bigint,
        llm_attempt_id bigint NOT NULL,
        source_index integer DEFAULT 0 NOT NULL,
        workflow_phase character varying(255) NOT NULL,
        provider character varying(255) NOT NULL,
        requested_model character varying(255) NOT NULL,
        response_model character varying(255),
        route_id character varying(255),
        route_candidate_id character varying(255),
        route_candidate_role character varying(255),
        provider_strategy character varying(255),
        openrouter_provider_name character varying(255),
        openrouter_endpoint_id character varying(255),
        openrouter_model_permaslug character varying(255),
        openrouter_status integer,
        attempt_status character varying(255) NOT NULL,
        path_status character varying(255) NOT NULL,
        failure_category character varying(255),
        error_type character varying(255),
        contract_failure character varying(255),
        latency_ms integer,
        input_tokens integer,
        output_tokens integer,
        estimated_cost_micros integer,
        request_flags jsonb DEFAULT '{}'::jsonb NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        expires_at timestamp(0) without time zone NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT llm_provider_path_events_attempt_status_check CHECK ((attempt_status IN ('succeeded', 'failed', 'retrying'))),
        CONSTRAINT llm_provider_path_events_path_status_check CHECK ((path_status IN ('succeeded', 'failed', 'unknown'))),
        CONSTRAINT llm_provider_path_events_source_index_check CHECK ((source_index >= 0)),
        CONSTRAINT llm_provider_path_events_tokens_nonnegative_check CHECK ((((latency_ms IS NULL) OR (latency_ms >= 0)) AND ((input_tokens IS NULL) OR (input_tokens >= 0)) AND ((output_tokens IS NULL) OR (output_tokens >= 0)) AND ((estimated_cost_micros IS NULL) OR (estimated_cost_micros >= 0))))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_provider_path_events_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_provider_path_events_id_seq OWNED BY public.llm_provider_path_events.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_structured_output_audits (
        id bigint NOT NULL,
        tenant_id bigint NOT NULL,
        chat_session_id bigint NOT NULL,
        llm_attempt_id bigint NOT NULL,
        workflow_phase character varying(255) NOT NULL,
        schema_name character varying(255),
        schema_sha256 character varying(255),
        output_sha256 character varying(255),
        output_redacted jsonb DEFAULT '{}'::jsonb NOT NULL,
        output_excerpt_redacted text,
        parse_status character varying(255) NOT NULL,
        contract_failure character varying(255),
        expires_at timestamp(0) without time zone NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT llm_structured_output_audits_output_excerpt_length_check CHECK (((output_excerpt_redacted IS NULL) OR (length(output_excerpt_redacted) <= 4000))),
        CONSTRAINT llm_structured_output_audits_parse_status_check CHECK ((parse_status IN ('valid', 'invalid_json', 'invalid_contract', 'missing'))),
        CONSTRAINT llm_structured_output_audits_phase_check CHECK ((workflow_phase IN ('planner', 'answer', 'final_answer', 'compaction')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_structured_output_audits_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_structured_output_audits_id_seq OWNED BY public.llm_structured_output_audits.id;
    """)

    execute(~S"""
    CREATE TABLE public.llm_tool_loop_audits (
        id bigint NOT NULL,
        tenant_id bigint NOT NULL,
        chat_session_id bigint NOT NULL,
        user_message_id bigint,
        llm_attempt_id bigint NOT NULL,
        workflow_phase character varying(255) NOT NULL,
        native_tool_round integer DEFAULT 0 NOT NULL,
        evidence_status character varying(255),
        tool_names character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
        summary_redacted jsonb DEFAULT '{}'::jsonb NOT NULL,
        conclusion_sha256 character varying(255),
        conclusion_redacted text,
        expires_at timestamp(0) without time zone NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT llm_tool_loop_audits_conclusion_length_check CHECK (((conclusion_redacted IS NULL) OR (length(conclusion_redacted) <= 1200))),
        CONSTRAINT llm_tool_loop_audits_phase_check CHECK ((workflow_phase IN ('tool_orchestrator', 'native_tool_loop'))),
        CONSTRAINT llm_tool_loop_audits_round_check CHECK ((native_tool_round >= 0))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.llm_tool_loop_audits_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.llm_tool_loop_audits_id_seq OWNED BY public.llm_tool_loop_audits.id;
    """)

    execute(~S"""
    CREATE TABLE public.open_router_model_validation_runs (
        id bigint NOT NULL,
        open_router_model_id bigint NOT NULL,
        chat_session_id bigint,
        attempt_number integer NOT NULL,
        status character varying(255) NOT NULL,
        step_summaries jsonb DEFAULT '{}'::jsonb NOT NULL,
        safe_failure_code character varying(255),
        safe_failure_message character varying(255),
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        started_at timestamp(0) without time zone NOT NULL,
        completed_at timestamp(0) without time zone,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT open_router_model_validation_runs_attempt_number_check CHECK ((attempt_number > 0)),
        CONSTRAINT open_router_model_validation_runs_status_check CHECK ((status IN ('validating', 'validated', 'validation_failed', 'discarded')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.open_router_model_validation_runs_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.open_router_model_validation_runs_id_seq OWNED BY public.open_router_model_validation_runs.id;
    """)

    execute(~S"""
    CREATE TABLE public.open_router_models (
        id bigint NOT NULL,
        model_id character varying(255) NOT NULL,
        label character varying(255),
        status character varying(255) DEFAULT 'pending_validation'::character varying NOT NULL,
        enabled boolean DEFAULT true NOT NULL,
        catalog_position integer NOT NULL,
        validation_attempt_count integer DEFAULT 0 NOT NULL,
        prompt_micros_per_million integer,
        completion_micros_per_million integer,
        currency character varying(255) DEFAULT 'USD'::character varying NOT NULL,
        context_length integer,
        max_completion_tokens integer,
        capabilities jsonb DEFAULT '{}'::jsonb NOT NULL,
        metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
        last_synced_at timestamp(0) without time zone,
        validated_at timestamp(0) without time zone,
        disabled_at timestamp(0) without time zone,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT open_router_models_attempt_count_check CHECK ((validation_attempt_count >= 0)),
        CONSTRAINT open_router_models_catalog_position_check CHECK ((catalog_position > 0)),
        CONSTRAINT open_router_models_pricing_check CHECK ((((prompt_micros_per_million IS NULL) OR (prompt_micros_per_million >= 0)) AND ((completion_micros_per_million IS NULL) OR (completion_micros_per_million >= 0)) AND ((context_length IS NULL) OR (context_length > 0)) AND ((max_completion_tokens IS NULL) OR (max_completion_tokens > 0)))),
        CONSTRAINT open_router_models_status_check CHECK ((status IN ('pending_validation', 'validating', 'validated', 'validation_failed', 'discarded', 'disabled')))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.open_router_models_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.open_router_models_id_seq OWNED BY public.open_router_models.id;
    """)

    execute(~S"""
    CREATE TABLE public.open_router_provider_endpoints (
        id bigint NOT NULL,
        open_router_model_id bigint NOT NULL,
        provider_slug character varying(255) NOT NULL,
        provider_tag character varying(255),
        provider_name character varying(255),
        endpoint_id character varying(255),
        status character varying(255),
        supported_parameters character varying(255)[] DEFAULT ARRAY[]::character varying[] NOT NULL,
        prompt_micros_per_million integer,
        completion_micros_per_million integer,
        context_length integer,
        max_completion_tokens integer,
        latency_p50_ms integer,
        latency_p90_ms integer,
        throughput_p50_tokens_per_second numeric(12,4),
        throughput_p90_tokens_per_second numeric(12,4),
        uptime_percent numeric(8,4),
        weighted_score numeric(8,4),
        eligible boolean DEFAULT false NOT NULL,
        eligibility_reason character varying(255),
        metadata_sha256 character varying(255),
        metadata_snapshot jsonb DEFAULT '{}'::jsonb NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL,
        updated_at timestamp(0) without time zone NOT NULL,
        CONSTRAINT open_router_provider_endpoints_metrics_check CHECK ((((latency_p50_ms IS NULL) OR (latency_p50_ms >= 0)) AND ((latency_p90_ms IS NULL) OR (latency_p90_ms >= 0)) AND ((throughput_p50_tokens_per_second IS NULL) OR (throughput_p50_tokens_per_second >= (0)::numeric)) AND ((throughput_p90_tokens_per_second IS NULL) OR (throughput_p90_tokens_per_second >= (0)::numeric)) AND ((uptime_percent IS NULL) OR (uptime_percent >= (0)::numeric)) AND ((uptime_percent IS NULL) OR (uptime_percent <= (100)::numeric)) AND ((weighted_score IS NULL) OR (weighted_score >= (0)::numeric)))),
        CONSTRAINT open_router_provider_endpoints_pricing_check CHECK ((((prompt_micros_per_million IS NULL) OR (prompt_micros_per_million >= 0)) AND ((completion_micros_per_million IS NULL) OR (completion_micros_per_million >= 0)) AND ((context_length IS NULL) OR (context_length > 0)) AND ((max_completion_tokens IS NULL) OR (max_completion_tokens > 0))))
    );
    """)

    execute(~S"""
    CREATE SEQUENCE public.open_router_provider_endpoints_id_seq
        START WITH 1
        INCREMENT BY 1
        NO MINVALUE
        NO MAXVALUE
        CACHE 1;
    """)

    execute(~S"""
    ALTER SEQUENCE public.open_router_provider_endpoints_id_seq OWNED BY public.open_router_provider_endpoints.id;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_activation_kill_switches_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_assignments_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_case_results ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_eval_case_results_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_eval_runs_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_gate_decisions_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_versions ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflow_versions_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflows ALTER COLUMN id SET DEFAULT nextval('public.agentic_workflows_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots ALTER COLUMN id SET DEFAULT nextval('public.chat_turn_workflow_state_snapshots_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps ALTER COLUMN id SET DEFAULT nextval('public.chat_turn_workflow_steps_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_context_manifests ALTER COLUMN id SET DEFAULT nextval('public.llm_attempt_context_manifests_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits ALTER COLUMN id SET DEFAULT nextval('public.llm_attempt_io_audits_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts ALTER COLUMN id SET DEFAULT nextval('public.llm_attempts_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events ALTER COLUMN id SET DEFAULT nextval('public.llm_provider_path_events_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_structured_output_audits ALTER COLUMN id SET DEFAULT nextval('public.llm_structured_output_audits_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits ALTER COLUMN id SET DEFAULT nextval('public.llm_tool_loop_audits_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_model_validation_runs ALTER COLUMN id SET DEFAULT nextval('public.open_router_model_validation_runs_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_models ALTER COLUMN id SET DEFAULT nextval('public.open_router_models_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_provider_endpoints ALTER COLUMN id SET DEFAULT nextval('public.open_router_provider_endpoints_id_seq'::regclass);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT agentic_workflow_activation_kill_switches_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_case_results
        ADD CONSTRAINT agentic_workflow_eval_case_results_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_versions
        ADD CONSTRAINT agentic_workflow_versions_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflows
        ADD CONSTRAINT agentic_workflows_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_context_manifests
        ADD CONSTRAINT llm_attempt_context_manifests_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits
        ADD CONSTRAINT llm_attempt_io_audits_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events
        ADD CONSTRAINT llm_provider_path_events_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_structured_output_audits
        ADD CONSTRAINT llm_structured_output_audits_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits
        ADD CONSTRAINT llm_tool_loop_audits_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_model_validation_runs
        ADD CONSTRAINT open_router_model_validation_runs_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_models
        ADD CONSTRAINT open_router_models_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_provider_endpoints
        ADD CONSTRAINT open_router_provider_endpoints_pkey PRIMARY KEY (id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_activated_by_id_index ON public.agentic_workflow_assignments USING btree (activated_by_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_assignments_active_organization_index ON public.agentic_workflow_assignments USING btree (organization_id, assistant_id, assistant_surface, environment, rollout_scope) WHERE (((owner_scope_type)::text = 'organization'::text) AND ((status)::text = 'active'::text));
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_assignments_active_tenant_index ON public.agentic_workflow_assignments USING btree (tenant_id, assistant_id, assistant_surface, environment, rollout_scope) WHERE (((owner_scope_type)::text = 'tenant'::text) AND ((status)::text = 'active'::text));
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_agentic_workflow_id_index ON public.agentic_workflow_assignments USING btree (agentic_workflow_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_agentic_workflow_version_id_index ON public.agentic_workflow_assignments USING btree (agentic_workflow_version_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_assistant_id_index ON public.agentic_workflow_assignments USING btree (assistant_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_organization_id_index ON public.agentic_workflow_assignments USING btree (organization_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_assignments_public_id_index ON public.agentic_workflow_assignments USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_replaced_by_assignment_id_index ON public.agentic_workflow_assignments USING btree (replaced_by_assignment_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_resolution_index ON public.agentic_workflow_assignments USING btree (owner_scope_type, assistant_id, assistant_surface, environment, rollout_scope);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_assignments_tenant_id_index ON public.agentic_workflow_assignments USING btree (tenant_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_eval_case_results_run_case_index ON public.agentic_workflow_eval_case_results USING btree (agentic_workflow_eval_run_id, case_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_case_results_status_index ON public.agentic_workflow_eval_case_results USING btree (status);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_agentic_workflow_id_index ON public.agentic_workflow_eval_runs USING btree (agentic_workflow_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_agentic_workflow_version_id_index ON public.agentic_workflow_eval_runs USING btree (agentic_workflow_version_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_assistant_id_index ON public.agentic_workflow_eval_runs USING btree (assistant_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_baseline_assignment_id_index ON public.agentic_workflow_eval_runs USING btree (baseline_assignment_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_baseline_workflow_version_id_index ON public.agentic_workflow_eval_runs USING btree (baseline_workflow_version_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_gate_lookup_index ON public.agentic_workflow_eval_runs USING btree (owner_scope_type, assistant_id, agentic_workflow_version_id, assistant_surface, environment, rollout_scope, suite_ref, status, conclusion);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_generated_by_id_index ON public.agentic_workflow_eval_runs USING btree (generated_by_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_organization_id_index ON public.agentic_workflow_eval_runs USING btree (organization_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_eval_runs_public_id_index ON public.agentic_workflow_eval_runs USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_eval_runs_tenant_id_index ON public.agentic_workflow_eval_runs USING btree (tenant_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_agentic_workflow_id_index ON public.agentic_workflow_gate_decisions USING btree (agentic_workflow_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_assistant_id_index ON public.agentic_workflow_gate_decisions USING btree (assistant_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_baseline_assignment_id_index ON public.agentic_workflow_gate_decisions USING btree (baseline_assignment_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_decided_by_id_index ON public.agentic_workflow_gate_decisions USING btree (decided_by_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_latest_index ON public.agentic_workflow_gate_decisions USING btree (owner_scope_type, assistant_id, agentic_workflow_version_id, assistant_surface, environment, rollout_scope, gate_policy_ref, decision, inserted_at);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_organization_id_index ON public.agentic_workflow_gate_decisions USING btree (organization_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_gate_decisions_public_id_index ON public.agentic_workflow_gate_decisions USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_gate_decisions_tenant_id_index ON public.agentic_workflow_gate_decisions USING btree (tenant_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_versions_created_by_id_index ON public.agentic_workflow_versions USING btree (created_by_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_versions_public_id_index ON public.agentic_workflow_versions USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_versions_reviewed_by_id_index ON public.agentic_workflow_versions USING btree (reviewed_by_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflow_versions_workflow_status_index ON public.agentic_workflow_versions USING btree (agentic_workflow_id, validation_status);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflow_versions_workflow_version_number_index ON public.agentic_workflow_versions USING btree (agentic_workflow_id, version_number);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflows_organization_id_index ON public.agentic_workflows USING btree (organization_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflows_owner_scope_type_status_index ON public.agentic_workflows USING btree (owner_scope_type, status);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflows_public_id_index ON public.agentic_workflows USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX agentic_workflows_tenant_id_index ON public.agentic_workflows USING btree (tenant_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflows_unique_organization_key_index ON public.agentic_workflows USING btree (organization_id, key) WHERE ((owner_scope_type)::text = 'organization'::text);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX agentic_workflows_unique_tenant_key_index ON public.agentic_workflows USING btree (tenant_id, key) WHERE ((owner_scope_type)::text = 'tenant'::text);
    """)

    execute(~S"""
    CREATE INDEX aw_eval_case_results_eval_run_id_index ON public.agentic_workflow_eval_case_results USING btree (agentic_workflow_eval_run_id);
    """)

    execute(~S"""
    CREATE INDEX aw_gate_decisions_eval_run_id_index ON public.agentic_workflow_gate_decisions USING btree (agentic_workflow_eval_run_id);
    """)

    execute(~S"""
    CREATE INDEX aw_gate_decisions_workflow_version_id_index ON public.agentic_workflow_gate_decisions USING btree (agentic_workflow_version_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX aw_kill_switches_active_org_index ON public.agentic_workflow_activation_kill_switches USING btree (organization_id, assistant_id, assistant_surface, environment, rollout_scope) WHERE (((status)::text = 'active'::text) AND (organization_id IS NOT NULL));
    """)

    execute(~S"""
    CREATE UNIQUE INDEX aw_kill_switches_active_tenant_index ON public.agentic_workflow_activation_kill_switches USING btree (tenant_id, assistant_id, assistant_surface, environment, rollout_scope) WHERE (((status)::text = 'active'::text) AND (tenant_id IS NOT NULL));
    """)

    execute(~S"""
    CREATE INDEX aw_kill_switches_assistant_id_index ON public.agentic_workflow_activation_kill_switches USING btree (assistant_id);
    """)

    execute(~S"""
    CREATE INDEX aw_kill_switches_cleared_by_id_index ON public.agentic_workflow_activation_kill_switches USING btree (cleared_by_id);
    """)

    execute(~S"""
    CREATE INDEX aw_kill_switches_org_id_index ON public.agentic_workflow_activation_kill_switches USING btree (organization_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX aw_kill_switches_public_id_index ON public.agentic_workflow_activation_kill_switches USING btree (public_id);
    """)

    execute(~S"""
    CREATE INDEX aw_kill_switches_set_by_id_index ON public.agentic_workflow_activation_kill_switches USING btree (set_by_id);
    """)

    execute(~S"""
    CREATE INDEX aw_kill_switches_tenant_id_index ON public.agentic_workflow_activation_kill_switches USING btree (tenant_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_expires_at_index ON public.chat_turn_workflow_state_snapshots USING btree (expires_at);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_organization_attempt_index ON public.chat_turn_workflow_state_snapshots USING btree (organization_id, llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_organization_turn_index ON public.chat_turn_workflow_state_snapshots USING btree (organization_id, chat_turn_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_scope_assistant_index ON public.chat_turn_workflow_state_snapshots USING btree (scope_type, assistant_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_tenant_attempt_index ON public.chat_turn_workflow_state_snapshots USING btree (tenant_id, llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_tenant_session_turn_index ON public.chat_turn_workflow_state_snapshots USING btree (tenant_id, chat_session_id, chat_turn_id, phase_index);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_state_snapshots_tenant_step_index ON public.chat_turn_workflow_state_snapshots USING btree (tenant_id, chat_turn_workflow_step_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_steps_organization_id_chat_turn_id_index ON public.chat_turn_workflow_steps USING btree (organization_id, chat_turn_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_steps_organization_id_stage_index ON public.chat_turn_workflow_steps USING btree (organization_id, stage);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_steps_scope_type_assistant_id_index ON public.chat_turn_workflow_steps USING btree (scope_type, assistant_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_steps_tenant_id_chat_turn_id_index ON public.chat_turn_workflow_steps USING btree (tenant_id, chat_turn_id);
    """)

    execute(~S"""
    CREATE INDEX chat_turn_workflow_steps_tenant_id_stage_index ON public.chat_turn_workflow_steps USING btree (tenant_id, stage);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX chat_turn_workflow_steps_turn_step_index ON public.chat_turn_workflow_steps USING btree (chat_turn_id, step_index);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX llm_attempt_context_manifests_attempt_index ON public.llm_attempt_context_manifests USING btree (llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempt_context_manifests_tenant_id_chat_session_id_index ON public.llm_attempt_context_manifests USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX llm_attempt_io_audits_attempt_index ON public.llm_attempt_io_audits USING btree (llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempt_io_audits_expires_at_index ON public.llm_attempt_io_audits USING btree (expires_at);
    """)

    execute(~S"""
    CREATE INDEX llm_attempt_io_audits_tenant_openrouter_failure_index ON public.llm_attempt_io_audits USING btree (tenant_id, openrouter_provider_name, failure_category);
    """)

    execute(~S"""
    CREATE INDEX llm_attempt_io_audits_tenant_provider_status_index ON public.llm_attempt_io_audits USING btree (tenant_id, provider, model, attempt_status);
    """)

    execute(~S"""
    CREATE INDEX llm_attempt_io_audits_tenant_session_index ON public.llm_attempt_io_audits USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_inserted_at_index ON public.llm_attempts USING btree (inserted_at);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_organization_id_chat_session_id_index ON public.llm_attempts USING btree (organization_id, chat_session_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_organization_id_status_index ON public.llm_attempts USING btree (organization_id, status);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_scope_type_assistant_id_index ON public.llm_attempts USING btree (scope_type, assistant_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_tenant_id_chat_session_id_index ON public.llm_attempts USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_tenant_id_status_index ON public.llm_attempts USING btree (tenant_id, status);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_tenant_id_user_message_id_index ON public.llm_attempts USING btree (tenant_id, user_message_id);
    """)

    execute(~S"""
    CREATE INDEX llm_attempts_tenant_inserted_at_index ON public.llm_attempts USING btree (tenant_id, inserted_at);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX llm_provider_path_events_attempt_source_index ON public.llm_provider_path_events USING btree (llm_attempt_id, source_index);
    """)

    execute(~S"""
    CREATE INDEX llm_provider_path_events_expires_at_index ON public.llm_provider_path_events USING btree (expires_at);
    """)

    execute(~S"""
    CREATE INDEX llm_provider_path_events_tenant_or_provider_status_index ON public.llm_provider_path_events USING btree (tenant_id, openrouter_provider_name, path_status, inserted_at);
    """)

    execute(~S"""
    CREATE INDEX llm_provider_path_events_tenant_provider_model_status_index ON public.llm_provider_path_events USING btree (tenant_id, provider, requested_model, attempt_status, inserted_at);
    """)

    execute(~S"""
    CREATE INDEX llm_provider_path_events_tenant_session_index ON public.llm_provider_path_events USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE INDEX llm_structured_output_audits_expires_at_index ON public.llm_structured_output_audits USING btree (expires_at);
    """)

    execute(~S"""
    CREATE INDEX llm_structured_output_audits_tenant_attempt_index ON public.llm_structured_output_audits USING btree (tenant_id, llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX llm_structured_output_audits_tenant_session_index ON public.llm_structured_output_audits USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE INDEX llm_tool_loop_audits_expires_at_index ON public.llm_tool_loop_audits USING btree (expires_at);
    """)

    execute(~S"""
    CREATE INDEX llm_tool_loop_audits_tenant_attempt_index ON public.llm_tool_loop_audits USING btree (tenant_id, llm_attempt_id);
    """)

    execute(~S"""
    CREATE INDEX llm_tool_loop_audits_tenant_session_index ON public.llm_tool_loop_audits USING btree (tenant_id, chat_session_id);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX open_router_model_validation_runs_model_attempt_index ON public.open_router_model_validation_runs USING btree (open_router_model_id, attempt_number);
    """)

    execute(~S"""
    CREATE INDEX open_router_model_validation_runs_status_started_at_index ON public.open_router_model_validation_runs USING btree (status, started_at);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX open_router_models_model_id_index ON public.open_router_models USING btree (model_id);
    """)

    execute(~S"""
    CREATE INDEX open_router_models_status_enabled_position_index ON public.open_router_models USING btree (status, enabled, catalog_position);
    """)

    execute(~S"""
    CREATE INDEX open_router_provider_endpoints_model_eligible_index ON public.open_router_provider_endpoints USING btree (open_router_model_id, eligible);
    """)

    execute(~S"""
    CREATE UNIQUE INDEX open_router_provider_endpoints_model_provider_index ON public.open_router_provider_endpoints USING btree (open_router_model_id, provider_slug);
    """)

    execute(~S"""
    CREATE INDEX open_router_provider_endpoints_provider_slug_index ON public.open_router_provider_endpoints USING btree (provider_slug);
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_activated_by_id_fkey FOREIGN KEY (activated_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_agentic_workflow_id_fkey FOREIGN KEY (agentic_workflow_id) REFERENCES public.agentic_workflows(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_agentic_workflow_version_id_fkey FOREIGN KEY (agentic_workflow_version_id) REFERENCES public.agentic_workflow_versions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_replaced_by_assignment_id_fkey FOREIGN KEY (replaced_by_assignment_id) REFERENCES public.agentic_workflow_assignments(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_assignments
        ADD CONSTRAINT agentic_workflow_assignments_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_agentic_workflow_id_fkey FOREIGN KEY (agentic_workflow_id) REFERENCES public.agentic_workflows(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_agentic_workflow_version_id_fkey FOREIGN KEY (agentic_workflow_version_id) REFERENCES public.agentic_workflow_versions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_baseline_assignment_id_fkey FOREIGN KEY (baseline_assignment_id) REFERENCES public.agentic_workflow_assignments(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_baseline_workflow_version_id_fkey FOREIGN KEY (baseline_workflow_version_id) REFERENCES public.agentic_workflow_versions(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_generated_by_id_fkey FOREIGN KEY (generated_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_runs
        ADD CONSTRAINT agentic_workflow_eval_runs_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_agentic_workflow_id_fkey FOREIGN KEY (agentic_workflow_id) REFERENCES public.agentic_workflows(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_baseline_assignment_id_fkey FOREIGN KEY (baseline_assignment_id) REFERENCES public.agentic_workflow_assignments(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_decided_by_id_fkey FOREIGN KEY (decided_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT agentic_workflow_gate_decisions_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_versions
        ADD CONSTRAINT agentic_workflow_versions_agentic_workflow_id_fkey FOREIGN KEY (agentic_workflow_id) REFERENCES public.agentic_workflows(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_versions
        ADD CONSTRAINT agentic_workflow_versions_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_versions
        ADD CONSTRAINT agentic_workflow_versions_reviewed_by_id_fkey FOREIGN KEY (reviewed_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflows
        ADD CONSTRAINT agentic_workflows_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflows
        ADD CONSTRAINT agentic_workflows_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_eval_case_results
        ADD CONSTRAINT aw_eval_case_results_eval_run_id_fkey FOREIGN KEY (agentic_workflow_eval_run_id) REFERENCES public.agentic_workflow_eval_runs(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT aw_gate_decisions_eval_run_id_fkey FOREIGN KEY (agentic_workflow_eval_run_id) REFERENCES public.agentic_workflow_eval_runs(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_gate_decisions
        ADD CONSTRAINT aw_gate_decisions_workflow_version_id_fkey FOREIGN KEY (agentic_workflow_version_id) REFERENCES public.agentic_workflow_versions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT aw_kill_switches_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT aw_kill_switches_cleared_by_id_fkey FOREIGN KEY (cleared_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT aw_kill_switches_org_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT aw_kill_switches_set_by_id_fkey FOREIGN KEY (set_by_id) REFERENCES public.accounts_users(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.agentic_workflow_activation_kill_switches
        ADD CONSTRAINT aw_kill_switches_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_chat_turn_id_fkey FOREIGN KEY (chat_turn_id) REFERENCES public.chat_turns(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_chat_turn_workflow_step_id_f FOREIGN KEY (chat_turn_workflow_step_id) REFERENCES public.chat_turn_workflow_steps(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_state_snapshots
        ADD CONSTRAINT chat_turn_workflow_state_snapshots_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_chat_turn_id_fkey FOREIGN KEY (chat_turn_id) REFERENCES public.chat_turns(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.chat_turn_workflow_steps
        ADD CONSTRAINT chat_turn_workflow_steps_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_context_manifests
        ADD CONSTRAINT llm_attempt_context_manifests_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_context_manifests
        ADD CONSTRAINT llm_attempt_context_manifests_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_context_manifests
        ADD CONSTRAINT llm_attempt_context_manifests_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits
        ADD CONSTRAINT llm_attempt_io_audits_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits
        ADD CONSTRAINT llm_attempt_io_audits_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits
        ADD CONSTRAINT llm_attempt_io_audits_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempt_io_audits
        ADD CONSTRAINT llm_attempt_io_audits_user_message_id_fkey FOREIGN KEY (user_message_id) REFERENCES public.chat_messages(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_assistant_id_fkey FOREIGN KEY (assistant_id) REFERENCES public.agentic_assistants(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_assistant_message_id_fkey FOREIGN KEY (assistant_message_id) REFERENCES public.chat_messages(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_attempts
        ADD CONSTRAINT llm_attempts_user_message_id_fkey FOREIGN KEY (user_message_id) REFERENCES public.chat_messages(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events
        ADD CONSTRAINT llm_provider_path_events_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events
        ADD CONSTRAINT llm_provider_path_events_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events
        ADD CONSTRAINT llm_provider_path_events_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_provider_path_events
        ADD CONSTRAINT llm_provider_path_events_user_message_id_fkey FOREIGN KEY (user_message_id) REFERENCES public.chat_messages(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_structured_output_audits
        ADD CONSTRAINT llm_structured_output_audits_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_structured_output_audits
        ADD CONSTRAINT llm_structured_output_audits_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_structured_output_audits
        ADD CONSTRAINT llm_structured_output_audits_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits
        ADD CONSTRAINT llm_tool_loop_audits_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits
        ADD CONSTRAINT llm_tool_loop_audits_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits
        ADD CONSTRAINT llm_tool_loop_audits_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.llm_tool_loop_audits
        ADD CONSTRAINT llm_tool_loop_audits_user_message_id_fkey FOREIGN KEY (user_message_id) REFERENCES public.chat_messages(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_model_validation_runs
        ADD CONSTRAINT open_router_model_validation_runs_chat_session_id_fkey FOREIGN KEY (chat_session_id) REFERENCES public.chat_sessions(id) ON DELETE SET NULL;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_model_validation_runs
        ADD CONSTRAINT open_router_model_validation_runs_open_router_model_id_fkey FOREIGN KEY (open_router_model_id) REFERENCES public.open_router_models(id) ON DELETE CASCADE;
    """)

    execute(~S"""
    ALTER TABLE ONLY public.open_router_provider_endpoints
        ADD CONSTRAINT open_router_provider_endpoints_open_router_model_id_fkey FOREIGN KEY (open_router_model_id) REFERENCES public.open_router_models(id) ON DELETE CASCADE;
    """)

    execute("ALTER TABLE public.agent_memory_context_manifests ADD COLUMN llm_attempt_id bigint")

    execute(
      "ALTER TABLE public.agent_memory_context_manifests ADD CONSTRAINT agent_memory_context_manifests_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE SET NULL"
    )

    execute("ALTER TABLE public.agent_memory_reasoning_attempts ADD COLUMN llm_attempt_id bigint")

    execute(
      "ALTER TABLE public.agent_memory_reasoning_attempts ADD CONSTRAINT agent_memory_reasoning_attempts_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE SET NULL"
    )

    execute("ALTER TABLE public.rag_retrieval_traces ADD COLUMN llm_attempt_id bigint")

    execute(
      "ALTER TABLE public.rag_retrieval_traces ADD CONSTRAINT rag_retrieval_traces_llm_attempt_id_fkey FOREIGN KEY (llm_attempt_id) REFERENCES public.llm_attempts(id) ON DELETE SET NULL"
    )
  end
end
