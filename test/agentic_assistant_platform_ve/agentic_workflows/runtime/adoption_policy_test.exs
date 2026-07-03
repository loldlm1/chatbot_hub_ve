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
end
