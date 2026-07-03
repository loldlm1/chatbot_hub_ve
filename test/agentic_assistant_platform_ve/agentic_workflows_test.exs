defmodule AgenticAssistantPlatformVe.AgenticWorkflowsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Audit

  test "workflow changesets enforce owner scope and generated public ids" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    assert {:ok, %Workflow{} = workflow} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Planned Tool Answer"
             })
             |> Repo.insert()

    assert workflow.public_id =~ ~r/^wf_/

    assert {:error, changeset} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               organization_id: organization.id,
               key: "mixed_owner",
               name: "Mixed Owner"
             })
             |> Repo.insert()

    assert %{organization_id: [_message]} = errors_on(changeset)
  end

  test "workflow keys are unique per owner" do
    tenant = tenant_fixture()

    assert {:ok, _workflow} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Planned Tool Answer"
             })
             |> Repo.insert()

    assert {:error, changeset} =
             %Workflow{}
             |> Workflow.create_changeset(%{
               owner_scope_type: "tenant",
               tenant_id: tenant.id,
               key: "planned_tool_answer",
               name: "Duplicate Planned Tool Answer"
             })
             |> Repo.insert()

    assert %{tenant_id: [_message]} = errors_on(changeset)
  end

  test "workflow versions persist valid and invalid snapshots but reject unsafe artifacts" do
    workflow = workflow_fixture()

    assert {:ok, %WorkflowVersion{} = version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow, validation_status: "valid")
             )
             |> Repo.insert()

    assert version.public_id =~ ~r/^wfv_/
    assert version.validation_status == "valid"

    assert version.context_memory_policy["context_policy_ref"] ==
             "policy.context.storefront_context_v1"

    assert {:ok, %WorkflowVersion{} = invalid_version} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 version_number: 2,
                 validation_status: "invalid",
                 validation_report_json: %{"errors" => [%{"code" => "missing_schema_ref"}]}
               )
             )
             |> Repo.insert()

    assert invalid_version.validation_status == "invalid"

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 version_number: 3,
                 metadata: %{"nested" => [%{"provider_response" => "raw provider body"}]}
               )
             )
             |> Repo.insert()

    assert %{metadata: [_message]} = errors_on(changeset)

    assert {:error, changeset} =
             %WorkflowVersion{}
             |> WorkflowVersion.create_changeset(
               valid_version_attrs(workflow,
                 version_number: 4,
                 context_memory_policy: %{"token" => "aapv_int_private_token"}
               )
             )
             |> Repo.insert()

    assert %{context_memory_policy: [_message]} = errors_on(changeset)
  end

  test "workflow version numbers are unique per workflow" do
    workflow = workflow_fixture()
    attrs = valid_version_attrs(workflow)

    assert {:ok, _version} =
             %WorkflowVersion{} |> WorkflowVersion.create_changeset(attrs) |> Repo.insert()

    assert {:error, changeset} =
             %WorkflowVersion{} |> WorkflowVersion.create_changeset(attrs) |> Repo.insert()

    assert %{agentic_workflow_id: [_message]} = errors_on(changeset)
  end

  test "assignment changesets enforce owner scope and one active assignment per owner surface" do
    tenant = tenant_fixture()
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)

    attrs = %{
      owner_scope_type: "tenant",
      tenant_id: tenant.id,
      assistant_id: runtime_scope.assistant_id,
      agentic_workflow_id: workflow.id,
      agentic_workflow_version_id: version.id,
      assistant_surface: "storefront",
      environment: "development",
      rollout_scope: "default",
      activation_reason: "initial"
    }

    assert {:ok, %Assignment{} = assignment} =
             %Assignment{} |> Assignment.create_changeset(attrs) |> Repo.insert()

    assert assignment.public_id =~ ~r/^wfa_/

    assert {:error, changeset} =
             %Assignment{} |> Assignment.create_changeset(attrs) |> Repo.insert()

    assert %{tenant_id: [_message]} = errors_on(changeset)
  end

  test "context scopes workflow creation, listing, lookup, and update by owner" do
    scope = scope_fixture()
    other_scope = scope_fixture()

    assert {:ok, %Workflow{} = workflow} =
             AgenticWorkflows.create_workflow(
               scope,
               valid_workflow_attrs(key: "planned_tool_answer")
             )

    assert AgenticWorkflows.get_workflow(scope, workflow.public_id).id == workflow.id
    assert AgenticWorkflows.get_workflow(other_scope, workflow.public_id) == nil

    assert [listed] = AgenticWorkflows.list_workflows(scope, key: "planned_tool_answer")
    assert listed.id == workflow.id
    assert AgenticWorkflows.list_workflows(other_scope, key: "planned_tool_answer") == []

    assert {:error, :not_found} =
             AgenticWorkflows.update_workflow(other_scope, workflow, %{name: "Wrong Owner"})

    assert {:ok, updated} =
             AgenticWorkflows.update_workflow(scope, workflow, %{
               name: "Updated Planned Tool Answer",
               metadata: %{"source" => "phase_59_test"}
             })

    assert updated.name == "Updated Planned Tool Answer"
    assert updated.metadata == %{"source" => "phase_59_test"}
  end

  test "context supports organization-owned workflows" do
    organization = organization_fixture()
    other_organization = organization_fixture()

    assert {:ok, %Workflow{} = workflow} =
             AgenticWorkflows.create_workflow(
               organization,
               valid_workflow_attrs(key: "organization_planned_tool_answer")
             )

    assert AgenticWorkflows.get_workflow(organization, workflow.public_id).id == workflow.id
    assert AgenticWorkflows.get_workflow(other_organization, workflow.public_id) == nil

    assert [listed] =
             AgenticWorkflows.list_workflows(organization,
               key: "organization_planned_tool_answer"
             )

    assert listed.owner_scope_type == "organization"
    assert listed.organization_id == organization.id
  end

  test "context appends workflow versions and keeps cross-owner version access generic" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    workflow = workflow_fixture(scope)

    assert {:ok, pending_version} =
             AgenticWorkflows.create_version(
               scope,
               workflow,
               valid_version_attrs(workflow, validation_status: "pending")
             )

    assert pending_version.version_number == 1
    assert pending_version.validation_status == "pending"

    assert {:ok, invalid_version} =
             AgenticWorkflows.create_version(
               scope,
               workflow,
               valid_version_attrs(workflow, validation_status: "invalid")
             )

    assert invalid_version.version_number == 2
    assert invalid_version.validation_status == "invalid"

    assert Enum.map(AgenticWorkflows.list_versions(scope, workflow), & &1.version_number) == [
             2,
             1
           ]

    assert AgenticWorkflows.list_versions(other_scope, workflow) == []

    assert {:error, :not_found} =
             AgenticWorkflows.create_version(
               other_scope,
               workflow,
               valid_version_attrs(workflow)
             )
  end

  test "context fetches workflow versions only inside owner scope" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    workflow = workflow_fixture(scope)
    version = workflow_version_fixture(scope, workflow)

    assert AgenticWorkflows.get_version(scope, workflow, version.public_id).id == version.id
    assert AgenticWorkflows.get_version(other_scope, workflow, version.public_id) == nil
    assert AgenticWorkflows.get_version(scope, workflow, "wfv_missing") == nil
  end

  test "context previews and creates source-bundle versions with default safe metadata" do
    scope = scope_fixture()
    workflow = workflow_fixture(scope, key: "planned_tool_answer")

    attrs = %{
      mermaid_source: fixture_text!("planned_tool_answer.mmd"),
      sidecar_json: fixture_json!("planned_tool_answer.sidecar.json"),
      compiled_workflow_json: fixture_json!("planned_tool_answer.compiled.example.json"),
      version_label: "Admin preview"
    }

    preview = AgenticWorkflows.validate_source_bundle_preview(workflow, attrs)

    assert preview.valid?
    assert preview.report["valid"]
    assert preview.report["summary"]["error_count"] == 0

    assert {:ok, version} = AgenticWorkflows.validate_and_create_version(scope, workflow, attrs)

    assert version.validation_status == "valid"
    assert version.version_label == "Admin preview"
    assert version.graph_hash =~ ~r/^[a-f0-9]{64}$/
    assert version.sidecar_hash =~ ~r/^[a-f0-9]{64}$/
    assert version.compiled_hash =~ ~r/^[a-f0-9]{64}$/
    assert version.hash_status == "computed"
    assert version.source_manifest["workflow_key"] == workflow.key
  end

  test "context returns active assignment summaries without creating assistants" do
    tenant = tenant_fixture()
    scope = AgenticAssistantPlatformVe.Tenants.scope_for_tenant(tenant)

    assert {:error, :assistant_not_found} =
             AgenticWorkflows.active_assignment_summary(scope, "storefront", "development")

    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    assignment = assignment_fixture(runtime_scope, version, "storefront")

    assert {:ok, summary} =
             AgenticWorkflows.active_assignment_summary(scope, "storefront", "development")

    assert summary.id == assignment.id
    assert summary.workflow.id == workflow.id
    assert summary.workflow_version.id == version.id
    assert summary.assistant.id == runtime_scope.assistant_id
  end

  test "tenant activation resolves the active workflow version and rejects unsupported states" do
    tenant = tenant_fixture()
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope)

    pending_version =
      workflow_version_fixture(runtime_scope, workflow, validation_status: "pending")

    valid_version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assert {:error, :invalid_version_status} =
             AgenticWorkflows.activate_version(runtime_scope, pending_version, "storefront")

    assert {:error, :unsupported_surface} =
             AgenticWorkflows.activate_version(
               runtime_scope,
               valid_version,
               "organization_catalog"
             )

    assert {:error, {:activation_gate_failed, missing_gate}} =
             AgenticWorkflows.activate_version(runtime_scope, valid_version, "storefront",
               environment: "staging",
               activation_reason: "initial"
             )

    assert missing_gate["decision"] == "missing_eval"
    assert missing_gate["reason_codes"] == ["required_eval_missing"]

    activation_eval_fixture(runtime_scope, workflow, valid_version, "storefront",
      environment: "staging"
    )

    assert {:ok, %Assignment{} = assignment} =
             AgenticWorkflows.activate_version(runtime_scope, valid_version, "storefront",
               environment: "staging",
               activation_reason: "initial"
             )

    assert assignment.activation_reason == "initial"
    assert assignment.workflow_version.id == valid_version.id
    assert assignment.metadata["eval_gate"]["gate_decision"] == "passed"
    assert is_binary(assignment.metadata["eval_gate"]["gate_decision_public_id"])
    assert is_binary(assignment.metadata["eval_gate"]["eval_run_public_id"])

    assert {:ok, resolved} =
             AgenticWorkflows.resolve_active_version(runtime_scope, "storefront", "staging")

    assert resolved.id == assignment.id
    assert resolved.workflow.id == workflow.id
    assert resolved.workflow_version.id == valid_version.id
  end

  test "activation ignores eval evidence from a different environment or rollout scope" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "storefront",
      environment: "development",
      rollout_scope: "default"
    )

    assert {:error, {:activation_gate_failed, wrong_environment_gate}} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront",
               environment: "staging",
               rollout_scope: "default"
             )

    assert wrong_environment_gate["decision"] == "missing_eval"

    activation_eval_fixture(runtime_scope, workflow, version, "storefront",
      environment: "staging",
      rollout_scope: "pilot"
    )

    assert {:error, {:activation_gate_failed, wrong_rollout_gate}} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront",
               environment: "staging",
               rollout_scope: "default"
             )

    assert wrong_rollout_gate["decision"] == "missing_eval"

    activation_eval_fixture(runtime_scope, workflow, version, "storefront",
      environment: "staging",
      rollout_scope: "default"
    )

    assert {:ok, assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront",
               environment: "staging",
               rollout_scope: "default"
             )

    assert assignment.workflow_version.id == version.id
  end

  test "organization activation resolves organization catalog assignments" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization)
    version = runtime_safe_workflow_version_fixture(organization, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "organization_catalog",
      environment: "production"
    )

    assert {:ok, assignment} =
             AgenticWorkflows.activate_version(
               runtime_scope,
               version,
               "organization_catalog",
               environment: "production",
               activation_reason: "initial"
             )

    assert assignment.owner_scope_type == "organization"
    assert assignment.organization_id == organization.id

    assert {:ok, resolved} =
             AgenticWorkflows.resolve_active_version(
               runtime_scope,
               "organization_catalog",
               "production"
             )

    assert resolved.workflow_version.id == version.id
  end

  test "activation with failed eval evidence leaves current assignment unchanged" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    active_version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)
    blocked_version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, active_version, "storefront")

    assert {:ok, active_assignment} =
             AgenticWorkflows.activate_version(runtime_scope, active_version, "storefront",
               activation_reason: "initial"
             )

    eval_run_fixture(runtime_scope, workflow, blocked_version,
      conclusion: "failed",
      passed_case_count: 5,
      failed_case_count: 1,
      report_json: %{
        "conclusion" => "failed",
        "suite_ref" => "workflow_eval.planned_tool_answer.required_v1"
      }
    )

    assert {:error, {:activation_gate_failed, failed_gate}} =
             AgenticWorkflows.activate_version(runtime_scope, blocked_version, "storefront",
               activation_reason: "upgrade"
             )

    assert failed_gate["decision"] == "failed"
    assert failed_gate["reason_codes"] == ["required_eval_failed"]

    assert {:ok, resolved} =
             AgenticWorkflows.resolve_active_version(runtime_scope, "storefront", "development")

    assert resolved.id == active_assignment.id
    assert resolved.workflow_version.id == active_version.id
  end

  test "activation replaces the current assignment and rollback points to a prior version" do
    tenant = tenant_fixture()
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope)

    version_1 =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "v1")

    version_2 =
      runtime_safe_workflow_version_fixture(runtime_scope, workflow, version_label: "v2")

    activation_eval_fixture(runtime_scope, workflow, version_1, "storefront")

    assert {:ok, initial_assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version_1, "storefront",
               activation_reason: "initial"
             )

    activation_eval_fixture(runtime_scope, workflow, version_2, "storefront")

    assert {:ok, upgrade_assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version_2, "storefront",
               activation_reason: "upgrade"
             )

    reloaded_initial = Repo.get!(Assignment, initial_assignment.id)
    assert reloaded_initial.status == "replaced"
    assert reloaded_initial.replaced_by_assignment_id == upgrade_assignment.id

    assert {:ok, rollback_assignment} =
             AgenticWorkflows.rollback_to_version(runtime_scope, version_1, "storefront")

    assert rollback_assignment.activation_reason == "rollback"
    assert rollback_assignment.metadata["eval_gate"]["gate_decision"] == "rollback_allowed"

    reloaded_upgrade = Repo.get!(Assignment, upgrade_assignment.id)
    assert reloaded_upgrade.status == "replaced"
    assert reloaded_upgrade.replaced_by_assignment_id == rollback_assignment.id

    assert {:ok, resolved} =
             AgenticWorkflows.resolve_active_version(runtime_scope, "storefront", "development")

    assert resolved.id == rollback_assignment.id
    assert resolved.workflow_version.id == version_1.id
  end

  test "disabling active assignments is owner scoped and preserves history" do
    runtime_scope = tenant_runtime_scope_fixture()
    other_runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "storefront",
      environment: "staging",
      rollout_scope: "assignment_default"
    )

    assert {:ok, assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront",
               environment: "staging",
               rollout_scope: "assignment_default",
               activation_reason: "initial"
             )

    assert {:error, :not_found} =
             AgenticWorkflows.disable_active_assignment(
               other_runtime_scope,
               "storefront",
               "staging",
               rollout_scope: "assignment_default"
             )

    assert {:ok, disabled_assignment} =
             AgenticWorkflows.disable_active_assignment(runtime_scope, "storefront", "staging",
               rollout_scope: "assignment_default",
               metadata: %{"source" => "phase69_test"}
             )

    assert disabled_assignment.id == assignment.id
    assert disabled_assignment.status == "disabled"
    assert disabled_assignment.metadata["source"] == "phase69_test"
    assert disabled_assignment.metadata["assignment_status"] == "disabled"

    assert AgenticWorkflows.resolve_active_version(
             runtime_scope,
             "storefront",
             "staging",
             rollout_scope: "assignment_default"
           ) == {:error, :not_found}
  end

  test "cross-owner activation and rollback return generic not found errors" do
    owner_runtime_scope = tenant_runtime_scope_fixture()
    other_runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(other_runtime_scope)
    version = workflow_version_fixture(other_runtime_scope, workflow)

    assert {:error, :not_found} =
             AgenticWorkflows.activate_version(owner_runtime_scope, version, "storefront")

    assert {:error, :not_found} =
             AgenticWorkflows.rollback_to_version(owner_runtime_scope, version, "storefront")
  end

  test "inactive assistants fail closed during activation and resolution" do
    tenant = tenant_fixture()
    runtime_scope = tenant_runtime_scope_fixture(tenant)
    workflow = workflow_fixture(runtime_scope)
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    activation_eval_fixture(runtime_scope, workflow, version, "storefront")

    assert {:ok, _assignment} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront")

    runtime_scope.assistant_id
    |> Assistants.get_assistant!()
    |> Assistants.disable_assistant()

    assert {:error, :assistant_inactive} =
             AgenticWorkflows.activate_version(runtime_scope, version, "storefront")

    assert {:error, :assistant_inactive} =
             AgenticWorkflows.resolve_active_version(runtime_scope, "storefront", "development")
  end

  test "context persists tenant eval runs, case results, and gate decisions under owner scope" do
    runtime_scope = tenant_runtime_scope_fixture()
    other_runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope)
    version = workflow_version_fixture(runtime_scope, workflow)

    assert {:ok, eval_run} =
             AgenticWorkflows.create_eval_run(
               runtime_scope,
               workflow,
               version,
               valid_eval_run_attrs(rollout_scope: "default")
             )

    assert eval_run.owner_scope_type == "tenant"
    assert eval_run.tenant_id == runtime_scope.tenant_id
    assert eval_run.organization_id == nil
    assert eval_run.assistant_id == runtime_scope.assistant_id
    assert eval_run.public_id =~ ~r/^wfe_/

    assert [listed_eval_run] = AgenticWorkflows.list_eval_runs(runtime_scope, workflow, version)
    assert listed_eval_run.id == eval_run.id
    assert AgenticWorkflows.latest_eval_run(runtime_scope, workflow, version).id == eval_run.id
    assert AgenticWorkflows.list_eval_runs(other_runtime_scope, workflow, version) == []

    assert {:ok, case_result} =
             AgenticWorkflows.create_eval_case_result(
               runtime_scope,
               eval_run,
               valid_eval_case_result_attrs()
             )

    assert case_result.agentic_workflow_eval_run_id == eval_run.id

    assert {:error, :not_found} =
             AgenticWorkflows.create_eval_case_result(
               other_runtime_scope,
               eval_run,
               valid_eval_case_result_attrs(case_id: "wrong_owner")
             )

    assert {:ok, gate_decision} =
             AgenticWorkflows.create_gate_decision(
               runtime_scope,
               workflow,
               version,
               valid_gate_decision_attrs(agentic_workflow_eval_run_id: eval_run.id)
             )

    assert gate_decision.public_id =~ ~r/^wfg_/
    assert gate_decision.agentic_workflow_eval_run_id == eval_run.id
    assert gate_decision.decision == "passed"

    assert AgenticWorkflows.latest_gate_decision(runtime_scope, workflow, version).id ==
             gate_decision.id

    assert AgenticWorkflows.latest_gate_decision(other_runtime_scope, workflow, version) == nil

    assert {:error, :not_found} =
             AgenticWorkflows.create_eval_run(
               other_runtime_scope,
               workflow,
               version,
               valid_eval_run_attrs()
             )

    assert {:error, :not_found} =
             AgenticWorkflows.create_gate_decision(
               other_runtime_scope,
               workflow,
               version,
               valid_gate_decision_attrs(agentic_workflow_eval_run_id: eval_run.id)
             )
  end

  test "context persists organization eval evidence with organization defaults" do
    organization = organization_fixture()
    runtime_scope = organization_runtime_scope_fixture(organization)
    workflow = organization_workflow_fixture(organization)
    version = workflow_version_fixture(organization, workflow)

    eval_run = eval_run_fixture(organization, workflow, version)
    gate_decision = gate_decision_fixture(organization, workflow, version, eval_run: eval_run)

    assert eval_run.owner_scope_type == "organization"
    assert eval_run.organization_id == organization.id
    assert eval_run.tenant_id == nil
    assert eval_run.assistant_surface == "organization_catalog"

    assert gate_decision.owner_scope_type == "organization"
    assert gate_decision.organization_id == organization.id
    assert gate_decision.agentic_workflow_eval_run_id == eval_run.id

    assert AgenticWorkflows.latest_eval_run(runtime_scope, workflow, version).id == eval_run.id

    assert AgenticWorkflows.latest_gate_decision(runtime_scope, workflow, version).id ==
             gate_decision.id
  end

  test "context records explicit phase 68 canary observation and rollback review audits" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    assert {:ok, observation_event} =
             AgenticWorkflows.record_canary_observation(runtime_scope, workflow, version,
               min_canary_turns: 1
             )

    assert observation_event.action == "runtime.agentic_workflow.canary_observation"
    assert observation_event.tenant_id == runtime_scope.tenant_id
    assert observation_event.target_id == assignment.public_id
    assert observation_event.metadata["runtime_default"] == "static_default"
    assert observation_event.metadata["assignment_public_id"] == assignment.public_id
    assert observation_event.metadata["counts"]["canary_turn_count"] == 0
    assert observation_event.metadata["rollback_review"]["recommendation"] == "hold"
    refute Map.has_key?(observation_event.metadata, "workflow_key")
    refute inspect(observation_event.metadata) =~ "raw_prompt"

    assert {:ok, rollback_event} =
             AgenticWorkflows.record_rollback_trigger_review(runtime_scope, workflow, version,
               min_canary_turns: 1
             )

    assert rollback_event.action == "runtime.agentic_workflow.rollback_trigger_review"

    assert rollback_event.metadata["rollback_review"]["trigger_codes"] == [
             "insufficient_canary_sample"
           ]

    assert [_review] =
             Audit.list_events(
               tenant_id: runtime_scope.tenant_id,
               action: "runtime.agentic_workflow.rollback_trigger_review"
             )
  end
end
