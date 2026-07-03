defmodule AgenticAssistantPlatformVe.AgenticWorkflowsFixtures do
  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ContextPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.OrganizationsFixtures
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.TenantsFixtures

  @default_eval_suite_ref "workflow_eval.planned_tool_answer.required_v1"

  def unique_workflow_key do
    "planned_tool_answer_#{System.unique_integer([:positive])}"
  end

  def valid_workflow_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      key: unique_workflow_key(),
      name: "Planned Tool Answer",
      description: "Persistence fixture for the planned tool answer workflow.",
      status: "active",
      metadata: %{}
    })
  end

  def workflow_fixture(owner_scope \\ TenantsFixtures.scope_fixture(), attrs \\ %{}) do
    {:ok, workflow} =
      owner_scope
      |> AgenticWorkflows.create_workflow(valid_workflow_attrs(attrs))

    workflow
  end

  def organization_workflow_fixture(
        organization \\ OrganizationsFixtures.organization_fixture(),
        attrs \\ %{}
      ) do
    {:ok, workflow} =
      organization
      |> AgenticWorkflows.create_workflow(valid_workflow_attrs(attrs))

    workflow
  end

  def workflow_version_fixture(owner_scope, %Workflow{} = workflow, attrs \\ %{}) do
    {:ok, version} =
      owner_scope
      |> AgenticWorkflows.create_version(workflow, valid_version_attrs(workflow, attrs))

    version
  end

  def runtime_safe_workflow_version_fixture(owner_scope, %Workflow{} = workflow, attrs \\ %{}) do
    {:ok, version} =
      owner_scope
      |> AgenticWorkflows.create_version(workflow, runtime_safe_version_attrs(workflow, attrs))

    version
  end

  def tenant_runtime_scope_fixture(tenant \\ TenantsFixtures.tenant_fixture()) do
    {:ok, runtime_scope} = RuntimeScope.from_tenant(tenant)
    runtime_scope
  end

  def organization_runtime_scope_fixture(
        organization \\ OrganizationsFixtures.organization_fixture()
      ) do
    {:ok, runtime_scope} = RuntimeScope.from_organization(organization)
    runtime_scope
  end

  def assignment_fixture(runtime_scope, version, surface, opts \\ []) do
    version = Repo.preload(version, :workflow)
    _eval_run = activation_eval_fixture(runtime_scope, version.workflow, version, surface, opts)

    {:ok, assignment} = AgenticWorkflows.activate_version(runtime_scope, version, surface, opts)
    assignment
  end

  def activation_eval_fixture(runtime_scope, %Workflow{} = workflow, version, surface, opts \\ []) do
    {:ok, eval_run} =
      AgenticWorkflows.create_eval_run(
        runtime_scope,
        workflow,
        version,
        valid_eval_run_attrs(
          assistant_surface: surface,
          environment: option(opts, :environment, "development"),
          rollout_scope: option(opts, :rollout_scope, "default"),
          required_case_count: 6,
          optional_case_count: 0,
          passed_case_count: 6,
          failed_case_count: 0,
          blocked_case_count: 0,
          skipped_case_count: 0,
          report_json: %{
            "suite_ref" => @default_eval_suite_ref,
            "runner" => "deterministic_shadow",
            "conclusion" => "passed",
            "case_counts" => %{"required" => 6, "passed" => 6}
          }
        )
      )

    eval_run
  end

  def legacy_assignment_fixture(%RuntimeScope{} = runtime_scope, version, surface, opts \\ []) do
    version = Repo.preload(version, :workflow)
    owner_attrs = assignment_owner_attrs(runtime_scope)

    attrs =
      owner_attrs
      |> Map.merge(%{
        assistant_id: runtime_scope.assistant_id,
        agentic_workflow_id: version.agentic_workflow_id,
        agentic_workflow_version_id: version.id,
        assistant_surface: surface,
        environment: option(opts, :environment, "development"),
        rollout_scope: option(opts, :rollout_scope, "default"),
        status: option(opts, :status, "active"),
        activation_reason: option(opts, :activation_reason, "manual"),
        activated_by_id: option(opts, :activated_by_id, nil),
        activated_at: option(opts, :activated_at, DateTime.utc_now(:second)),
        metadata: option(opts, :metadata, %{"source" => "test_legacy_assignment_fixture"})
      })

    %Assignment{}
    |> Assignment.create_changeset(attrs)
    |> Repo.insert!()
  end

  def valid_eval_run_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      suite_ref: "workflow_eval.planned_tool_answer.required_v1",
      suite_version: "required_v1",
      runner: "deterministic_shadow",
      runner_version: "phase_66",
      status: "completed",
      conclusion: "passed",
      required_case_count: 1,
      optional_case_count: 0,
      passed_case_count: 1,
      failed_case_count: 0,
      blocked_case_count: 0,
      skipped_case_count: 0,
      started_at: DateTime.utc_now(:second),
      completed_at: DateTime.utc_now(:second),
      report_json: %{
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1",
        "runner" => "deterministic_shadow",
        "conclusion" => "passed",
        "case_counts" => %{"required" => 1, "passed" => 1}
      },
      metadata: %{"source" => "phase_66_test_fixture"}
    })
  end

  def eval_run_fixture(owner_scope, %Workflow{} = workflow, version, attrs \\ %{}) do
    {:ok, eval_run} =
      owner_scope
      |> AgenticWorkflows.create_eval_run(workflow, version, valid_eval_run_attrs(attrs))

    eval_run
  end

  def live_provider_eval_fixture(owner_scope, %Workflow{} = workflow, version, attrs \\ %{}) do
    {:ok, eval_run} =
      owner_scope
      |> AgenticWorkflows.create_eval_run(
        workflow,
        version,
        valid_eval_run_attrs(%{
          assistant_surface: option(attrs, :assistant_surface, "storefront"),
          environment: option(attrs, :environment, "staging"),
          rollout_scope: option(attrs, :rollout_scope, "assignment_canary"),
          suite_ref: "workflow_eval.planned_tool_answer.live_provider_readiness_v1",
          suite_version: "live_provider_readiness_v1",
          runner: "live_provider_readiness",
          runner_version: "phase_68",
          status: option(attrs, :status, "completed"),
          conclusion: option(attrs, :conclusion, "passed"),
          required_case_count: option(attrs, :required_case_count, 1),
          optional_case_count: 0,
          passed_case_count: option(attrs, :passed_case_count, 1),
          failed_case_count: option(attrs, :failed_case_count, 0),
          blocked_case_count: option(attrs, :blocked_case_count, 0),
          skipped_case_count: 0,
          graph_hash: option(attrs, :graph_hash, version.graph_hash),
          sidecar_hash: option(attrs, :sidecar_hash, version.sidecar_hash),
          compiled_hash: option(attrs, :compiled_hash, version.compiled_hash),
          report_json: %{
            "suite_ref" => "workflow_eval.planned_tool_answer.live_provider_readiness_v1",
            "runner" => "live_provider_readiness",
            "conclusion" => option(attrs, :conclusion, "passed"),
            "case_counts" => %{
              "required" => option(attrs, :required_case_count, 1),
              "passed" => option(attrs, :passed_case_count, 1)
            }
          },
          metadata: %{
            "source" => "phase_68_test_fixture",
            "live_provider_required" => true
          }
        })
      )

    eval_run
  end

  def valid_eval_case_result_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      case_id: "fast_answer",
      case_ref: "workflow_eval.planned_tool_answer.required_v1.fast_answer",
      case_version: "required_v1",
      required: true,
      category: "happy_path",
      status: "passed",
      reason_code: "matched_expected_terminal_status",
      terminal_status: "answered",
      terminal_node_id: "answer.fast",
      selected_node_count: 2,
      selected_edge_count: 1,
      trace_event_count: 4,
      failure_labels: [],
      budget_summary: %{"estimated_total_tokens" => 320},
      safe_result_json: %{"terminal_status" => "answered", "result_status" => "passed"},
      metadata: %{"source" => "phase_66_test_fixture"}
    })
  end

  def eval_case_result_fixture(owner_scope, eval_run, attrs \\ %{}) do
    {:ok, case_result} =
      owner_scope
      |> AgenticWorkflows.create_eval_case_result(eval_run, valid_eval_case_result_attrs(attrs))

    case_result
  end

  def valid_gate_decision_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      gate_policy_ref: "workflow_eval.required_activation_gate.phase_66_v1",
      gate_mode: "default_scope",
      status: "evaluated",
      decision: "passed",
      reason_codes: ["required_eval_passed"],
      stale: false,
      decided_at: DateTime.utc_now(:second),
      metadata: %{
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1",
        "source" => "phase_66_test_fixture"
      }
    })
  end

  def gate_decision_fixture(owner_scope, %Workflow{} = workflow, version, attrs \\ %{}) do
    {:ok, gate_decision} =
      owner_scope
      |> AgenticWorkflows.create_gate_decision(
        workflow,
        version,
        valid_gate_decision_attrs(attrs)
      )

    gate_decision
  end

  def valid_version_attrs(%Workflow{} = workflow, overrides \\ %{}) do
    sidecar = fixture_json!("planned_tool_answer.sidecar.json")
    compiled = fixture_json!("planned_tool_answer.compiled.example.json")
    validation_report = fixture_json!("planned_tool_answer.validation-report.example.json")

    %{
      agentic_workflow_id: workflow.id,
      version_number: 1,
      validation_status: "valid",
      mermaid_source: fixture_text!("planned_tool_answer.mmd"),
      sidecar_json: sidecar,
      compiled_workflow_json: compiled,
      validation_report_json: validation_report,
      source_manifest: compiled["source_manifest"] || %{},
      graph_hash: "placeholder-graph-hash",
      sidecar_hash: "placeholder-sidecar-hash",
      compiled_hash: "placeholder-compiled-hash",
      hash_status: "placeholder",
      schema_refs: SchemaRegistry.app_managed_schema_refs(),
      prompt_refs: %{"items" => []},
      tool_grant_refs: storefront_tool_grant_refs(),
      model_route_policy: %{},
      context_memory_policy: context_memory_policy_fixture(sidecar, compiled),
      retry_timeout_budget_policy: %{},
      approval_policy: storefront_approval_policy(),
      compiler_name: "phase_59_test",
      compiler_version: "phase_59",
      compiler_contract_version: "phase_58",
      metadata: %{}
    }
    |> Map.merge(Map.new(overrides))
  end

  def runtime_safe_version_attrs(%Workflow{} = workflow, overrides \\ %{}) do
    compiled =
      overrides
      |> Map.new()
      |> Map.get(:compiled_workflow_json, runtime_safe_compiled_workflow_fixture())
      |> put_in(["workflow_version", "workflow_key"], workflow.key)

    manifest = compiled["source_manifest"] || %{}
    compiler = compiled["compiler"] || %{}

    valid_version_attrs(
      workflow,
      %{
        compiled_workflow_json: compiled,
        source_manifest: manifest,
        graph_hash: manifest["graph_hash"],
        sidecar_hash: manifest["sidecar_hash"],
        compiled_hash: manifest["compiled_hash"],
        hash_status: manifest["hash_status"] || "computed",
        compiler_name: compiler["name"] || "phase_61_runtime_compiler_test",
        compiler_version: compiler["version"] || "phase_61_test",
        compiler_contract_version: compiler["contract_version"] || "phase_61"
      }
      |> Map.merge(Map.new(overrides))
    )
  end

  def runtime_safe_compiled_workflow_fixture(overrides \\ %{}) do
    "planned_tool_answer.compiled.example.json"
    |> fixture_json!()
    |> Map.drop(["example", "not_runtime_artifact"])
    |> Map.put("kind", "compiled_agentic_workflow")
    |> Map.put("compiler", %{
      "name" => "phase_61_runtime_compiler_test",
      "version" => "phase_61_test",
      "contract_version" => "phase_61"
    })
    |> put_in(["source_manifest", "graph_hash"], test_hash("graph"))
    |> put_in(["source_manifest", "sidecar_hash"], test_hash("sidecar"))
    |> put_in(["source_manifest", "compiled_hash"], test_hash("compiled"))
    |> put_in(["source_manifest", "hash_status"], "computed")
    |> deep_merge(overrides)
  end

  def future_approval_required_tool_grant_fixture do
    %{
      "id" => "grant.admin_customer_note_write_approval_required",
      "side_effect_class" => "admin",
      "approval_required" => true,
      "phase_62_executable" => false,
      "tools" => [
        %{
          "name" => "future_admin_customer_note_write",
          "schema_version" => "future_admin_customer_note_write_v1",
          "schema_hash" => String.duplicate("f", 64),
          "source" => "test_future_registry_stub"
        }
      ],
      "argument_policy" => "future_server_validated_before_execution",
      "result_projection" => "future_safe_approval_request_metadata",
      "handoff" => "future_operator_approval_workflow"
    }
  end

  def context_memory_policy_fixture(sidecar, compiled) do
    {policy, []} = ContextPolicy.normalize_bundle(sidecar, compiled)
    policy
  end

  def fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  def fixture_text!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
  end

  defp fixture_path("planned_tool_answer.mmd") do
    Path.expand(
      "../../../docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd",
      __DIR__
    )
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end

  defp storefront_tool_grant_refs do
    {:ok, grant} =
      "planned_tool_answer.sidecar.json"
      |> fixture_json!()
      |> get_in(["tool_grants"])
      |> List.first()
      |> ToolGrant.normalize()

    %{"items" => [ToolGrant.to_ref(grant)]}
  end

  defp storefront_approval_policy do
    {:ok, grant} =
      "planned_tool_answer.sidecar.json"
      |> fixture_json!()
      |> get_in(["tool_grants"])
      |> List.first()
      |> ToolGrant.normalize()

    ToolGrant.approval_summary([grant])
  end

  defp test_hash(label) do
    :crypto.hash(:sha256, label)
    |> Base.encode16(case: :lower)
  end

  defp deep_merge(map, overrides) when is_map(map) and is_map(overrides) do
    Map.merge(map, overrides, fn _key, left, right ->
      if is_map(left) and is_map(right), do: deep_merge(left, right), else: right
    end)
  end

  defp assignment_owner_attrs(%RuntimeScope{scope_type: "tenant"} = runtime_scope) do
    %{
      owner_scope_type: "tenant",
      tenant_id: runtime_scope.tenant_id,
      organization_id: nil
    }
  end

  defp assignment_owner_attrs(%RuntimeScope{scope_type: "organization"} = runtime_scope) do
    %{
      owner_scope_type: "organization",
      tenant_id: nil,
      organization_id: runtime_scope.organization_id
    }
  end

  defp option(opts, key, default) when is_list(opts) do
    case List.keyfind(opts, key, 0) || List.keyfind(opts, to_string(key), 0) do
      {_key, value} -> value
      nil -> default
    end
  end

  defp option(%{} = opts, key, default),
    do: Map.get(opts, key, Map.get(opts, to_string(key), default))

  defp option(_opts, _key, default), do: default
end
