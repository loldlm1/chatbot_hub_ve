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
end
