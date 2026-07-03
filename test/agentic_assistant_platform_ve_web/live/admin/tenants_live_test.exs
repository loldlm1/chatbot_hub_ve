defmodule AgenticAssistantPlatformVeWeb.Admin.TenantsLiveTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.PruneMemoryWorker
  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Widget

  setup :restore_runtime_adoption_config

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
    assert has_element?(view, "section[aria-labelledby='llm-routing-title']")
    assert has_element?(view, "section[aria-labelledby='assistant-expertise-title']")
    assert has_element?(view, "section[aria-labelledby='effective-prompt-preview-title']")
    assert html =~ "Widget origins"
    assert html =~ "Widget experience"
    assert html =~ "LLM routing"
    assert html =~ "Workflow"
    assert html =~ "Planned answer"
    assert html =~ "Save widget experience"
    assert html =~ "Save LLM routing"
    assert html =~ "Ordered routes"
    refute html =~ "Native tool rounds"
    assert html =~ "Assistant expertise"
    assert html =~ "Effective prompt preview"
    assert html =~ "Context assembler contract"
    assert html =~ "Planner contract"
    assert html =~ "Final-answer contract"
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
    assert settings.llm_mode == "fake"
    assert settings.live_llm_routes == OpenRouterCatalog.default_route_ids()

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.widget_experience.update")
    assert event.metadata["position"] == "bottom_left"
    assert event.metadata["primary_color"] == "#1F7A5A"
    assert event.metadata["suggestion_count"] == 2
    refute Map.has_key?(event.metadata, "llm_mode")
    refute Map.has_key?(event.metadata, "live_llm_routes")
    refute inspect(event.metadata) =~ "cdn.example.com"
  end

  test "owner can update LLM routing with audit event", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Routing Store")
    scope = Tenants.scope_for_tenant(tenant)

    {:ok, view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert html =~ "Daily live attempt cap"
    assert html =~ "One shopper message can consume multiple LLM attempts"
    assert html =~ "paid routes may also be governed by daily cost budgets"

    html =
      render_submit(view, "update_llm_routing", %{
        "widget" => %{
          "llm_mode" => "live_openrouter",
          "prompt_budget_mode" => "16k",
          "planner_reasoning_effort" => "high",
          "final_answer_reasoning_min_effort" => "medium",
          "final_answer_reasoning_max_effort" => "high",
          "llm_response_retry_budget" => "0",
          "openrouter_provider_strategy" => "none",
          "live_llm_routes" =>
            "openrouter/google/gemma-4-26b-a4b-it\nopenrouter/google/gemma-4-26b-a4b-it\nopenrouter/openai/gpt-oss-120b",
          "live_llm_daily_attempt_limit" => "25"
        }
      })

    assert html =~ "LLM routing updated."
    assert {:ok, settings} = Widget.get_or_create_settings(scope)
    assert settings.llm_mode == "live_openrouter"
    assert settings.runtime_profile == "live_production_like"
    assert settings.workflow_contract == "planned_tool_answer"
    assert settings.prompt_budget_mode == "16k"
    assert settings.planner_reasoning_effort == "high"
    assert settings.final_answer_reasoning_min_effort == "medium"
    assert settings.final_answer_reasoning_max_effort == "high"
    assert settings.llm_response_retry_budget == 0
    assert settings.max_native_tool_rounds == 3
    assert settings.openrouter_provider_strategy == "none"

    assert settings.live_llm_routes == [
             "openrouter/google/gemma-4-26b-a4b-it",
             "openrouter/openai/gpt-oss-120b"
           ]

    assert settings.live_llm_daily_attempt_limit == 25

    [event] = Audit.list_events(tenant_id: tenant.id, action: "admin.llm_routing.update")
    assert event.metadata["llm_mode"] == "live_openrouter"
    assert event.metadata["workflow_contract"] == "planned_tool_answer"
    assert event.metadata["context_budget_mode"] == "16k"
    assert event.metadata["planner_reasoning_effort"] == "high"
    assert event.metadata["final_answer_reasoning_min_effort"] == "medium"
    assert event.metadata["final_answer_reasoning_max_effort"] == "high"
    assert event.metadata["llm_retry_budget"] == 0
    refute Map.has_key?(event.metadata, "max_native_tool_rounds")
    assert event.metadata["openrouter_provider_strategy"] == "none"
    assert event.metadata["ordered_route_count"] == 2

    assert event.metadata["live_llm_routes"] == [
             "openrouter/google/gemma-4-26b-a4b-it",
             "openrouter/openai/gpt-oss-120b"
           ]

    assert event.metadata["live_llm_daily_attempt_limit"] == 25
    refute Map.has_key?(event.metadata, "openrouter_model_fallbacks")
    refute Map.has_key?(event.metadata, "openrouter_fallback_provider_strategy")
  end

  test "owner sees invalid LLM route errors with submitted textarea preserved", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Invalid Route Store")
    scope = Tenants.scope_for_tenant(tenant)
    {:ok, settings} = Widget.get_or_create_settings(scope)
    original_routes = settings.live_llm_routes

    {:ok, view, _html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    submitted_routes = "missing/provider-model\nopenrouter/openai/gpt-oss-120b"

    html =
      render_submit(view, "update_llm_routing", %{
        "widget" => %{"live_llm_routes" => submitted_routes}
      })

    assert html =~ "has an invalid entry"
    assert html =~ "missing/provider-model"
    assert html =~ "openrouter/openai/gpt-oss-120b"
    assert {:ok, settings} = Widget.get_or_create_settings(scope)
    assert settings.live_llm_routes == original_routes
  end

  test "owner sees dynamic route admission copy and disabled selected routes", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Disabled Route Store")
    scope = Tenants.scope_for_tenant(tenant)
    route_id = validated_route!("example/tenant-disabled-route-ui")
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{
               live_llm_routes: [route_id, "openrouter/openai/gpt-oss-120b"]
             })

    {:ok, disabled} =
      OpenRouterCatalog.disable_model(String.replace_prefix(route_id, "openrouter/", ""))

    {:ok, _view, html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/settings")

    assert disabled.status == "disabled"
    assert html =~ "OpenRouter Models"
    assert html =~ "Some selected routes are no longer tenant-selectable."
    assert html =~ route_id
    assert html =~ "disabled"
    refute html =~ "#{disabled.label} - #{route_id}"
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
    assert html =~ "nicho_del_asistente"
    assert html =~ "politica_del_nicho"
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

  test "admin opens chat turn audit alongside tenant analytics without raw transcript leakage", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "Audit Store")
    scope = Tenants.scope_for_tenant(tenant)
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             AgenticAssistantPlatformVe.Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com y tengo una pocesa sucia",
               client_turn_id: "widget_turn_live_audit_123"
             )

    assert {:ok, turn} = AgenticAssistantPlatformVe.Chat.run_widget_turn(scope, turn)

    {:ok, _activity_view, activity_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/llm-operations")

    assert activity_html =~ "Reliability summary"
    assert activity_html =~ "Workflow phases"
    refute activity_html =~ "ana@example.com"

    {:ok, _audit_view, audit_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/turns/#{turn.public_id}")

    assert audit_html =~ "Turn workspace"
    assert audit_html =~ "Assistant response"
    assert audit_html =~ "Linked sanitized context"
    assert audit_html =~ "Prompt, workflow, and structured evidence"
    assert audit_html =~ "Strict schema"
    assert audit_html =~ "Workflow timeline"
    assert audit_html =~ "Platform runtime"
    assert audit_html =~ "[EMAIL]"
    refute audit_html =~ "ana@example.com"
  end

  test "tenant analytics do not infer AgentMemory participation from unrelated memory rows", %{
    conn: conn
  } do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "AgentMemory Activity Store")
    scope = Tenants.scope_for_tenant(tenant)
    session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, session, "PRIVATE_ACTIVITY_PAGE_MEMORY")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    assert {:ok, _attempt} =
             AgentMemory.create_reasoning_attempt(scope, memory_session, %{
               attempt_type: "memory_validation",
               status: "succeeded",
               provider: "fake",
               model: "fake:test",
               schema_name: "agent_memory.validation",
               schema_version: 1,
               schema_hash: :crypto.hash(:sha256, "schema"),
               input_hash: :crypto.hash(:sha256, "input"),
               output_hash: :crypto.hash(:sha256, "output"),
               sanitized_output: %{
                 "rejected_candidates" => [%{"content" => "PRIVATE_ACTIVITY_PAGE_REJECTION"}]
               },
               source_start_sequence: message.sequence,
               source_end_sequence: message.sequence,
               source_message_ids: [message.id],
               source_event_ids: [],
               input_tokens: 10,
               output_tokens: 3,
               latency_ms: 5,
               retention_policy: "audit_30d",
               expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day),
               metadata: %{"accepted_candidate_count" => 1, "quarantined_candidate_count" => 2}
             })

    assert {:ok, _job} = PruneMemoryWorker.enqueue(%{"tenant_id" => scope.tenant_id})

    {:ok, _activity_view, activity_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/llm-operations")

    assert activity_html =~ "No LLM analytics yet"
    refute activity_html =~ "memory_validation"
    refute activity_html =~ "fake/fake:test"
    refute activity_html =~ "PruneMemoryWorker"

    refute activity_html =~ "PRIVATE_ACTIVITY_PAGE_MEMORY"
    refute activity_html =~ "PRIVATE_ACTIVITY_PAGE_REJECTION"
  end

  test "admin opens chat session audit with AgentMemory summary context", %{conn: conn} do
    operator = operator_fixture()
    tenant = tenant_fixture(name: "AgentMemory Audit Store")
    scope = Tenants.scope_for_tenant(tenant)
    enable_assignment_runtime!(scope)
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             AgenticAssistantPlatformVe.Chat.start_widget_turn(
               scope,
               session.public_id,
               "Mi correo ana@example.com y necesito limpiar una pocesa",
               client_turn_id: "widget_session_live_audit_123"
             )

    assert {:ok, _turn} = AgenticAssistantPlatformVe.Chat.run_widget_turn(scope, turn)

    messages = AgenticAssistantPlatformVe.Chat.list_recent_messages(scope, session)
    {:ok, memory_session} = AgentMemory.upsert_session(scope, session)

    assert {:ok, _summary} =
             AgentMemory.create_session_summary(scope, memory_session, %{
               summary_type: "current_state",
               status: "current",
               content_redacted: "Resumen [EMAIL] de la consulta sobre limpieza de pocesa.",
               summary_token_estimate: 14,
               source_start_sequence: 1,
               source_end_sequence: 2,
               source_message_ids: Enum.map(messages, & &1.id),
               privacy_class: "derived",
               retention_policy: "rolling_30d",
               metadata: %{"schema_name" => "agent_memory_summary", "schema_version" => "v1"}
             })

    {:ok, _session_view, session_html} =
      conn
      |> log_in_operator(operator)
      |> live(~p"/admin/tenants/#{tenant.id}/conversations/#{session.public_id}")

    assert session_html =~ "Session workspace"
    assert session_html =~ "Context budget"
    assert session_html =~ "Retained conversation context"
    assert session_html =~ "Memory and runtime summary"
    assert session_html =~ "Raw safe session metadata"
    assert session_html =~ "Full transcript export"
    assert session_html =~ "Unavailable"
    assert session_html =~ "Resumen [EMAIL]"
    assert session_html =~ "8k"
    assert session_html =~ "[EMAIL]"
    refute session_html =~ "ana@example.com"
  end

  defp validated_route!(model_id) do
    model_id = "#{model_id}-#{System.unique_integer([:positive])}"

    {:ok, model} =
      OpenRouterCatalog.add_model(model_id,
        enqueue_validation?: false,
        label: "Validated #{model_id}",
        capabilities: %{
          "reasoning" => true,
          "tools" => true,
          "tool_choice" => true,
          "structured_outputs" => true,
          "response_format" => true
        }
      )

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)
    "openrouter/#{validated.model_id}"
  end
end
