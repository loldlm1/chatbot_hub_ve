defmodule ChatbotHubVe.WidgetTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Widget
  alias ChatbotHubVe.Widget.Settings

  describe "settings" do
    test "get_or_create_settings/1 creates deterministic defaults" do
      scope = scope_fixture()

      assert {:ok, %Settings{} = settings} = Widget.get_or_create_settings(scope)
      assert settings.tenant_id == scope.tenant_id
      assert settings.enabled
      assert settings.position == "bottom_right"
      assert settings.primary_color == "#D95A1B"
      assert settings.launcher_label == "Chatea con nosotros"
      assert settings.locale == "es-VE"

      assert {:ok, same_settings} = Widget.get_or_create_settings(scope)
      assert same_settings.id == settings.id
    end

    test "update_settings/3 updates safe widget fields" do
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
    end

    test "validates colors, positions, prompts, and avatar urls" do
      scope = scope_fixture()
      {:ok, settings} = Widget.get_or_create_settings(scope)

      assert {:error, changeset} =
               Widget.update_settings(scope, settings, %{
                 position: "top_right",
                 primary_color: "orange",
                 suggested_prompts: [
                   "Uno",
                   "Dos",
                   "Tres",
                   "Cuatro",
                   "Cinco"
                 ],
                 avatar_url: "http://cdn.example.com/avatar.png"
               })

      assert "is invalid" in errors_on(changeset).position
      assert "has invalid format" in errors_on(changeset).primary_color
      assert "must include at most 4 prompts" in errors_on(changeset).suggested_prompts
      assert "must be an https URL" in errors_on(changeset).avatar_url
    end

    test "update_settings/3 enforces tenant isolation" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      {:ok, settings_a} = Widget.get_or_create_settings(scope_a)

      assert {:error, :not_found} =
               Widget.update_settings(scope_b, settings_a, %{launcher_label: "Wrong tenant"})

      assert Widget.get_settings(scope_a).launcher_label == "Chatea con nosotros"
    end

    test "public_config/1 excludes internal ids and metadata" do
      scope = scope_fixture()
      widget_settings_fixture(scope, metadata: %{"private" => "hidden"})

      assert {:ok, config} = Widget.public_config(scope)
      assert config.launcher_label == "Chatea con nosotros"

      assert config.suggested_prompts == [
               "Estoy buscando un producto",
               "Necesito saber disponibilidad",
               "Quiero ayuda con una compra"
             ]

      refute Map.has_key?(config, :id)
      refute Map.has_key?(config, :tenant_id)
      refute Map.has_key?(config, :metadata)
    end
  end
end
