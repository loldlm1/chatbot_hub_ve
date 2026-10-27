defmodule AgenticAssistantPlatformVeWeb.OwnerActivityControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  import AgenticAssistantPlatformVeWeb.OwnerConnHelpers
  alias AgenticAssistantPlatformVe.Audit

  test "activity renders safe audit outcomes and unknown quota without private payloads" do
    owner = operator_fixture()
    tenant = tenant_fixture()

    {:ok, _} =
      Audit.record(owner, "owner.store.updated",
        tenant_id: tenant.id,
        metadata: %{outcome: "succeeded", diagnostic: "private-diagnostic"},
        user_agent: "private-user-agent"
      )

    conn = owner_login(owner) |> owner_page("/owner/stores/#{tenant.public_id}/activity")
    body = html_response(conn, 200)
    assert body =~ "Activity"
    assert body =~ "Unavailable"
    assert body =~ "Store updated"
    refute body =~ "private-diagnostic"
    refute body =~ "private-user-agent"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "unknown activity filters fail safely" do
    owner = operator_fixture()
    tenant = tenant_fixture()

    conn =
      owner_login(owner)
      |> owner_page("/owner/stores/#{tenant.public_id}/activity?status=private-value")

    assert conn.status == 400
    refute conn.resp_body =~ "private-value"
  end
end
