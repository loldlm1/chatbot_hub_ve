defmodule AgenticAssistantPlatformVe.AgenticWorkflows do
  import Ecto.Query

  alias Ecto.Multi
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Comparison
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalCaseResult
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateEvaluator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitch
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitchPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Projection, as: EvalProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RollbackPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RolloutGate
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Runner, as: EvalRunner
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.ObservationProjection
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.RollbackTrigger
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Simulation
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.VersionDiff
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @default_list_limit 100
  @max_list_limit 500
  @tenant_surface "storefront"
  @tenant_role "tenant_ecommerce"
  @organization_surface "organization_catalog"
  @organization_role "organization_catalog"
  @default_eval_suite_ref "workflow_eval.planned_tool_answer.required_v1"
  @default_eval_suite_version "required_v1"
  @default_eval_runner "deterministic_shadow"
  @default_eval_runner_version "phase_66"
  @default_gate_policy_ref "workflow_eval.required_activation_gate.phase_66_v1"
  @phase68_observation_environment "staging"
  @phase68_observation_rollout_scope "assignment_canary"
  @phase68_canary_observation_action "runtime.agentic_workflow.canary_observation"
  @phase68_rollback_review_action "runtime.agentic_workflow.rollback_trigger_review"

  def create_workflow(owner_scope, attrs) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      attrs =
        attrs
        |> attrs_map()
        |> Map.merge(owner_attrs)

      %Workflow{}
      |> Workflow.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  def list_workflows(owner_scope, opts \\ []) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      Workflow
      |> scope_query(owner_attrs)
      |> filter_workflows(opts)
      |> order_by([workflow], asc: workflow.name, asc: workflow.id)
      |> limit(^bounded_limit(opts))
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def get_workflow(owner_scope, public_id) when is_binary(public_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      Workflow
      |> scope_query(owner_attrs)
      |> where([workflow], workflow.public_id == ^public_id)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def get_workflow(_owner_scope, _public_id), do: nil

  def update_workflow(owner_scope, %Workflow{} = workflow, attrs) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      workflow
      |> Workflow.update_changeset(attrs_map(attrs))
      |> Repo.update()
    end
  end

  def create_version(owner_scope, %Workflow{} = workflow, attrs) do
    attrs = attrs_map(attrs)

    multi =
      Multi.new()
      |> Multi.run(:owner, fn _repo, _changes -> owner_attrs(owner_scope) end)
      |> Multi.run(:workflow, fn repo, %{owner: owner_attrs} ->
        with %Workflow{} = locked_workflow <- lock_workflow(repo, workflow.id),
             :ok <- ensure_workflow_owner(owner_attrs, locked_workflow) do
          {:ok, locked_workflow}
        else
          nil -> {:error, :not_found}
          {:error, _reason} = error -> error
        end
      end)
      |> Multi.run(:version_number, fn repo, %{workflow: workflow} ->
        {:ok, next_version_number(repo, workflow)}
      end)
      |> Multi.run(:version, fn repo, %{workflow: workflow, version_number: version_number} ->
        attrs =
          attrs
          |> Map.delete(:version_number)
          |> Map.delete("version_number")
          |> Map.put(:agentic_workflow_id, workflow.id)
          |> Map.put(:version_number, version_number)

        %WorkflowVersion{}
        |> WorkflowVersion.create_changeset(attrs)
        |> repo.insert()
      end)

    case Repo.transaction(multi) do
      {:ok, %{version: version}} -> {:ok, version}
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  def validate_and_create_version(owner_scope, %Workflow{} = workflow, attrs) do
    attrs = attrs_map(attrs)

    validation_result =
      SourceBundleValidator.validate_result(source_bundle_attrs(workflow, attrs))

    persist_invalid? = truthy?(option(attrs, :persist_invalid, false))

    version_attrs =
      attrs
      |> Map.drop([:persist_invalid, "persist_invalid"])
      |> put_default_version_attrs(workflow, validation_result)
      |> Map.put(:validation_status, if(validation_result.valid?, do: "valid", else: "invalid"))
      |> Map.put(:validation_report_json, validation_result.report)
      |> Map.put(:schema_refs, validation_result.schema_refs)
      |> Map.put(:tool_grant_refs, validation_result.tool_grant_refs)
      |> Map.put(:context_memory_policy, validation_result.context_memory_policy)
      |> Map.put(:approval_policy, validation_result.approval_policy)

    if validation_result.valid? or persist_invalid? do
      create_version(owner_scope, workflow, version_attrs)
    else
      {:error, validation_result.report}
    end
  end

  def validate_source_bundle_preview(%Workflow{} = workflow, attrs, opts \\ []) do
    attrs = attrs_map(attrs)

    workflow
    |> source_bundle_attrs(attrs)
    |> SourceBundleValidator.validate_result(opts)
    |> safe_validation_preview()
  end

  def list_versions(owner_scope, %Workflow{} = workflow, opts \\ []) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      WorkflowVersion
      |> where([version], version.agentic_workflow_id == ^workflow.id)
      |> filter_versions(opts)
      |> order_by([version], desc: version.version_number, desc: version.id)
      |> limit(^bounded_limit(opts))
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def get_version(owner_scope, %Workflow{} = workflow, public_id) when is_binary(public_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow) do
      WorkflowVersion
      |> where([version], version.agentic_workflow_id == ^workflow.id)
      |> where([version], version.public_id == ^public_id)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def get_version(_owner_scope, %Workflow{}, _public_id), do: nil

  def diff_versions(owner_scope, %Workflow{} = workflow, base_public_id, compare_public_id)
      when is_binary(base_public_id) and is_binary(compare_public_id) do
    with %WorkflowVersion{} = base_version <-
           get_version(owner_scope, workflow, base_public_id),
         %WorkflowVersion{} = compare_version <-
           get_version(owner_scope, workflow, compare_public_id) do
      VersionDiff.compare_versions(base_version, compare_version)
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def diff_versions(_owner_scope, %Workflow{}, _base_public_id, _compare_public_id),
    do: {:error, :not_found}

  def list_simulation_scenarios(owner_scope, workflow, opts \\ [])

  def list_simulation_scenarios(owner_scope, %Workflow{} = workflow, opts) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow) do
      Simulation.list_scenarios(workflow, opts)
    else
      {:error, _reason} -> []
    end
  end

  def list_simulation_scenarios(_owner_scope, _workflow, _opts), do: []

  def simulate_version(owner_scope, workflow, version, scenario_id, opts \\ [])

  def simulate_version(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        scenario_id,
        opts
      )
      when is_binary(scenario_id) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.simulate(workflow, version, scenario_id, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def simulate_version(_owner_scope, _workflow, _version, _scenario_id, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def replay_simulation_trace(owner_scope, workflow, version, metadata, opts \\ [])

  def replay_simulation_trace(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        metadata,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.replay(workflow, version, metadata, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def replay_simulation_trace(_owner_scope, _workflow, _version, _metadata, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def latest_trace_replay_metadata(owner_scope, workflow, version, opts \\ [])

  def latest_trace_replay_metadata(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version) do
      Simulation.historical_metadata(workflow, version, opts)
    else
      {:error, reason} -> {:error, Simulation.safe_error(reason)}
    end
  end

  def latest_trace_replay_metadata(_owner_scope, _workflow, _version, _opts),
    do: {:error, Simulation.safe_error(:not_found)}

  def eval_suites_for_version(owner_scope, workflow, version, opts \\ [])

  def eval_suites_for_version(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version) do
      SuiteRegistry.summaries(opts)
    else
      {:error, _reason} -> []
    end
  end

  def eval_suites_for_version(_owner_scope, _workflow, _version, _opts), do: []

  def run_eval_suite(owner_scope, workflow, version, suite_ref, opts \\ [])

  def run_eval_suite(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        suite_ref,
        opts
      )
      when is_binary(suite_ref) do
    attrs = attrs_map(opts)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         surface = eval_surface(owner_attrs, attrs),
         environment = eval_environment(attrs),
         rollout_scope = eval_rollout_scope(attrs),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, eval_result} <-
           EvalRunner.run(workflow, version, suite_ref, %{
             owner_attrs: owner_attrs,
             assistant_id: assistant.id,
             assistant_surface: surface,
             environment: environment,
             rollout_scope: rollout_scope,
             generated_by_id: option(attrs, :generated_by_id, nil),
             allowed_tenant_count: option(attrs, :allowed_tenant_count, nil),
             terminal_decision_required: option(attrs, :terminal_decision_required, nil),
             final_answer_validation_status: option(attrs, :final_answer_validation_status, nil),
             allow_live_provider?: option(attrs, :allow_live_provider?, false),
             case_runner: option(attrs, :case_runner, nil),
             llm_opts: option(attrs, :llm_opts, []),
             max_cases: option(attrs, :max_cases, nil)
           }),
         {:ok, eval_run} <-
           create_eval_run(owner_scope, workflow, version, eval_result.eval_run_attrs),
         {:ok, _case_results} <-
           create_eval_case_results(owner_scope, eval_run, eval_result.case_result_attrs) do
      {:ok, Repo.preload(eval_run, :case_results)}
    end
  end

  def run_eval_suite(_owner_scope, _workflow, _version, _suite_ref, _opts),
    do: {:error, :not_found}

  def create_eval_run(owner_scope, workflow, version, attrs \\ [])

  def create_eval_run(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        attrs
      ) do
    attrs = attrs_map(attrs)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         surface = eval_surface(owner_attrs, attrs),
         environment = eval_environment(attrs),
         rollout_scope = eval_rollout_scope(attrs),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, baseline_assignment} <- fetch_optional_baseline_assignment(owner_attrs, attrs) do
      eval_attrs =
        owner_attrs
        |> Map.merge(%{
          assistant_id: assistant.id,
          agentic_workflow_id: workflow.id,
          agentic_workflow_version_id: version.id,
          baseline_assignment_id: maybe_id(baseline_assignment),
          baseline_workflow_version_id: baseline_workflow_version_id(baseline_assignment, attrs),
          assistant_surface: surface,
          environment: environment,
          rollout_scope: rollout_scope,
          suite_ref: normalize_string(option(attrs, :suite_ref, @default_eval_suite_ref)),
          suite_version:
            normalize_string(option(attrs, :suite_version, @default_eval_suite_version)),
          runner: normalize_string(option(attrs, :runner, @default_eval_runner)),
          runner_version:
            normalize_string(option(attrs, :runner_version, @default_eval_runner_version)),
          status: normalize_string(option(attrs, :status, "completed")),
          conclusion: normalize_string(option(attrs, :conclusion, "passed")),
          required_case_count: option(attrs, :required_case_count, 0),
          optional_case_count: option(attrs, :optional_case_count, 0),
          passed_case_count: option(attrs, :passed_case_count, 0),
          failed_case_count: option(attrs, :failed_case_count, 0),
          blocked_case_count: option(attrs, :blocked_case_count, 0),
          skipped_case_count: option(attrs, :skipped_case_count, 0),
          graph_hash: option(attrs, :graph_hash, version.graph_hash),
          sidecar_hash: option(attrs, :sidecar_hash, version.sidecar_hash),
          compiled_hash: option(attrs, :compiled_hash, version.compiled_hash),
          schema_hash: option(attrs, :schema_hash, nil),
          prompt_hash: option(attrs, :prompt_hash, nil),
          tool_grant_hash: option(attrs, :tool_grant_hash, nil),
          context_policy_hash: option(attrs, :context_policy_hash, nil),
          eval_policy_hash: option(attrs, :eval_policy_hash, nil),
          started_at: option(attrs, :started_at, nil),
          completed_at: option(attrs, :completed_at, nil),
          generated_by_id: option(attrs, :generated_by_id, nil),
          report_json: option(attrs, :report_json, %{}),
          report_hash: option(attrs, :report_hash, nil),
          metadata: option(attrs, :metadata, %{})
        })

      %EvalRun{}
      |> EvalRun.create_changeset(eval_attrs)
      |> Repo.insert()
    end
  end

  def create_eval_run(_owner_scope, _workflow, _version, _attrs), do: {:error, :not_found}

  def create_eval_case_result(owner_scope, eval_run, attrs \\ [])

  def create_eval_case_result(owner_scope, %EvalRun{} = eval_run, attrs) do
    attrs = attrs_map(attrs)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_eval_run_owner(owner_attrs, eval_run) do
      attrs =
        attrs
        |> Map.put(:agentic_workflow_eval_run_id, eval_run.id)

      %EvalCaseResult{}
      |> EvalCaseResult.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  def create_eval_case_result(_owner_scope, _eval_run, _attrs), do: {:error, :not_found}

  defp create_eval_case_results(owner_scope, %EvalRun{} = eval_run, case_result_attrs) do
    case_result_attrs
    |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, case_results} ->
      case create_eval_case_result(owner_scope, eval_run, attrs) do
        {:ok, case_result} -> {:cont, {:ok, [case_result | case_results]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, case_results} -> {:ok, Enum.reverse(case_results)}
      {:error, _reason} = error -> error
    end
  end

  def create_gate_decision(owner_scope, workflow, version, attrs \\ [])

  def create_gate_decision(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        attrs
      ) do
    attrs = attrs_map(attrs)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         surface = eval_surface(owner_attrs, attrs),
         environment = eval_environment(attrs),
         rollout_scope = eval_rollout_scope(attrs),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, eval_run} <- fetch_optional_eval_run(owner_attrs, workflow, version, attrs),
         {:ok, baseline_assignment} <- fetch_optional_baseline_assignment(owner_attrs, attrs) do
      gate_attrs =
        owner_attrs
        |> Map.merge(%{
          assistant_id: assistant.id,
          agentic_workflow_id: workflow.id,
          agentic_workflow_version_id: version.id,
          agentic_workflow_eval_run_id: maybe_id(eval_run),
          baseline_assignment_id: maybe_id(baseline_assignment),
          assistant_surface: surface,
          environment: environment,
          rollout_scope: rollout_scope,
          gate_policy_ref:
            normalize_string(option(attrs, :gate_policy_ref, @default_gate_policy_ref)),
          gate_mode: normalize_string(option(attrs, :gate_mode, "default_scope")),
          status: normalize_string(option(attrs, :status, "evaluated")),
          decision: normalize_string(option(attrs, :decision, "missing_eval")),
          reason_codes: option(attrs, :reason_codes, []),
          stale: option(attrs, :stale, false),
          decided_at: option(attrs, :decided_at, nil),
          decided_by_id: option(attrs, :decided_by_id, nil),
          metadata: option(attrs, :metadata, %{})
        })

      %GateDecision{}
      |> GateDecision.create_changeset(gate_attrs)
      |> Repo.insert()
    end
  end

  def create_gate_decision(_owner_scope, _workflow, _version, _attrs), do: {:error, :not_found}

  def list_eval_runs(owner_scope, workflow, version, opts \\ [])

  def list_eval_runs(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      EvalRun
      |> scope_query(owner_attrs)
      |> where([run], run.agentic_workflow_id == ^workflow.id)
      |> where([run], run.agentic_workflow_version_id == ^version.id)
      |> filter_eval_runs(opts)
      |> order_by([run], desc: run.inserted_at, desc: run.id)
      |> limit(^bounded_limit(opts))
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def list_eval_runs(_owner_scope, _workflow, _version, _opts), do: []

  def latest_eval_run(owner_scope, workflow, version, opts \\ [])

  def latest_eval_run(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    opts = opts_list(opts) ++ [limit: 1]

    owner_scope
    |> list_eval_runs(workflow, version, opts)
    |> List.first()
  end

  def latest_eval_run(_owner_scope, _workflow, _version, _opts), do: nil

  def evaluate_activation_gate(runtime_scope, version, surface, opts \\ [])

  def evaluate_activation_gate(
        %RuntimeScope{} = runtime_scope,
        %WorkflowVersion{} = version,
        surface,
        opts
      ) do
    surface = normalize_string(surface)
    environment = normalize_string(option(opts, :environment, "development"))
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))

    with :ok <- validate_runtime_surface(runtime_scope, surface),
         {:ok, _assistant} <- verify_runtime_scope(runtime_scope),
         {:ok, owner_attrs} <- owner_attrs(runtime_scope),
         {:ok, version} <- fetch_activatable_version(Repo, owner_attrs, version.id),
         %Workflow{} = workflow <- version.workflow,
         {:ok, policy} <- GatePolicy.normalize(version),
         current_assignment <-
           active_assignment_query(
             owner_attrs,
             runtime_scope.assistant_id,
             surface,
             environment,
             rollout_scope
           )
           |> preload(:workflow_version)
           |> Repo.one(),
         kill_switch <-
           KillSwitchPolicy.active(
             Repo,
             owner_attrs,
             runtime_scope.assistant_id,
             surface,
             environment,
             rollout_scope
           ),
         eval_run <-
           latest_eval_run(runtime_scope, workflow, version,
             assistant_surface: surface,
             environment: environment,
             rollout_scope: rollout_scope,
             suite_ref: policy.suite_ref,
             runner: policy.runner,
             status: "completed"
           ),
         {:ok, comparison} <-
           Comparison.build(version, current_assignment, candidate_eval_run: eval_run),
         {:ok, gate_attrs} <-
           activation_gate_attrs(policy, version, eval_run, comparison, kill_switch,
             assistant_surface: surface,
             environment: environment,
             rollout_scope: rollout_scope
           ),
         {:ok, gate_decision} <-
           create_gate_decision(
             runtime_scope,
             workflow,
             version,
             gate_attrs
             |> Map.put(:baseline_assignment, current_assignment)
             |> Map.put(:decided_by_id, option(opts, :decided_by_id, nil))
           ) do
      {:ok, gate_decision}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def evaluate_activation_gate(_runtime_scope, _version, _surface, _opts),
    do: {:error, :invalid_scope}

  def gate_summary(owner_scope, workflow, version, opts \\ [])

  def gate_summary(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    eval_run = latest_eval_run(owner_scope, workflow, version, opts)

    gate_decision =
      kill_switch_gate_decision_for_summary(owner_scope, version, opts) ||
        latest_gate_decision(owner_scope, workflow, version, opts)

    EvalProjection.gate_summary(eval_run, gate_decision, opts)
  end

  def gate_summary(_owner_scope, _workflow, _version, _opts) do
    EvalProjection.gate_summary(nil, nil)
  end

  def set_activation_kill_switch(owner_scope, surface, environment, opts \\ []) do
    attrs = attrs_map(opts)
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(attrs, :rollout_scope, "default"))
    reason_code = normalize_string(option(attrs, :reason_code, "operator_requested"))

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, _rollout_gate} <-
           RolloutGate.normalize(%{
             "mode" => "disabled_by_kill_switch",
             "metadata" => KillSwitchPolicy.safe_metadata(attrs)
           }) do
      case KillSwitchPolicy.active(
             Repo,
             owner_attrs,
             assistant.id,
             surface,
             environment,
             rollout_scope
           ) do
        %KillSwitch{} = kill_switch ->
          {:ok, kill_switch}

        nil ->
          kill_switch_attrs =
            owner_attrs
            |> Map.merge(%{
              assistant_id: assistant.id,
              assistant_surface: surface,
              environment: environment,
              rollout_scope: rollout_scope,
              status: "active",
              reason_code: reason_code,
              set_by_id: option(attrs, :set_by_id, nil),
              set_at: option(attrs, :set_at, nil),
              metadata: KillSwitchPolicy.safe_metadata(attrs)
            })

          %KillSwitch{}
          |> KillSwitch.create_changeset(kill_switch_attrs)
          |> Repo.insert()
      end
    end
  end

  def clear_activation_kill_switch(owner_scope, surface, environment, opts \\ []) do
    attrs = attrs_map(opts)
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(attrs, :rollout_scope, "default"))

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface) do
      case KillSwitchPolicy.active(
             Repo,
             owner_attrs,
             assistant.id,
             surface,
             environment,
             rollout_scope
           ) do
        %KillSwitch{} = kill_switch ->
          kill_switch
          |> KillSwitch.clear_changeset(%{
            cleared_by_id: option(attrs, :cleared_by_id, nil),
            cleared_at: option(attrs, :cleared_at, nil),
            metadata:
              (kill_switch.metadata || %{})
              |> Map.merge(%{"cleared_source" => "phase_66_kill_switch"})
          })
          |> Repo.update()

        nil ->
          {:ok, nil}
      end
    end
  end

  def activation_kill_switch_status(owner_scope, surface, environment, opts \\ []) do
    attrs = attrs_map(opts)
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(attrs, :rollout_scope, "default"))

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface) do
      Repo
      |> KillSwitchPolicy.active(owner_attrs, assistant.id, surface, environment, rollout_scope)
      |> KillSwitchPolicy.status_projection(surface, environment, rollout_scope)
    else
      {:error, _reason} ->
        KillSwitchPolicy.status_projection(nil, surface, environment, rollout_scope)
    end
  end

  def latest_gate_decision(owner_scope, workflow, version, opts \\ [])

  def latest_gate_decision(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope) do
      GateDecision
      |> scope_query(owner_attrs)
      |> where([decision], decision.agentic_workflow_id == ^workflow.id)
      |> where([decision], decision.agentic_workflow_version_id == ^version.id)
      |> filter_gate_decisions(opts)
      |> order_by([decision], desc: decision.inserted_at, desc: decision.id)
      |> limit(1)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def latest_gate_decision(_owner_scope, _workflow, _version, _opts), do: nil

  def active_assignment_summary(owner_scope, surface, environment \\ "development", opts \\ []) do
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         %Assignment{} = assignment <-
           active_assignment_query(owner_attrs, assistant.id, surface, environment, rollout_scope)
           |> preload([:workflow, :workflow_version, :assistant])
           |> Repo.one() do
      {:ok, assignment}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def canary_observation_summary(owner_scope, workflow, version, opts \\ [])

  def canary_observation_summary(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    attrs = attrs_map(opts)
    projection_opts = phase68_observation_opts(attrs)
    surface = option(projection_opts, :assistant_surface, @tenant_surface)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_matches_workflow(workflow, version),
         :ok <- ensure_version_valid(version),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         {:ok, projection} <-
           ObservationProjection.build(
             Repo,
             owner_attrs,
             assistant,
             workflow,
             version,
             projection_opts
           ) do
      rollback_review = RollbackTrigger.evaluate(projection, projection_opts)
      {:ok, Map.put(projection, "rollback_review", rollback_review)}
    end
  end

  def canary_observation_summary(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def record_canary_observation(owner_scope, workflow, version, opts \\ [])

  def record_canary_observation(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         {:ok, summary} <- canary_observation_summary(owner_scope, workflow, version, opts) do
      Audit.create_event(%{
        tenant_id: owner_attrs.tenant_id,
        action: @phase68_canary_observation_action,
        target_type: "agentic_workflow_canary_observation",
        target_id: observation_target_id(summary),
        metadata: ObservationProjection.audit_metadata(summary)
      })
    end
  end

  def record_canary_observation(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def record_rollback_trigger_review(owner_scope, workflow, version, opts \\ [])

  def record_rollback_trigger_review(
        owner_scope,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         :ok <- ensure_phase68_observation_owner(owner_attrs),
         {:ok, summary} <- canary_observation_summary(owner_scope, workflow, version, opts) do
      Audit.create_event(%{
        tenant_id: owner_attrs.tenant_id,
        action: @phase68_rollback_review_action,
        target_type: "agentic_workflow_rollback_trigger_review",
        target_id: observation_target_id(summary),
        metadata: ObservationProjection.audit_metadata(summary)
      })
    end
  end

  def record_rollback_trigger_review(_owner_scope, _workflow, _version, _opts),
    do: {:error, :not_found}

  def activate_version(
        %RuntimeScope{} = runtime_scope,
        %WorkflowVersion{} = version,
        surface,
        opts \\ []
      ) do
    do_activate_version(
      runtime_scope,
      version,
      surface,
      opts,
      option(opts, :activation_reason, "manual")
    )
  end

  def resolve_active_version(runtime_scope, surface, environment, opts \\ [])

  def resolve_active_version(%RuntimeScope{} = runtime_scope, surface, environment, opts) do
    surface = normalize_string(surface)
    environment = normalize_string(environment)
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))

    with :ok <- validate_runtime_surface(runtime_scope, surface),
         {:ok, _assistant} <- verify_runtime_scope(runtime_scope),
         {:ok, owner_attrs} <- owner_attrs(runtime_scope),
         %Assignment{} = assignment <-
           active_assignment_query(
             owner_attrs,
             runtime_scope.assistant_id,
             surface,
             environment,
             rollout_scope
           )
           |> preload([:workflow, :workflow_version, :assistant])
           |> Repo.one(),
         :ok <- ensure_resolved_assignment_active(assignment) do
      {:ok, assignment}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def resolve_active_version(_runtime_scope, _surface, _environment, _opts),
    do: {:error, :invalid_scope}

  def rollback_to_version(runtime_scope, version, surface, opts \\ [])

  def rollback_to_version(
        %RuntimeScope{} = runtime_scope,
        %WorkflowVersion{} = version,
        surface,
        opts
      ) do
    do_activate_version(runtime_scope, version, surface, opts, "rollback")
  end

  def rollback_to_version(_runtime_scope, _version, _surface, _opts), do: {:error, :invalid_scope}

  defp do_activate_version(
         %RuntimeScope{} = runtime_scope,
         %WorkflowVersion{} = version,
         surface,
         opts,
         reason
       ) do
    surface = normalize_string(surface)
    environment = normalize_string(option(opts, :environment, "development"))
    rollout_scope = normalize_string(option(opts, :rollout_scope, "default"))
    metadata = option(opts, :metadata, %{})
    activated_by_id = option(opts, :activated_by_id, nil)
    activated_at = option(opts, :activated_at, DateTime.utc_now(:second))
    reason = normalize_string(reason)

    multi =
      Multi.new()
      |> Multi.run(:surface, fn _repo, _changes ->
        with :ok <- validate_runtime_surface(runtime_scope, surface) do
          {:ok, surface}
        end
      end)
      |> Multi.run(:assistant, fn _repo, _changes -> verify_runtime_scope(runtime_scope) end)
      |> Multi.run(:owner, fn _repo, _changes -> owner_attrs(runtime_scope) end)
      |> Multi.run(:version, fn repo, %{owner: owner_attrs} ->
        fetch_activatable_version(repo, owner_attrs, version.id)
      end)
      |> Multi.run(:current_assignment, fn repo, %{owner: owner_attrs} ->
        assignment =
          owner_attrs
          |> active_assignment_query(
            runtime_scope.assistant_id,
            surface,
            environment,
            rollout_scope
          )
          |> lock("FOR UPDATE")
          |> repo.one()

        {:ok, assignment}
      end)
      |> Multi.run(:activation_gate, fn repo, changes ->
        evaluate_assignment_activation_gate(
          repo,
          runtime_scope,
          changes.owner,
          changes.assistant,
          changes.version,
          changes.current_assignment,
          surface,
          environment,
          rollout_scope,
          reason,
          activated_by_id
        )
      end)
      |> Multi.run(:replace_current, fn repo, changes ->
        case changes.current_assignment do
          nil ->
            {:ok, nil}

          assignment ->
            assignment
            |> Assignment.replace_changeset(%{
              status: "replaced",
              deactivated_at: activated_at,
              metadata: assignment.metadata || %{}
            })
            |> repo.update()
        end
      end)
      |> Multi.run(:assignment, fn repo, changes ->
        owner_attrs = changes.owner
        version = changes.version

        attrs =
          owner_attrs
          |> Map.merge(%{
            assistant_id: runtime_scope.assistant_id,
            agentic_workflow_id: version.agentic_workflow_id,
            agentic_workflow_version_id: version.id,
            assistant_surface: surface,
            environment: environment,
            rollout_scope: rollout_scope,
            status: "active",
            activation_reason: reason,
            activated_by_id: activated_by_id,
            activated_at: activated_at,
            metadata: activation_metadata(metadata, changes.activation_gate)
          })

        %Assignment{}
        |> Assignment.create_changeset(attrs)
        |> repo.insert()
      end)
      |> Multi.run(:link_replacement, fn repo, changes ->
        case changes.replace_current do
          nil ->
            {:ok, changes.assignment}

          replaced ->
            replaced
            |> Assignment.replace_changeset(%{
              status: "replaced",
              deactivated_at: replaced.deactivated_at,
              replaced_by_assignment_id: changes.assignment.id,
              metadata: replaced.metadata || %{}
            })
            |> repo.update()
        end
      end)

    case Repo.transaction(multi) do
      {:ok, %{assignment: assignment}} ->
        {:ok, Repo.preload(assignment, [:workflow, :workflow_version, :assistant])}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp evaluate_assignment_activation_gate(
         repo,
         runtime_scope,
         owner_attrs,
         %Assistant{} = assistant,
         %WorkflowVersion{} = version,
         current_assignment,
         surface,
         environment,
         rollout_scope,
         reason,
         decided_by_id
       ) do
    workflow = version.workflow

    with %Workflow{} <- workflow,
         {:ok, policy} <- GatePolicy.normalize(version) do
      case KillSwitchPolicy.active(
             repo,
             owner_attrs,
             assistant.id,
             surface,
             environment,
             rollout_scope
           ) do
        %KillSwitch{} = kill_switch ->
          {:error,
           {:activation_gate_failed, KillSwitchPolicy.gate_projection(policy, kill_switch)}}

        nil ->
          if reason == "rollback" do
            evaluate_rollback_activation_gate(
              repo,
              runtime_scope,
              owner_attrs,
              assistant,
              workflow,
              version,
              current_assignment,
              policy,
              surface,
              environment,
              rollout_scope,
              decided_by_id
            )
          else
            evaluate_required_activation_gate(
              repo,
              runtime_scope,
              owner_attrs,
              assistant,
              workflow,
              version,
              current_assignment,
              policy,
              surface,
              environment,
              rollout_scope,
              decided_by_id
            )
          end
      end
    else
      {:error, reason} ->
        {:error, {:activation_gate_failed, gate_policy_error_projection(reason)}}

      _error ->
        {:error, {:activation_gate_failed, gate_policy_error_projection(:not_found)}}
    end
  end

  defp evaluate_rollback_activation_gate(
         repo,
         runtime_scope,
         owner_attrs,
         assistant,
         workflow,
         version,
         current_assignment,
         policy,
         surface,
         environment,
         rollout_scope,
         decided_by_id
       ) do
    case prior_known_good_assignment(
           repo,
           owner_attrs,
           runtime_scope.assistant_id,
           version,
           policy,
           surface,
           environment,
           rollout_scope
         ) do
      %Assignment{} = prior_assignment ->
        eval_run_id =
          prior_assignment
          |> RollbackPolicy.eval_run_public_id()
          |> eval_run_id_by_public_id(repo, owner_attrs, workflow, version)

        policy
        |> RollbackPolicy.decision_attrs(prior_assignment,
          agentic_workflow_eval_run_id: eval_run_id
        )
        |> Map.put(:baseline_assignment, current_assignment)
        |> Map.put(:decided_by_id, decided_by_id)
        |> insert_activation_gate_decision(
          repo,
          owner_attrs,
          assistant,
          workflow,
          version,
          surface,
          environment,
          rollout_scope
        )

      nil ->
        evaluate_required_activation_gate(
          repo,
          runtime_scope,
          owner_attrs,
          assistant,
          workflow,
          version,
          current_assignment,
          policy,
          surface,
          environment,
          rollout_scope,
          decided_by_id
        )
    end
  end

  defp evaluate_required_activation_gate(
         repo,
         _runtime_scope,
         owner_attrs,
         assistant,
         workflow,
         version,
         current_assignment,
         policy,
         surface,
         environment,
         rollout_scope,
         decided_by_id
       ) do
    eval_run =
      latest_eval_run_for_gate(
        repo,
        owner_attrs,
        workflow,
        version,
        policy,
        surface,
        environment,
        rollout_scope
      )

    with {:ok, comparison} <-
           Comparison.build(version, current_assignment, candidate_eval_run: eval_run),
         {:ok, gate_attrs} <-
           GateEvaluator.evaluate(policy, version, eval_run, comparison,
             assistant_surface: surface,
             environment: environment,
             rollout_scope: rollout_scope
           ) do
      if gate_attrs.decision == "passed" do
        gate_attrs
        |> Map.put(:baseline_assignment, current_assignment)
        |> Map.put(:decided_by_id, decided_by_id)
        |> insert_activation_gate_decision(
          repo,
          owner_attrs,
          assistant,
          workflow,
          version,
          surface,
          environment,
          rollout_scope
        )
      else
        {:error, {:activation_gate_failed, GateEvaluator.projection(gate_attrs)}}
      end
    end
  end

  defp activation_gate_attrs(
         %GatePolicy{} = policy,
         _version,
         _eval_run,
         comparison,
         %KillSwitch{} = kill_switch,
         _opts
       ) do
    {:ok, KillSwitchPolicy.gate_attrs(policy, kill_switch, comparison)}
  end

  defp activation_gate_attrs(policy, version, eval_run, comparison, nil, opts) do
    GateEvaluator.evaluate(policy, version, eval_run, comparison, opts)
  end

  defp kill_switch_gate_decision_for_summary(owner_scope, %WorkflowVersion{} = version, opts) do
    opts = attrs_map(opts)

    with {:ok, owner_attrs} <- owner_attrs(owner_scope),
         surface = eval_surface(owner_attrs, opts),
         environment = eval_environment(opts),
         rollout_scope = eval_rollout_scope(opts),
         {:ok, assistant} <- active_owner_assistant(owner_attrs, surface),
         %KillSwitch{} = kill_switch <-
           KillSwitchPolicy.active(
             Repo,
             owner_attrs,
             assistant.id,
             surface,
             environment,
             rollout_scope
           ),
         {:ok, policy} <- GatePolicy.normalize(version) do
      KillSwitchPolicy.gate_decision(policy, kill_switch)
    else
      _reason -> nil
    end
  end

  defp insert_activation_gate_decision(
         attrs,
         repo,
         owner_attrs,
         %Assistant{} = assistant,
         %Workflow{} = workflow,
         %WorkflowVersion{} = version,
         surface,
         environment,
         rollout_scope
       ) do
    gate_attrs =
      owner_attrs
      |> Map.merge(%{
        assistant_id: assistant.id,
        agentic_workflow_id: workflow.id,
        agentic_workflow_version_id: version.id,
        agentic_workflow_eval_run_id: option(attrs, :agentic_workflow_eval_run_id, nil),
        baseline_assignment_id: maybe_id(option(attrs, :baseline_assignment, nil)),
        assistant_surface: surface,
        environment: environment,
        rollout_scope: rollout_scope,
        gate_policy_ref:
          normalize_string(option(attrs, :gate_policy_ref, @default_gate_policy_ref)),
        gate_mode: normalize_string(option(attrs, :gate_mode, "default_scope")),
        status: normalize_string(option(attrs, :status, "evaluated")),
        decision: normalize_string(option(attrs, :decision, "missing_eval")),
        reason_codes: option(attrs, :reason_codes, []),
        stale: option(attrs, :stale, false),
        decided_at: option(attrs, :decided_at, nil),
        decided_by_id: option(attrs, :decided_by_id, nil),
        metadata: option(attrs, :metadata, %{})
      })

    %GateDecision{}
    |> GateDecision.create_changeset(gate_attrs)
    |> repo.insert()
  end

  defp latest_eval_run_for_gate(
         repo,
         owner_attrs,
         %Workflow{} = workflow,
         %WorkflowVersion{} = version,
         %GatePolicy{} = policy,
         surface,
         environment,
         rollout_scope
       ) do
    EvalRun
    |> scope_query(owner_attrs)
    |> where([run], run.agentic_workflow_id == ^workflow.id)
    |> where([run], run.agentic_workflow_version_id == ^version.id)
    |> where([run], run.assistant_surface == ^surface)
    |> where([run], run.environment == ^environment)
    |> where([run], run.rollout_scope == ^rollout_scope)
    |> where([run], run.suite_ref == ^policy.suite_ref)
    |> where([run], run.runner == ^policy.runner)
    |> where([run], run.status == "completed")
    |> order_by([run], desc: run.inserted_at, desc: run.id)
    |> limit(1)
    |> repo.one()
  end

  defp prior_known_good_assignment(
         repo,
         owner_attrs,
         assistant_id,
         %WorkflowVersion{} = version,
         %GatePolicy{} = policy,
         surface,
         environment,
         rollout_scope
       ) do
    Assignment
    |> scope_query(owner_attrs)
    |> where([assignment], assignment.assistant_id == ^assistant_id)
    |> where([assignment], assignment.agentic_workflow_version_id == ^version.id)
    |> where([assignment], assignment.assistant_surface == ^surface)
    |> where([assignment], assignment.environment == ^environment)
    |> where([assignment], assignment.rollout_scope == ^rollout_scope)
    |> where([assignment], assignment.status == "replaced")
    |> order_by([assignment], desc: assignment.activated_at, desc: assignment.id)
    |> limit(10)
    |> repo.all()
    |> Enum.find(&RollbackPolicy.known_good?(&1, version, policy))
  end

  defp eval_run_id_by_public_id(nil, _repo, _owner_attrs, _workflow, _version), do: nil

  defp eval_run_id_by_public_id(public_id, repo, owner_attrs, workflow, version)
       when is_binary(public_id) do
    EvalRun
    |> scope_query(owner_attrs)
    |> where([run], run.public_id == ^public_id)
    |> where([run], run.agentic_workflow_id == ^workflow.id)
    |> where([run], run.agentic_workflow_version_id == ^version.id)
    |> select([run], run.id)
    |> repo.one()
  end

  defp eval_run_id_by_public_id(_public_id, _repo, _owner_attrs, _workflow, _version), do: nil

  defp activation_metadata(metadata, %GateDecision{} = gate_decision) do
    metadata = if is_map(metadata), do: metadata, else: %{}
    gate_metadata = gate_decision.metadata || %{}
    policy = gate_metadata["policy"] || %{}
    prior_gate = gate_metadata["eval_gate"] || %{}

    eval_gate =
      %{
        "source" => "phase_66_activation_gate",
        "eval_run_public_id" =>
          gate_metadata["eval_run_public_id"] || prior_gate["eval_run_public_id"],
        "gate_decision_public_id" => gate_decision.public_id,
        "suite_ref" => policy["suite_ref"] || prior_gate["suite_ref"],
        "gate_status" => gate_decision.status,
        "gate_decision" => gate_decision.decision,
        "reason_codes" => gate_decision.reason_codes,
        "stale" => gate_decision.stale,
        "gate_mode" => gate_decision.gate_mode
      }
      |> reject_empty()

    Map.put(metadata, "eval_gate", eval_gate)
  end

  defp gate_policy_error_projection(reason) do
    %{
      "status" => "blocked",
      "decision" => "missing_eval",
      "stale" => false,
      "reason_codes" => [gate_policy_reason_code(reason)]
    }
  end

  defp gate_policy_reason_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp gate_policy_reason_code(_reason), do: "invalid_eval_gate_policy"

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end

  defp active_assignment_query(owner_attrs, assistant_id, surface, environment, rollout_scope) do
    Assignment
    |> scope_query(owner_attrs)
    |> where(
      [assignment],
      assignment.assistant_id == ^assistant_id and
        assignment.assistant_surface == ^surface and
        assignment.environment == ^environment and
        assignment.rollout_scope == ^rollout_scope and
        assignment.status == "active"
    )
  end

  defp fetch_activatable_version(repo, owner_attrs, version_id) when is_integer(version_id) do
    version =
      WorkflowVersion
      |> where([version], version.id == ^version_id)
      |> preload(:workflow)
      |> repo.one()

    with %WorkflowVersion{} = version <- version,
         %Workflow{} = workflow <- version.workflow,
         :ok <- ensure_workflow_owner(owner_attrs, workflow),
         :ok <- ensure_workflow_active(workflow),
         :ok <- ensure_version_valid(version) do
      {:ok, version}
    else
      nil -> {:error, :not_found}
      %Ecto.Association.NotLoaded{} -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp fetch_activatable_version(_repo, _owner_attrs, _version_id), do: {:error, :not_found}

  defp ensure_resolved_assignment_active(%Assignment{} = assignment) do
    with :ok <- ensure_workflow_active(assignment.workflow),
         :ok <- ensure_version_valid(assignment.workflow_version),
         :ok <- ensure_assistant_active(assignment.assistant) do
      :ok
    end
  end

  defp verify_runtime_scope(%RuntimeScope{} = runtime_scope) do
    with %Assistant{} = assistant <- Repo.get(Assistant, runtime_scope.assistant_id),
         :ok <- ensure_assistant_matches_runtime_scope(assistant, runtime_scope),
         :ok <- ensure_assistant_active(assistant),
         :ok <- ensure_runtime_owner_active(runtime_scope) do
      {:ok, assistant}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "tenant"} = assistant,
         %RuntimeScope{scope_type: "tenant"} = runtime_scope
       ) do
    if assistant.tenant_id == runtime_scope.tenant_id and
         assistant.role == runtime_scope.role and
         assistant.role == @tenant_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(
         %Assistant{scope_type: "organization"} = assistant,
         %RuntimeScope{scope_type: "organization"} = runtime_scope
       ) do
    if assistant.organization_id == runtime_scope.organization_id and
         assistant.role == runtime_scope.role and
         assistant.role == @organization_role do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_assistant_matches_runtime_scope(_assistant, _runtime_scope),
    do: {:error, :not_found}

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "tenant"} = runtime_scope) do
    case Repo.get(Tenant, runtime_scope.tenant_id) do
      %Tenant{status: "active"} -> :ok
      %Tenant{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(%RuntimeScope{scope_type: "organization"} = runtime_scope) do
    case Repo.get(Organization, runtime_scope.organization_id) do
      %Organization{status: "active"} -> :ok
      %Organization{} -> {:error, :owner_inactive}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_runtime_owner_active(_runtime_scope), do: {:error, :invalid_scope}

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "tenant", role: @tenant_role},
         @tenant_surface
       ),
       do: :ok

  defp validate_runtime_surface(
         %RuntimeScope{scope_type: "organization", role: @organization_role},
         @organization_surface
       ),
       do: :ok

  defp validate_runtime_surface(%RuntimeScope{}, _surface), do: {:error, :unsupported_surface}

  defp active_owner_assistant(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         @tenant_surface
       ) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "tenant" and assistant.tenant_id == ^tenant_id and
        assistant.role == @tenant_role and assistant.status == "active"
    )
    |> Repo.one()
    |> case do
      %Assistant{} = assistant -> {:ok, assistant}
      nil -> {:error, :assistant_not_found}
    end
  end

  defp active_owner_assistant(
         %{owner_scope_type: "organization", organization_id: organization_id},
         @organization_surface
       ) do
    Assistant
    |> where(
      [assistant],
      assistant.scope_type == "organization" and
        assistant.organization_id == ^organization_id and
        assistant.role == @organization_role and assistant.status == "active"
    )
    |> Repo.one()
    |> case do
      %Assistant{} = assistant -> {:ok, assistant}
      nil -> {:error, :assistant_not_found}
    end
  end

  defp active_owner_assistant(_owner_attrs, _surface), do: {:error, :unsupported_surface}

  defp fetch_optional_baseline_assignment(owner_attrs, attrs) do
    case option(attrs, :baseline_assignment, option(attrs, :baseline_assignment_id, nil)) do
      nil ->
        {:ok, nil}

      %Assignment{} = assignment ->
        if assignment_owner_matches?(owner_attrs, assignment) do
          {:ok, assignment}
        else
          {:error, :not_found}
        end

      assignment_id when is_integer(assignment_id) ->
        Assignment
        |> scope_query(owner_attrs)
        |> where([assignment], assignment.id == ^assignment_id)
        |> Repo.one()
        |> case do
          %Assignment{} = assignment -> {:ok, assignment}
          nil -> {:error, :not_found}
        end

      _other ->
        {:error, :not_found}
    end
  end

  defp fetch_optional_eval_run(owner_attrs, workflow, version, attrs) do
    case option(attrs, :eval_run, option(attrs, :agentic_workflow_eval_run_id, nil)) do
      nil ->
        {:ok, nil}

      %EvalRun{} = eval_run ->
        if eval_run_owner_matches?(owner_attrs, eval_run) and
             eval_run.agentic_workflow_id == workflow.id and
             eval_run.agentic_workflow_version_id == version.id do
          {:ok, eval_run}
        else
          {:error, :not_found}
        end

      eval_run_id when is_integer(eval_run_id) ->
        EvalRun
        |> scope_query(owner_attrs)
        |> where([run], run.id == ^eval_run_id)
        |> where([run], run.agentic_workflow_id == ^workflow.id)
        |> where([run], run.agentic_workflow_version_id == ^version.id)
        |> Repo.one()
        |> case do
          %EvalRun{} = eval_run -> {:ok, eval_run}
          nil -> {:error, :not_found}
        end

      _other ->
        {:error, :not_found}
    end
  end

  defp baseline_workflow_version_id(%Assignment{} = assignment, _attrs) do
    assignment.agentic_workflow_version_id
  end

  defp baseline_workflow_version_id(nil, _attrs), do: nil

  defp maybe_id(%{id: id}) when is_integer(id), do: id
  defp maybe_id(_record), do: nil

  defp eval_surface(owner_attrs, attrs) do
    attrs
    |> option(:assistant_surface, option(attrs, :surface, default_assistant_surface(owner_attrs)))
    |> normalize_string()
  end

  defp eval_environment(attrs) do
    attrs
    |> option(:environment, "development")
    |> normalize_string()
  end

  defp eval_rollout_scope(attrs) do
    attrs
    |> option(:rollout_scope, "default")
    |> normalize_string()
  end

  defp default_assistant_surface(%{owner_scope_type: "tenant"}), do: @tenant_surface
  defp default_assistant_surface(%{owner_scope_type: "organization"}), do: @organization_surface

  defp ensure_workflow_owner(owner_attrs, %Workflow{} = workflow) do
    if owner_matches?(owner_attrs, workflow), do: :ok, else: {:error, :not_found}
  end

  defp ensure_workflow_active(%Workflow{status: "active"}), do: :ok
  defp ensure_workflow_active(%Workflow{}), do: {:error, :workflow_inactive}
  defp ensure_workflow_active(_workflow), do: {:error, :not_found}

  defp ensure_version_valid(%WorkflowVersion{validation_status: "valid"}), do: :ok
  defp ensure_version_valid(%WorkflowVersion{}), do: {:error, :invalid_version_status}
  defp ensure_version_valid(_version), do: {:error, :not_found}

  defp ensure_version_matches_workflow(
         %Workflow{id: workflow_id},
         %WorkflowVersion{agentic_workflow_id: workflow_id}
       )
       when is_integer(workflow_id),
       do: :ok

  defp ensure_version_matches_workflow(_workflow, _version), do: {:error, :not_found}

  defp ensure_assistant_active(%Assistant{status: "active"}), do: :ok
  defp ensure_assistant_active(%Assistant{}), do: {:error, :assistant_inactive}
  defp ensure_assistant_active(_assistant), do: {:error, :not_found}

  defp ensure_eval_run_owner(owner_attrs, %EvalRun{} = eval_run) do
    if eval_run_owner_matches?(owner_attrs, eval_run), do: :ok, else: {:error, :not_found}
  end

  defp ensure_phase68_observation_owner(%{owner_scope_type: "tenant", tenant_id: tenant_id})
       when is_integer(tenant_id),
       do: :ok

  defp ensure_phase68_observation_owner(_owner_attrs), do: {:error, :unsupported_scope}

  defp phase68_observation_opts(attrs) do
    config = option(attrs, :config, AdoptionPolicy.config())

    %{
      assistant_surface: normalized_observation_surface(attrs),
      environment:
        normalized_observation_option(attrs, :environment, @phase68_observation_environment),
      rollout_scope:
        normalized_observation_option(attrs, :rollout_scope, @phase68_observation_rollout_scope),
      min_canary_turns: phase68_min_canary_turns(attrs, config),
      max_observation_records:
        positive_integer(option(attrs, :max_observation_records, 500), 500),
      provider_error_threshold: positive_integer(option(attrs, :provider_error_threshold, 3), 3),
      schema_failure_threshold: positive_integer(option(attrs, :schema_failure_threshold, 1), 1)
    }
  end

  defp phase68_min_canary_turns(attrs, config) do
    attrs
    |> option(:min_canary_turns, option(config, :min_observed_turns, 10))
    |> positive_integer(10)
  end

  defp normalized_observation_option(attrs, key, default) do
    case attrs |> option(key, default) |> normalize_string() do
      value when is_binary(value) and value != "" -> value
      _other -> default
    end
  end

  defp normalized_observation_surface(attrs) do
    attrs
    |> option(:assistant_surface, option(attrs, :surface, @tenant_surface))
    |> normalize_string()
    |> case do
      value when is_binary(value) and value != "" -> value
      _other -> @tenant_surface
    end
  end

  defp observation_target_id(summary) when is_map(summary) do
    summary["assignment_public_id"] || summary["workflow_version_public_id"]
  end

  defp observation_target_id(_summary), do: nil

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value

  defp positive_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> default
    end
  end

  defp positive_integer(_value, default), do: default

  defp owner_attrs(%Scope{} = scope) when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%Organization{} = organization) when is_integer(organization.id) do
    {:ok, %{owner_scope_type: "organization", tenant_id: nil, organization_id: organization.id}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "tenant"} = scope)
       when is_integer(scope.tenant_id) do
    {:ok, %{owner_scope_type: "tenant", tenant_id: scope.tenant_id, organization_id: nil}}
  end

  defp owner_attrs(%RuntimeScope{scope_type: "organization"} = scope)
       when is_integer(scope.organization_id) do
    {:ok,
     %{owner_scope_type: "organization", tenant_id: nil, organization_id: scope.organization_id}}
  end

  defp owner_attrs(_scope), do: {:error, :invalid_scope}

  defp owner_matches?(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         %Workflow{owner_scope_type: "tenant", tenant_id: tenant_id}
       ),
       do: true

  defp owner_matches?(
         %{owner_scope_type: "organization", organization_id: organization_id},
         %Workflow{owner_scope_type: "organization", organization_id: organization_id}
       ),
       do: true

  defp owner_matches?(_owner_attrs, _workflow), do: false

  defp eval_run_owner_matches?(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         %EvalRun{owner_scope_type: "tenant", tenant_id: tenant_id}
       ),
       do: true

  defp eval_run_owner_matches?(
         %{owner_scope_type: "organization", organization_id: organization_id},
         %EvalRun{owner_scope_type: "organization", organization_id: organization_id}
       ),
       do: true

  defp eval_run_owner_matches?(_owner_attrs, _eval_run), do: false

  defp assignment_owner_matches?(
         %{owner_scope_type: "tenant", tenant_id: tenant_id},
         %Assignment{owner_scope_type: "tenant", tenant_id: tenant_id}
       ),
       do: true

  defp assignment_owner_matches?(
         %{owner_scope_type: "organization", organization_id: organization_id},
         %Assignment{owner_scope_type: "organization", organization_id: organization_id}
       ),
       do: true

  defp assignment_owner_matches?(_owner_attrs, _assignment), do: false

  defp scope_query(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(query, [record], record.owner_scope_type == "tenant" and record.tenant_id == ^tenant_id)
  end

  defp scope_query(query, %{owner_scope_type: "organization", organization_id: organization_id}) do
    where(
      query,
      [record],
      record.owner_scope_type == "organization" and record.organization_id == ^organization_id
    )
  end

  defp lock_workflow(repo, workflow_id) when is_integer(workflow_id) do
    Workflow
    |> where([workflow], workflow.id == ^workflow_id)
    |> lock("FOR UPDATE")
    |> repo.one()
  end

  defp lock_workflow(_repo, _workflow_id), do: nil

  defp next_version_number(repo, %Workflow{} = workflow) do
    WorkflowVersion
    |> where([version], version.agentic_workflow_id == ^workflow.id)
    |> select([version], coalesce(max(version.version_number), 0))
    |> repo.one()
    |> Kernel.+(1)
  end

  defp filter_workflows(query, opts) do
    Enum.reduce(opts_list(opts), query, fn
      {:status, status}, query when is_binary(status) ->
        where(query, [workflow], workflow.status == ^status)

      {"status", status}, query when is_binary(status) ->
        where(query, [workflow], workflow.status == ^status)

      {:key, key}, query when is_binary(key) ->
        where(query, [workflow], workflow.key == ^key)

      {"key", key}, query when is_binary(key) ->
        where(query, [workflow], workflow.key == ^key)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_versions(query, opts) do
    Enum.reduce(opts_list(opts), query, fn
      {:validation_status, status}, query when is_binary(status) ->
        where(query, [version], version.validation_status == ^status)

      {"validation_status", status}, query when is_binary(status) ->
        where(query, [version], version.validation_status == ^status)

      {_key, _value}, query ->
        query
    end)
  end

  defp filter_eval_runs(query, opts) do
    opts = attrs_map(opts)

    query
    |> maybe_filter_eval_surface(opts)
    |> maybe_filter_eval_environment(opts)
    |> maybe_filter_eval_rollout_scope(opts)
    |> maybe_filter_eval_suite_ref(opts)
    |> maybe_filter_eval_runner(opts)
    |> maybe_filter_eval_status(opts)
    |> maybe_filter_eval_conclusion(opts)
  end

  defp filter_gate_decisions(query, opts) do
    opts = attrs_map(opts)

    query
    |> maybe_filter_gate_surface(opts)
    |> maybe_filter_gate_environment(opts)
    |> maybe_filter_gate_rollout_scope(opts)
    |> maybe_filter_gate_policy_ref(opts)
    |> maybe_filter_gate_mode(opts)
    |> maybe_filter_gate_status(opts)
    |> maybe_filter_gate_decision(opts)
  end

  defp maybe_filter_eval_surface(query, opts) do
    case normalized_filter_option(opts, :assistant_surface) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.assistant_surface == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_environment(query, opts) do
    case normalized_filter_option(opts, :environment) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.environment == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_rollout_scope(query, opts) do
    case normalized_filter_option(opts, :rollout_scope) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.rollout_scope == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_suite_ref(query, opts) do
    case normalized_filter_option(opts, :suite_ref) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.suite_ref == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_runner(query, opts) do
    case normalized_filter_option(opts, :runner) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.runner == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_status(query, opts) do
    case normalized_filter_option(opts, :status) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.status == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_eval_conclusion(query, opts) do
    case normalized_filter_option(opts, :conclusion) do
      value when is_binary(value) and value != "" ->
        where(query, [run], run.conclusion == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_surface(query, opts) do
    case normalized_filter_option(opts, :assistant_surface) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.assistant_surface == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_environment(query, opts) do
    case normalized_filter_option(opts, :environment) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.environment == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_rollout_scope(query, opts) do
    case normalized_filter_option(opts, :rollout_scope) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.rollout_scope == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_policy_ref(query, opts) do
    case normalized_filter_option(opts, :gate_policy_ref) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.gate_policy_ref == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_mode(query, opts) do
    case normalized_filter_option(opts, :gate_mode) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.gate_mode == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_status(query, opts) do
    case normalized_filter_option(opts, :status) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.status == ^value)

      _other ->
        query
    end
  end

  defp maybe_filter_gate_decision(query, opts) do
    case normalized_filter_option(opts, :decision) do
      value when is_binary(value) and value != "" ->
        where(query, [decision], decision.decision == ^value)

      _other ->
        query
    end
  end

  defp normalized_filter_option(opts, key) do
    opts
    |> option(key, nil)
    |> normalize_string()
  end

  defp bounded_limit(opts) do
    opts
    |> option(:limit, @default_list_limit)
    |> clamp_limit()
  end

  defp clamp_limit(limit) when is_integer(limit) and limit > 0 and limit <= @max_list_limit,
    do: limit

  defp clamp_limit(limit) when is_integer(limit) and limit > @max_list_limit, do: @max_list_limit
  defp clamp_limit(_limit), do: @default_list_limit

  defp option(opts, key, default) when is_list(opts) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp option(%{} = opts, key, default) do
    Map.get(opts, key, Map.get(opts, to_string(key), default))
  end

  defp option(_opts, _key, default), do: default

  defp opts_list(opts) when is_list(opts), do: opts
  defp opts_list(%{} = opts), do: Map.to_list(opts)
  defp opts_list(_opts), do: []

  defp attrs_map(nil), do: %{}
  defp attrs_map(attrs), do: Map.new(attrs)

  defp source_bundle_attrs(%Workflow{} = workflow, attrs) do
    %{
      workflow_key: workflow.key,
      mermaid_source: option(attrs, :mermaid_source, nil),
      sidecar_json: option(attrs, :sidecar_json, %{}),
      compiled_workflow_json: option(attrs, :compiled_workflow_json, %{})
    }
  end

  defp put_default_version_attrs(attrs, %Workflow{} = workflow, validation_result) do
    mermaid_source = option(attrs, :mermaid_source, "")
    sidecar_json = option(attrs, :sidecar_json, %{})
    compiled_workflow_json = option(attrs, :compiled_workflow_json, %{})
    compiler = safe_map(Map.get(compiled_workflow_json, "compiler", %{}))

    attrs
    |> put_default_attr(:source_manifest, source_manifest(workflow, validation_result.report))
    |> put_default_attr(:graph_hash, hash_value(mermaid_source))
    |> put_default_attr(:sidecar_hash, hash_value(sidecar_json))
    |> put_default_attr(:compiled_hash, hash_value(compiled_workflow_json))
    |> put_default_attr(:hash_status, "computed")
    |> put_default_attr(:prompt_refs, prompt_refs(sidecar_json, compiled_workflow_json))
    |> put_default_attr(
      :model_route_policy,
      safe_map(Map.get(compiled_workflow_json, "model_route_policy"))
    )
    |> put_default_attr(
      :retry_timeout_budget_policy,
      safe_map(Map.get(compiled_workflow_json, "execution"))
    )
    |> put_default_attr(:compiler_name, Map.get(compiler, "name", "phase_64_admin_builder"))
    |> put_default_attr(:compiler_version, Map.get(compiler, "version", "phase_64"))
    |> put_default_attr(
      :compiler_contract_version,
      Map.get(compiler, "contract_version", "phase_64")
    )
    |> put_default_attr(:metadata, %{})
  end

  defp put_default_attr(attrs, key, value) do
    if has_option?(attrs, key), do: attrs, else: Map.put(attrs, key, value)
  end

  defp has_option?(attrs, key) do
    Map.has_key?(attrs, key) or Map.has_key?(attrs, to_string(key))
  end

  defp source_manifest(%Workflow{} = workflow, %{"source_bundle" => source_bundle}) do
    source_bundle
    |> safe_map()
    |> Map.put_new("workflow_key", workflow.key)
  end

  defp source_manifest(%Workflow{} = workflow, _report), do: %{"workflow_key" => workflow.key}

  defp prompt_refs(%{"agents" => agents}, _compiled) when is_list(agents) do
    items =
      agents
      |> Enum.flat_map(fn
        %{"prompt_ref" => %{} = ref} -> [safe_map(ref)]
        %{"prompt_refs" => refs} when is_list(refs) -> Enum.map(refs, &safe_map/1)
        _agent -> []
      end)

    %{"items" => items}
  end

  defp prompt_refs(_sidecar, %{"prompt_refs" => %{"items" => items}}) when is_list(items),
    do: %{"items" => Enum.map(items, &safe_map/1)}

  defp prompt_refs(_sidecar, _compiled), do: %{"items" => []}

  defp safe_validation_preview(validation_result) do
    %{
      valid?: validation_result.valid?,
      report: validation_result.report,
      schema_refs: validation_result.schema_refs,
      tool_grant_refs: validation_result.tool_grant_refs,
      context_memory_policy: validation_result.context_memory_policy,
      approval_policy: validation_result.approval_policy
    }
  end

  defp hash_value(value) when is_binary(value), do: do_hash(value)

  defp hash_value(value) do
    value
    |> Jason.encode!()
    |> do_hash()
  end

  defp do_hash(value) do
    :crypto.hash(:sha256, value)
    |> Base.encode16(case: :lower)
  end

  defp safe_map(%{} = value), do: value
  defp safe_map(_value), do: %{}

  defp normalize_string(nil), do: nil
  defp normalize_string(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_string(value) when is_binary(value), do: String.trim(value)
  defp normalize_string(value), do: value

  defp truthy?(value) when is_boolean(value), do: value
  defp truthy?(_value), do: false
end
