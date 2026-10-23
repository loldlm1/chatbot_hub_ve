defmodule AgenticAssistantPlatformVeWeb.AdminAssistantFrameControllerTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime.AdminFixtures

  test "credential-free frame pins one HTTPS parent and contains no authority or transcript", %{
    conn: conn
  } do
    f = AdminFixtures.staff(scope_fixture().tenant_id)

    response =
      get(conn, "https://assistant.example.test/admin-assistant/frame/#{f.integration.id}")

    body = html_response(response, 200)
    [policy] = get_resp_header(response, "content-security-policy")
    assert policy =~ "frame-ancestors https://rails.example.test"
    refute policy =~ "frame-ancestors *"
    assert get_resp_header(response, "x-frame-options") == []
    assert get_resp_header(response, "cache-control") == ["no-store"]
    assert body =~ "data-parent-origin=\"https://rails.example.test\""
    assert body =~ "admin_assistant_frame.js"
    assert body =~ "30 días"
    assert body =~ "id=\"approval-confirm\""

    for secret <- [
          f.token,
          f.session.encrypted_grant,
          f.integration.encrypted_token,
          "localStorage"
        ] do
      refute body =~ secret
    end
  end

  test "frame refuses wrong host, insecure navigation and unknown integration", %{conn: conn} do
    f = AdminFixtures.staff(scope_fixture().tenant_id)

    for url <- [
          "https://foreign.test/admin-assistant/frame/#{f.integration.id}",
          "http://assistant.example.test/admin-assistant/frame/#{f.integration.id}",
          "https://assistant.example.test/admin-assistant/frame/#{Ecto.UUID.generate()}"
        ] do
      assert get(conn, url).status == 404
    end
  end
end
