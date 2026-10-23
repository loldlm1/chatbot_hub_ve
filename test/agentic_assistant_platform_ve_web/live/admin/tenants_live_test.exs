defmodule AgenticAssistantPlatformVeWeb.Admin.TenantsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Widget

  test "owner creates a tenant with default widget settings and audit event", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants")

    assert html =~ "Create tenant"

    render_submit(view, "create_tenant", %{
      "tenant" => %{"name" => "New Admin Store", "status" => "active", "tier" => "growth"}
    })

    tenant = Enum.find(Tenants.list_tenants(tier: "growth"), &(&1.name == "New Admin Store"))
    assert tenant
    assert_redirect(view, ~p"/admin/tenants/#{tenant.id}")

    scope = Tenants.scope_for_tenant(tenant)
    assert Widget.get_settings(scope).launcher_label == "Asistente IA"

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.tenant.create")
    assert event.metadata["tier"] == "growth"
    refute inspect(event.metadata) =~ "token"
  end

  test "tenant creation validates input", %{conn: conn} do
    operator = operator_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants")

    html =
      render_submit(view, "create_tenant", %{
        "tenant" => %{"name" => "", "status" => "active", "tier" => "starter"}
      })

    assert html =~ "can&#39;t be blank" or html =~ "can't be blank"
    assert Tenants.list_tenants() == []
  end

  test "lists tenants and opens tenant details", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Admin Store")
    scope = Tenants.scope_for_tenant(tenant)
    origin_fixture(scope, origin: "https://store.example.com")

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants")

    assert html =~ "Admin Store"
    assert html =~ tenant.public_id

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}")

    assert html =~ "Open a tenant workspace"
    assert html =~ "Health by operational area"
    assert html =~ "Unknown means the system does not yet have enough evidence"
    refute html =~ "Save tenant"
    refute html =~ "Save widget experience"

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert has_element?(view, "h1", "Settings")
    assert has_element?(view, "section[aria-labelledby='tenant-settings-title']")
    assert has_element?(view, "section[aria-labelledby='widget-experience-title']")
    assert has_element?(view, "section[aria-labelledby='assistant-expertise-title']")
    assert html =~ "Widget origins"
    assert html =~ "Widget experience"
    assert html =~ "Save widget experience"
    refute html =~ "Native tool rounds"
    assert html =~ "Assistant expertise"
    assert html =~ "Usage observations"
    assert html =~ "Open calculator"
    assert html =~ "Tenant setup flow"
    assert html =~ "Use runtime env var"
    assert html =~ "https://store.example.com"
    assert html =~ "data-widget-token=&quot;YOUR_WIDGET_TOKEN&quot;"
    refute html =~ "openrouter_model_fallbacks"
    refute html =~ "OpenRouter fallback models"
  end

  test "owner can add and disable origins with audit events", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture()

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert render_submit(view, "add_origin", %{
             "origin" => %{"origin" => "https://new.example.com"}
           }) =~
             "https://new.example.com"

    [origin] = Tenants.list_origins(Tenants.scope_for_tenant(tenant))

    assert render_click(view, "disable_origin", %{"id" => origin.id}) =~ "disabled"

    actions =
      Audit.list_events(tenant_id: tenant.id)
      |> Enum.map(& &1.action)

    assert "admin.tenant_origin.add" in actions
    assert "admin.tenant_origin.disable" in actions
  end

  test "owner can update widget experience with audit event", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Widget Store")
    scope = Tenants.scope_for_tenant(tenant)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    html =
      render_submit(view, "update_widget_experience", %{
        "widget" => %{
          "enabled" => "true",
          "position" => "bottom_left",
          "primary_color" => "#1f7a5a",
          "launcher_label" => "Preguntanos",
          "welcome_message" => "Hola, te ayudo con la tienda.",
          "input_placeholder" => "Pregunta aqui...",
          "locale" => "es-VE",
          "tone" => "venezuelan_ecommerce_support",
          "avatar_url" => "https://cdn.example.com/avatar.png",
          "suggested_prompts" => "Tienen stock?\nCual recomiendas?"
        }
      })

    assert html =~ "Widget experience updated."
    assert {:ok, settings} = Widget.get_or_create_settings(scope)
    assert settings.position == "bottom_left"
    assert settings.primary_color == "#1F7A5A"
    assert settings.suggested_prompts == ["Tienen stock?", "Cual recomiendas?"]
    assert settings.avatar_url == "https://cdn.example.com/avatar.png"

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.widget_experience.update")
    assert event.metadata["position"] == "bottom_left"
    assert event.metadata["primary_color"] == "#1F7A5A"
    assert event.metadata["suggestion_count"] == 2
    refute Map.has_key?(event.metadata, "llm_mode")
    refute Map.has_key?(event.metadata, "live_llm_routes")
    refute inspect(event.metadata) =~ "cdn.example.com"
  end

  test "owner can update structured assistant expertise with safe audit metadata", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Expertise Store")
    scope = Tenants.scope_for_tenant(tenant)

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    html =
      render_submit(view, "update_assistant_profile", %{
        "assistant_profile" => %{
          "enabled" => "true",
          "store_domain" => "Ferreteria",
          "jobs_to_be_done" => "reparaciones del hogar\nobra liviana",
          "selection_dimensions" => "Distingue uso domestico de profesional",
          "niche_boundaries" => "No inferir compatibilidad sin datos"
        }
      })

    assert html =~ "Assistant expertise updated."
    profile = Tenants.get_assistant_profile(scope)
    assert profile.enabled
    assert profile.store_domain == "Ferreteria"
    assert profile.jobs_to_be_done == ["reparaciones del hogar", "obra liviana"]

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.assistant_profile.update")
    assert event.metadata["enabled"]
    assert event.metadata["job_count"] == 2
    refute inspect(event.metadata) =~ "Ferreteria"
  end

  test "owner can diagnose widget installs without storing the raw token", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Diagnostic Store")
    scope = Tenants.scope_for_tenant(tenant)
    origin_fixture(scope, origin: "https://store.example.com")
    %{api_key: api_key, raw_token: raw_token} = widget_key_fixture(scope)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert html =~ "Widget diagnostics"

    html =
      render_submit(view, "diagnose_widget", %{
        "diagnostic" => %{
          "origin" => "https://store.example.com",
          "widget_token" => raw_token
        }
      })

    assert html =~ "Widget install is valid."
    assert html =~ "Token status"
    assert html =~ "Token tenant"
    refute html =~ raw_token

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.widget_install.diagnose")
    assert event.metadata["status"] == "valid"
    assert event.metadata["origin"] == "https://store.example.com"
    refute Map.has_key?(event.metadata, "token_prefix")
    refute inspect(event.metadata) =~ raw_token
    refute inspect(event.metadata) =~ api_key.token_prefix
  end
end
