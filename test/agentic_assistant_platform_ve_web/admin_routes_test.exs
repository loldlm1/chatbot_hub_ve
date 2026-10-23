defmodule AgenticAssistantPlatformVeWeb.AdminRoutesTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat

  test "canonical global and tenant admin routes mount for an owner", %{conn: conn} do
    operator = operator_fixture()
    scope = scope_fixture(name: "Canonical Route Tenant")
    organization = organization_fixture(name: "Canonical Route Organization")
    setting = connection_setting_fixture(scope)
    tenant_id = scope.tenant_id

    {:ok, {:inserted, product}} =
      Catalog.upsert_product(scope, setting, ecommerce_product(name: "Canonical Product"),
        enqueue_chunk_index?: false
      )

    {:ok, session} = Chat.start_session(scope, origin: "https://canonical.example.test")

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "Canonical question",
               client_turn_id: "canonical_route_turn",
               enqueue?: false
             )

    routes = [
      {~p"/admin", "Operations overview"},
      {~p"/admin/tenants", "Tenants"},
      {~p"/admin/organizations", "Organizations"},
      {~p"/admin/organizations/#{organization.id}", "Canonical Route Organization"},
      {~p"/admin/analytics", "Analytics"},
      {~p"/admin/economics", "Economics calculator"},
      {~p"/admin/runtime/models", "Provider connections"},
      {~p"/admin/system/jobs", "Oban jobs"},
      {~p"/admin/tenants/#{tenant_id}", "Canonical Route Tenant"},
      {~p"/admin/tenants/#{tenant_id}/conversations", "Conversations"},
      {~p"/admin/tenants/#{tenant_id}/conversations/#{session.public_id}", "Conversation"},
      {~p"/admin/tenants/#{tenant_id}/turns/#{turn.public_id}", "Turn"},
      {~p"/admin/tenants/#{tenant_id}/llm-operations", "LLM operations"},
      {~p"/admin/tenants/#{tenant_id}/knowledge/catalog", "Catalog"},
      {~p"/admin/tenants/#{tenant_id}/knowledge/catalog/#{product.id}", "Canonical Product"},
      {~p"/admin/tenants/#{tenant_id}/knowledge/rag", "RAG index"},
      {~p"/admin/tenants/#{tenant_id}/integrations/connections", "Connections"},
      {~p"/admin/tenants/#{tenant_id}/integrations/sync-runs", "Sync runs"},
      {~p"/admin/tenants/#{tenant_id}/settings", "Canonical Route Tenant"},
      {~p"/admin/tenants/#{tenant_id}/settings/api-keys", "API keys"}
    ]

    for {path, heading} <- routes do
      {:ok, _view, html} =
        conn
        |> log_in_operator(operator)
        |> live(path)

      assert html =~ heading
    end
  end
end
