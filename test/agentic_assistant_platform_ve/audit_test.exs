defmodule AgenticAssistantPlatformVe.AuditTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Audit

  test "records operator events with sanitized metadata and tenant filtering" do
    operator = operator_fixture()
    tenant = tenant_fixture()
    other_tenant = tenant_fixture()

    assert {:ok, event} =
             Audit.record(operator, "admin.api_key.create",
               tenant_id: tenant.id,
               target_type: "api_key",
               target_id: 123,
               metadata: %{
                 token: "aapv_adm_secret",
                 raw_token: "aapv_adm_raw",
                 token_prefix: "aapv_adm_abcd",
                 safe: "visible"
               }
             )

    assert event.tenant_id == tenant.id
    assert event.metadata == %{"safe" => "visible"}

    assert [listed] = Audit.list_events(tenant_id: tenant.id)
    assert listed.id == event.id
    assert [] = Audit.list_events(tenant_id: other_tenant.id)
  end

  test "sanitizes phase 68 observation metadata recursively" do
    tenant = tenant_fixture()

    assert {:ok, event} =
             Audit.create_event(%{
               tenant_id: tenant.id,
               action: "runtime.agentic_workflow.canary_observation",
               target_type: "agentic_workflow_canary_observation",
               target_id: "wfa_public",
               metadata: %{
                 workflow_version_public_id: "wfv_public",
                 assignment_public_id: "wfa_public",
                 raw_prompt: "private prompt",
                 counts: %{
                   canary_turn_count: 10,
                   raw_message: "private customer message"
                 },
                 rollback_review: %{
                   recommendation: "rollback_recommended",
                   trigger_codes: ["unsafe_runtime_metadata"]
                 }
               }
             })

    assert event.metadata["workflow_version_public_id"] == "wfv_public"
    assert event.metadata["counts"] == %{"canary_turn_count" => 10}
    assert event.metadata["rollback_review"]["trigger_codes"] == ["unsafe_runtime_metadata"]
    refute inspect(event.metadata) =~ "private prompt"
    refute inspect(event.metadata) =~ "private customer message"
  end
end
