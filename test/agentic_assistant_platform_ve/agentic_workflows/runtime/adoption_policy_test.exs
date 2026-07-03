defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicyTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety

  test "default policy keeps static runtime" do
    runtime_scope = tenant_runtime_scope_fixture()

    assert {:static_runtime, metadata} =
             AdoptionPolicy.evaluate(%{runtime_scope: runtime_scope}, [])

    assert metadata["adoption_decision"] == "static_runtime"
    assert metadata["blocked_reason"] == "adoption_disabled"
    assert ArtifactSafety.safe?(metadata)
  end

  test "tenant storefront staging allowlist can become assignment runtime candidate" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      tenant_public_ids: [runtime_scope.tenant_public_id],
      environment: "staging",
      rollout_scope: "assignment_live"
    ]

    assert {:assignment_runtime_candidate, metadata} =
             AdoptionPolicy.evaluate(
               %{
                 runtime_scope: runtime_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging",
                 rollout_scope: "assignment_live"
               },
               config
             )

    assert metadata["adoption_decision"] == "assignment_runtime_candidate"
    assert metadata["workflow_key"] == "planned_tool_answer"
    assert metadata["canary_strategy"] == "allowlist"
    assert metadata["canary_selection"] == "selected"
    assert ArtifactSafety.safe?(metadata)
  end

  test "default mode selects assignment_default for trusted tenant storefront staging scope" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      tenant_public_ids: [runtime_scope.tenant_public_id],
      environment: "staging",
      rollout_scope: "assignment_canary"
    ]

    assert {:assignment_runtime_candidate, metadata} =
             AdoptionPolicy.evaluate(
               %{
                 runtime_scope: runtime_scope,
                 workflow_contract: "planned_tool_answer",
                 surface: "storefront",
                 environment: "staging"
               },
               config
             )

    assert metadata["adoption_decision"] == "assignment_runtime_candidate"
    assert metadata["workflow_key"] == "planned_tool_answer"
    assert metadata["rollout_scope"] == "assignment_default"
    assert metadata["default_strategy"] == "allowlist"
    assert metadata["default_selection"] == "selected"
    refute Map.has_key?(metadata, "canary_selection")
    assert ArtifactSafety.safe?(metadata)
  end

  test "organization scope remains static for phase 67" do
    runtime_scope = organization_runtime_scope_fixture()

    config = [
      enabled: true,
      assistant_public_ids: [runtime_scope.assistant_public_id],
      environment: "staging",
      rollout_scope: "assignment_live"
    ]

    assert {:static_runtime, metadata} =
             AdoptionPolicy.evaluate(%{runtime_scope: runtime_scope}, config)

    assert metadata["blocked_reason"] == "unsupported_owner_scope"
  end

  test "production and non-allowlisted tenants stay static" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      tenant_public_ids: [runtime_scope.tenant_public_id],
      environment: "staging",
      rollout_scope: "assignment_live"
    ]

    assert {:static_runtime, production_metadata} =
             AdoptionPolicy.evaluate(
               %{runtime_scope: runtime_scope, environment: "production"},
               config
             )

    assert production_metadata["blocked_reason"] == "unsupported_environment"

    other_scope = tenant_runtime_scope_fixture()

    assert {:static_runtime, allowlist_metadata} =
             AdoptionPolicy.evaluate(%{runtime_scope: other_scope}, config)

    assert allowlist_metadata["blocked_reason"] == "not_allowlisted"
  end

  test "default mode keeps production and non-allowlisted tenants static" do
    runtime_scope = tenant_runtime_scope_fixture()

    config = [
      enabled: true,
      mode: "default",
      strategy: "allowlist",
      tenant_public_ids: [runtime_scope.tenant_public_id],
      environment: "staging"
    ]

    assert {:static_runtime, production_metadata} =
             AdoptionPolicy.evaluate(
               %{runtime_scope: runtime_scope, environment: "production"},
               config
             )

    assert production_metadata["rollout_scope"] == "assignment_default"
    assert production_metadata["blocked_reason"] == "unsupported_environment"
    assert production_metadata["default_selection"] == "not_selected"

    other_scope = tenant_runtime_scope_fixture()

    assert {:static_runtime, allowlist_metadata} =
             AdoptionPolicy.evaluate(%{runtime_scope: other_scope}, config)

    assert allowlist_metadata["rollout_scope"] == "assignment_default"
    assert allowlist_metadata["blocked_reason"] == "not_allowlisted"
    assert allowlist_metadata["default_selection"] == "not_selected"
  end
end
