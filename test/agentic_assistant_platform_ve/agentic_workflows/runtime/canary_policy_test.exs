defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryPolicyTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryPolicy

  test "allowlist strategy selects only trusted tenant or assistant scope" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      strategy: "allowlist",
      environment: "staging",
      rollout_scope: "assignment_canary",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    ]

    assert {:selected, metadata} =
             CanaryPolicy.evaluate(
               %{
                 runtime_scope: runtime_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging",
                 rollout_scope: "assignment_canary"
               },
               config
             )

    assert metadata["canary_strategy"] == "allowlist"
    assert metadata["canary_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)

    other_scope = tenant_runtime_scope_fixture()

    assert {:not_selected, "not_allowlisted", metadata} =
             CanaryPolicy.evaluate(
               %{
                 runtime_scope: other_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging",
                 rollout_scope: "assignment_canary",
                 tenant_public_id: runtime_scope.tenant_public_id
               },
               config
             )

    assert metadata["canary_selection"] == "not_selected"
  end

  test "percentage strategy is deterministic and bounded" do
    runtime_scope = tenant_runtime_scope_fixture()

    selected_config = [
      enabled: true,
      strategy: "percentage",
      percentage: 100,
      environment: "staging",
      rollout_scope: "assignment_canary"
    ]

    assert {:selected, metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: runtime_scope}, selected_config)

    assert metadata["canary_strategy"] == "percentage"

    blocked_config = Keyword.put(selected_config, :percentage, 0)

    assert {:not_selected, "percentage_not_selected", _metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: runtime_scope}, blocked_config)
  end

  test "percentage strategy respects explicit candidate pool allowlists" do
    runtime_scope = tenant_runtime_scope_fixture()
    other_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      strategy: "percentage",
      percentage: 100,
      environment: "staging",
      rollout_scope: "assignment_canary",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    ]

    assert {:selected, _metadata} = CanaryPolicy.evaluate(%{runtime_scope: runtime_scope}, config)

    assert {:not_selected, "percentage_not_selected", _metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: other_scope}, config)
  end

  test "cohort strategy selects only trusted cohort keys" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      strategy: "cohort",
      environment: "staging",
      rollout_scope: "assignment_canary",
      cohort_keys: ["tenant:#{runtime_scope.tenant_public_id}"]
    ]

    assert {:selected, metadata} = CanaryPolicy.evaluate(%{runtime_scope: runtime_scope}, config)
    assert metadata["canary_strategy"] == "cohort"

    other_scope = tenant_runtime_scope_fixture()

    assert {:not_selected, "not_in_cohort", _metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: other_scope}, config)
  end

  test "default mode selects allowlisted tenant for assignment_default only" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      environment: "staging",
      rollout_scope: "assignment_canary",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    ]

    assert {:selected, metadata} =
             CanaryPolicy.evaluate(
               %{
                 runtime_scope: runtime_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging",
                 rollout_scope: "assignment_default"
               },
               config
             )

    assert metadata["default_strategy"] == "allowlist"
    assert metadata["default_selection"] == "selected"
    refute Map.has_key?(metadata, "canary_selection")
    assert ArtifactSafety.safe?(metadata)

    assert {:not_selected, "unsupported_rollout_scope", metadata} =
             CanaryPolicy.evaluate(
               %{
                 runtime_scope: runtime_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging",
                 rollout_scope: "assignment_canary"
               },
               config
             )

    assert metadata["default_selection"] == "not_selected"
  end

  test "default mode fails closed for unsupported strategies and production" do
    runtime_scope = tenant_runtime_scope_fixture()

    percentage_config = [
      enabled: true,
      mode: "default",
      strategy: "percentage",
      percentage: 100,
      environment: "staging",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    ]

    assert {:not_selected, "unsupported_default_strategy", metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: runtime_scope}, percentage_config)

    assert metadata["default_strategy"] == "percentage"
    assert metadata["default_selection"] == "not_selected"

    production_config = [
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      environment: "staging",
      tenant_public_ids: [runtime_scope.tenant_public_id]
    ]

    assert {:not_selected, "unsupported_environment", metadata} =
             CanaryPolicy.evaluate(
               %{runtime_scope: runtime_scope, environment: "production"},
               production_config
             )

    assert metadata["default_selection"] == "not_selected"
  end

  test "unsupported scopes and environments are not selected" do
    organization_scope = organization_runtime_scope_fixture()

    config = [
      enabled: true,
      strategy: "allowlist",
      environment: "staging",
      rollout_scope: "assignment_canary",
      assistant_public_ids: [organization_scope.assistant_public_id]
    ]

    assert {:not_selected, "unsupported_owner_scope", _metadata} =
             CanaryPolicy.evaluate(%{runtime_scope: organization_scope}, config)

    runtime_scope = tenant_runtime_scope_fixture()

    assert {:not_selected, "unsupported_environment", _metadata} =
             CanaryPolicy.evaluate(
               %{runtime_scope: runtime_scope, environment: "production"},
               config
             )
  end
end
