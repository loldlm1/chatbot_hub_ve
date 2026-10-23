defmodule AgenticAssistantPlatformVe.WidgetTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings

  test "settings defaults preserve the public widget experience" do
    scope = scope_fixture()
    assert {:ok, %Settings{} = settings} = Widget.get_or_create_settings(scope)
    assert settings.tenant_id == scope.tenant_id
    assert settings.enabled
    assert settings.position == "bottom_right"
    assert settings.primary_color == "#0F8FA3"
    assert settings.launcher_label == "Asistente IA"
    assert settings.locale == "es-VE"
    assert {:ok, %{id: id}} = Widget.get_or_create_settings(scope)
    assert id == settings.id
  end

  test "cosmetic updates preserve validation and normalized values" do
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, updated} =
             Widget.update_settings(scope, settings, %{
               enabled: false,
               position: "bottom_left",
               primary_color: "#1f7a5a",
               launcher_label: "Soporte",
               welcome_message: "Hola, dime que necesitas.",
               input_placeholder: "Pregunta sobre productos...",
               suggested_prompts: ["Tienen delivery?", "Busco zapatos"],
               avatar_url: "https://cdn.example.com/avatar.png"
             })

    refute updated.enabled
    assert updated.position == "bottom_left"
    assert updated.primary_color == "#1F7A5A"
    assert updated.launcher_label == "Soporte"
    assert updated.suggested_prompts == ["Tienen delivery?", "Busco zapatos"]
    assert updated.avatar_url == "https://cdn.example.com/avatar.png"

    assert {:error, changeset} =
             Widget.update_settings(scope, updated, %{
               position: "top_right",
               primary_color: "orange",
               suggested_prompts: ~w(Uno Dos Tres Cuatro Cinco),
               avatar_url: "http://cdn.example.com/avatar.png"
             })

    assert "is invalid" in errors_on(changeset).position
    assert "has invalid format" in errors_on(changeset).primary_color
    assert "must include at most 4 prompts" in errors_on(changeset).suggested_prompts
    assert "must be an https URL" in errors_on(changeset).avatar_url
  end

  test "tenant settings cannot select execution profiles, providers, retry or reasoning" do
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, updated} =
             Widget.update_settings(scope, settings, %{
               llm_mode: "live_openrouter",
               runtime_profile: "untrusted",
               workflow_contract: "untrusted",
               live_llm_routes: ["untrusted/model"],
               max_native_tool_rounds: 999,
               planner_reasoning_effort: "high"
             })

    assert Map.take(Map.from_struct(updated), [
             :llm_mode,
             :runtime_profile,
             :workflow_contract,
             :live_llm_routes,
             :max_native_tool_rounds,
             :planner_reasoning_effort
           ]) == %{}
  end

  test "updates enforce tenant isolation" do
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:error, :not_found} =
             Widget.update_settings(scope_fixture(), settings, %{launcher_label: "Wrong tenant"})

    assert Widget.get_settings(scope).launcher_label == "Asistente IA"
  end

  test "public configuration has the exact supported keys and excludes private metadata" do
    scope = scope_fixture()
    widget_settings_fixture(scope, metadata: %{"private" => "hidden"})
    assert {:ok, config} = Widget.public_config(scope)

    assert Enum.sort(Map.keys(config)) ==
             Enum.sort(
               ~w(enabled position primary_color launcher_label welcome_message input_placeholder suggested_prompts locale tone avatar_url)a
             )

    assert config.suggested_prompts == [
             "Busco un producto especifico",
             "Que opciones me recomiendas?",
             "Necesito saber disponibilidad"
           ]

    refute inspect(config) =~ "hidden"
  end
end
