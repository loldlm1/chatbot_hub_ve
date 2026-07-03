defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolverTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver
  alias AgenticAssistantPlatformVe.Audit

  @config [
    enabled: true,
    environment: "staging",
    rollout_scope: "assignment_live"
  ]
  @default_config [
    enabled: true,
    mode: "default",
    strategy: "allowlist",
    environment: "staging",
    rollout_scope: "assignment_canary"
  ]

  test "default policy returns static without loader or audit side effects" do
    runtime_scope = tenant_runtime_scope_fixture()

    assert {:static, metadata} = LiveAssignmentResolver.resolve(runtime_scope, config: [])
    assert metadata["workflow_runtime_source"] == "static"
    assert metadata["blocked_reason"] == "adoption_disabled"
    assert Audit.list_events(action: "runtime.agentic_workflow.adoption") == []
  end

  test "eligible tenant storefront resolves assignment and audits safe metadata" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    assert {:assignment, loaded, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: allowlist(runtime_scope),
               environment: "staging",
               rollout_scope: "assignment_live"
             )

    assert loaded.assignment.id == assignment.id
    assert metadata["workflow_runtime_source"] == "assignment"
    assert metadata["adoption_decision"] == "selected"
    assert metadata["assignment_public_id"] == assignment.public_id
    assert metadata["workflow_version_public_id"] == version.public_id
    assert metadata["gate_decision_public_id"] =~ "wfg_"
    assert metadata["live_eval_run_public_id"] == live_eval.public_id
    assert metadata["canary_strategy"] == "allowlist"
    assert metadata["canary_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)

    [event] =
      Audit.list_events(
        tenant_id: runtime_scope.tenant_id,
        action: "runtime.agentic_workflow.adoption"
      )

    assert event.metadata["adoption_decision"] == "selected"
    assert event.metadata["assignment_public_id"] == assignment.public_id
    assert event.metadata["live_eval_run_public_id"] == live_eval.public_id
    refute inspect(event.metadata) =~ "raw_prompt"
  end

  test "default-enabled tenant storefront resolves assignment_default with default metadata" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    assert {:ok, _summary} =
             AgenticWorkflows.record_default_readiness(runtime_scope, workflow, version)

    assert {:assignment, loaded, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: default_allowlist(runtime_scope)
             )

    assert loaded.assignment.id == assignment.id
    assert metadata["workflow_runtime_source"] == "assignment"
    assert metadata["adoption_decision"] == "selected"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["assignment_public_id"] == assignment.public_id
    assert metadata["workflow_version_public_id"] == version.public_id
    assert metadata["live_eval_run_public_id"] == live_eval.public_id
    assert metadata["default_strategy"] == "allowlist"
    assert metadata["default_selection"] == "selected"
    refute Map.has_key?(metadata, "canary_selection")
    assert ArtifactSafety.safe?(metadata)
  end

  test "default candidate traffic fails closed when readiness seal is missing" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    assert {:error, :missing_default_readiness, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: default_allowlist(runtime_scope)
             )

    assert metadata["blocked_reason"] == "missing_default_readiness"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["default_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)
  end

  test "candidate traffic fails closed when assignment is missing" do
    runtime_scope = tenant_runtime_scope_fixture()

    assert {:error, :missing_assignment, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope, config: allowlist(runtime_scope))

    assert metadata["adoption_decision"] == "blocked"
    assert metadata["blocked_reason"] == "missing_assignment"

    [event] =
      Audit.list_events(
        tenant_id: runtime_scope.tenant_id,
        action: "runtime.agentic_workflow.adoption"
      )

    assert event.metadata["blocked_reason"] == "missing_assignment"
    refute inspect(event.metadata) =~ "#{runtime_scope.tenant_id}"
  end

  test "default candidate traffic fails closed when assignment is missing" do
    runtime_scope = tenant_runtime_scope_fixture()

    assert {:error, :missing_assignment, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: default_allowlist(runtime_scope)
             )

    assert metadata["adoption_decision"] == "blocked"
    assert metadata["blocked_reason"] == "missing_assignment"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["default_strategy"] == "allowlist"
    assert metadata["default_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)
  end

  test "candidate traffic fails closed when gate evidence is missing" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      legacy_assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    assert {:error, :failed_gate, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope, config: allowlist(runtime_scope))

    assert metadata["blocked_reason"] == "failed_gate"
    assert metadata["workflow_version_public_id"] == version.public_id
    assert ArtifactSafety.safe?(metadata)
  end

  test "candidate traffic fails closed when live provider evidence is missing" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    assert {:error, :missing_live_eval, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope, config: allowlist(runtime_scope))

    assert metadata["blocked_reason"] == "missing_live_eval"
    assert metadata["workflow_version_public_id"] == version.public_id
    assert ArtifactSafety.safe?(metadata)
  end

  test "default traffic rejects canary live evidence for assignment_default" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _canary_live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_canary"
      )

    assert {:error, :missing_live_eval, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: default_allowlist(runtime_scope)
             )

    assert metadata["blocked_reason"] == "missing_live_eval"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["default_selection"] == "selected"
    refute Map.has_key?(metadata, "live_eval_run_public_id")
    assert ArtifactSafety.safe?(metadata)
  end

  test "default traffic rejects stale live evidence hashes" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_default"
      )

    _stale_live_eval =
      live_provider_eval_fixture(runtime_scope, workflow, version,
        environment: "staging",
        rollout_scope: "assignment_default",
        graph_hash: String.duplicate("a", 64)
      )

    assert {:error, :stale_live_eval, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope,
               config: default_allowlist(runtime_scope)
             )

    assert metadata["blocked_reason"] == "stale_live_eval"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["default_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)
  end

  test "candidate traffic fails closed when activation kill switch is active" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "planned_tool_answer")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    assert {:ok, _kill_switch} =
             AgenticWorkflows.set_activation_kill_switch(runtime_scope, "storefront", "staging",
               rollout_scope: "assignment_live",
               reason_code: "phase67_resolver_test"
             )

    assert {:error, :killed, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope, config: allowlist(runtime_scope))

    assert metadata["blocked_reason"] == "killed"
  end

  test "candidate traffic rejects unsupported workflow keys before live execution" do
    runtime_scope = tenant_runtime_scope_fixture()
    workflow = workflow_fixture(runtime_scope, key: "unsupported_workflow")
    version = runtime_safe_workflow_version_fixture(runtime_scope, workflow)

    _assignment =
      assignment_fixture(runtime_scope, version, "storefront",
        environment: "staging",
        rollout_scope: "assignment_live"
      )

    assert {:error, :unsupported_workflow, metadata} =
             LiveAssignmentResolver.resolve(runtime_scope, config: allowlist(runtime_scope))

    assert metadata["blocked_reason"] == "unsupported_workflow"
    assert metadata["workflow_version_public_id"] == version.public_id
    assert ArtifactSafety.safe?(metadata)
  end

  defp allowlist(runtime_scope),
    do: Keyword.put(@config, :tenant_public_ids, [runtime_scope.tenant_public_id])

  defp default_allowlist(runtime_scope),
    do: Keyword.put(@default_config, :tenant_public_ids, [runtime_scope.tenant_public_id])
end
