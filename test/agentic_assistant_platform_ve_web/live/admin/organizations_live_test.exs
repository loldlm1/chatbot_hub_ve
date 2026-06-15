defmodule AgenticAssistantPlatformVeWeb.Admin.OrganizationsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: true

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations

  test "owner creates an organization with an audit event", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations")

    assert html =~ "Agentic Assistant Platform VE"
    assert html =~ "Create organization"

    render_submit(view, "create_organization", %{
      "organization" => %{"name" => "New Mall Group", "status" => "active", "kind" => "mall"}
    })

    organization =
      Enum.find(Organizations.list_organizations(kind: "mall"), &(&1.name == "New Mall Group"))

    assert organization
    assert_redirect(view, ~p"/admin/organizations/#{organization.id}")

    [event] = Audit.list_events(action: "admin.organization.create", target_type: "organization")
    assert event.target_id == to_string(organization.id)
    assert event.metadata["kind"] == "mall"
    assert event.metadata["status"] == "active"
    refute inspect(event.metadata) =~ "token"
  end

  test "organization creation validates input", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations")

    html =
      render_submit(view, "create_organization", %{
        "organization" => %{"name" => "", "status" => "active", "kind" => "mall"}
      })

    assert html =~ "can&#39;t be blank" or html =~ "can't be blank"
    assert Organizations.list_organizations() == []
  end

  test "owner lists organizations and opens organization workspace", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Anchor Store")
    organization = organization_fixture(name: "Sambil Caracas")
    organization_tenant_fixture(organization, tenant, relationship_type: "anchor")
    organization_origin_fixture(organization, origin: "https://sambil.example.com")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations")

    assert html =~ "Sambil Caracas"
    assert html =~ organization.public_id
    assert html =~ "1"
    assert html =~ "agentic assistants"

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert has_element?(view, "h1", "Sambil Caracas")
    assert html =~ "Tenant memberships"
    assert html =~ "Anchor Store"
    assert html =~ tenant.public_id
    assert html =~ "https://sambil.example.com"
    assert html =~ "widget tokens"
    refute html =~ "aapv_"
    refute html =~ "aap_org_wgt_"
  end

  test "owner can add and disable tenant memberships with audit events", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Membership Store")
    organization = organization_fixture(name: "Membership Group")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert render_submit(view, "add_tenant", %{
             "membership" => %{
               "tenant_id" => tenant.id,
               "relationship_type" => "managed",
               "display_order" => "2"
             }
           }) =~ "Membership Store"

    [membership] = Organizations.list_memberships(organization)
    assert membership.relationship_type == "managed"
    assert membership.display_order == 2

    assert render_click(view, "remove_tenant", %{"tenant-id" => tenant.id}) =~ "disabled"

    [updated_membership] = Organizations.list_memberships(organization)
    assert updated_membership.status == "disabled"

    actions =
      Audit.list_events(target_type: "organization_tenant")
      |> Enum.map(& &1.action)

    assert "admin.organization_tenant.add" in actions
    assert "admin.organization_tenant.remove" in actions
  end

  test "owner can add and disable organization origins with audit events", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture(name: "Origin Group")

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert render_submit(view, "add_origin", %{
             "origin" => %{"origin" => "HTTPS://Org-Widget.Example.com/"}
           }) =~ "https://org-widget.example.com"

    [origin] = Organizations.list_origins(organization)

    assert render_click(view, "disable_origin", %{"id" => origin.id}) =~ "disabled"

    actions =
      Audit.list_events(target_type: "organization_origin")
      |> Enum.map(& &1.action)

    assert "admin.organization_origin.add" in actions
    assert "admin.organization_origin.disable" in actions
  end

  test "invalid organization origin keeps the operator in the workspace", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    html =
      render_submit(view, "add_origin", %{
        "origin" => %{"origin" => "https://example.com/path"}
      })

    assert html =~ "must be a valid http or https origin without a path"
    assert Organizations.list_origins(organization) == []
  end

  test "owner can manage organization widget settings and tokens safely", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture(name: "Widget Group")

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert html =~ "Organization widget tokens"
    refute html =~ "aap_org_wgt_"

    settings = OrganizationWidget.get_settings(organization)

    assert render_submit(view, "update_widget_settings", %{
             "widget_settings" => %{
               "assistant_id" => settings.assistant_id,
               "enabled" => "false",
               "launcher_label" => "Mall AI",
               "primary_color" => "#1f7a5a"
             }
           }) =~ "Organization widget settings saved."

    updated_settings = OrganizationWidget.get_settings(organization)
    refute updated_settings.enabled
    assert updated_settings.launcher_label == "Mall AI"
    assert updated_settings.primary_color == "#1F7A5A"

    html =
      render_submit(view, "update_widget_settings", %{
        "widget_settings" => %{
          "assistant_id" => updated_settings.assistant_id,
          "enabled" => "true",
          "launcher_label" => "Mall AI",
          "primary_color" => "#1F7A5A"
        }
      })

    assert html =~ "Organization widget settings saved."

    html =
      render_submit(view, "create_widget_key", %{
        "widget_key" => %{"name" => "Mall public widget"}
      })

    assert html =~ "New token"
    assert [raw_token] = Regex.run(~r/aap_org_wgt_[A-Za-z0-9_-]+/, html)
    assert html =~ "Mall public widget"

    [widget_key] = OrganizationWidget.list_keys(organization)
    assert widget_key.token_prefix == String.slice(raw_token, 0, 16)
    refute inspect(Audit.list_events(target_type: "organization_widget_key")) =~ raw_token

    html = render_click(view, "rotate_widget_key", %{"id" => widget_key.id})

    assert html =~ "Organization widget token rotated."
    assert [rotated_token] = Regex.run(~r/aap_org_wgt_[A-Za-z0-9_-]+/, html)
    refute rotated_token == raw_token

    [original_key, replacement_key] = OrganizationWidget.list_keys(organization)
    assert original_key.replaced_by_id == replacement_key.id

    html = render_click(view, "revoke_widget_key", %{"id" => replacement_key.id})

    assert html =~ "Organization widget token revoked."
    refute html =~ raw_token
    refute html =~ rotated_token

    revoked_key =
      Enum.find(OrganizationWidget.list_keys(organization), &(&1.id == replacement_key.id))

    assert revoked_key.status == "revoked"

    actions =
      Audit.list_events(target_type: "organization_widget_key")
      |> Enum.map(& &1.action)

    assert "admin.organization_widget_key.create" in actions
    assert "admin.organization_widget_key.rotate" in actions
    assert "admin.organization_widget_key.revoke" in actions

    settings_events =
      Audit.list_events(
        action: "admin.organization_widget_settings.update",
        target_type: "organization_widget_settings"
      )

    assert Enum.any?(settings_events, &(&1.metadata["organization_id"] == organization.id))
    refute inspect(settings_events) =~ "aap_org_wgt_"
  end

  test "owner can manage organization assistant expertise and knowledge scope", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Scope Store")
    organization = organization_fixture(name: "Assistant Group")
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert html =~ "Organization assistant"
    assert html =~ "Knowledge scope tenants"

    html =
      render_submit(view, "update_assistant", %{
        "assistant" => %{"name" => "Mall concierge", "status" => "disabled"}
      })

    assert html =~ "Organization assistant saved."
    assert Assistants.get_assistant!(assistant.id).status == "disabled"

    html =
      render_submit(view, "update_assistant", %{
        "assistant" => %{"name" => "Mall concierge", "status" => "active"}
      })

    assert html =~ "Mall concierge"
    assert Assistants.get_assistant!(assistant.id).status == "active"

    html =
      render_submit(view, "update_expertise", %{
        "expertise" => %{
          "enabled" => "true",
          "store_domain" => " Moda ",
          "customer_segments" => "Regalos\nEjecutivos",
          "jobs_to_be_done" => "Comprar regalos",
          "language_guidance" => "Usar terminos locales",
          "selection_dimensions" => "Talla\nColor",
          "disambiguation_policy" => "Preguntar talla si falta",
          "niche_boundaries" => "No inventar marcas",
          "operator_notes" => "Private admin note"
        }
      })

    assert html =~ "Organization assistant expertise saved."

    profile = assistant.id |> Assistants.get_assistant!() |> Assistants.get_expertise_profile()
    assert profile.enabled
    assert profile.store_domain == "Moda"
    assert profile.customer_segments == ["Regalos", "Ejecutivos"]

    html =
      render_submit(view, "add_scope_tenant", %{
        "scope_tenant" => %{"tenant_id" => tenant.id, "priority" => "3"}
      })

    assert html =~ "Knowledge scope tenant saved."
    assert html =~ "Scope Store"

    scope =
      assistant.id |> Assistants.get_assistant!() |> Assistants.get_default_knowledge_scope()

    [scope_tenant] = Assistants.list_scope_tenants(scope, status: "active")
    assert scope_tenant.tenant_id == tenant.id
    assert scope_tenant.priority == 3

    html = render_click(view, "remove_scope_tenant", %{"tenant-id" => tenant.id})

    assert html =~ "Knowledge scope tenant disabled."
    assert Assistants.list_knowledge_scope_tenant_ids(scope, status: "active") == []

    actions =
      Audit.list_events()
      |> Enum.map(& &1.action)

    assert "admin.organization_assistant.update" in actions
    assert "admin.organization_assistant_expertise.update" in actions
    assert "admin.organization_knowledge_scope_tenant.add" in actions
    assert "admin.organization_knowledge_scope_tenant.remove" in actions

    refute inspect(Audit.list_events(action: "admin.organization_assistant_expertise.update")) =~
             "Private admin note"
  end

  test "owner can run safe organization widget install diagnostics", %{conn: conn} do
    operator = operator_fixture()
    organization = organization_fixture(name: "Diagnostic Group")
    organization_origin_fixture(organization, origin: "https://mall.example.com")
    %{raw_token: raw_token} = organization_widget_key_fixture(organization)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/organizations/#{organization.id}")

    assert html =~ "Install diagnostics"

    html =
      render_submit(view, "diagnose_widget", %{
        "widget_diagnostic" => %{
          "organization_public_id" => organization.public_id,
          "origin" => "https://mall.example.com",
          "token" => raw_token
        }
      })

    assert html =~ "Diagnostic result"
    assert html =~ "Token is active"
    assert html =~ "Widget is enabled"
    refute html =~ raw_token

    [event] =
      Audit.list_events(
        action: "admin.organization_widget.diagnose",
        target_type: "organization_widget_diagnostic"
      )

    assert event.metadata["status"] == "ok"
    refute inspect(event.metadata) =~ raw_token
  end
end
