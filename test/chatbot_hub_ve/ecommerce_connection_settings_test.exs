defmodule ChatbotHubVe.EcommerceConnectionSettingsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Ecommerce.Connection
  alias ChatbotHubVe.Ecommerce.ConnectionSetting

  describe "connection settings" do
    test "creates and lists tenant-scoped e-commerce connection settings" do
      scope = scope_fixture()
      other_scope = scope_fixture()

      assert {:ok, %ConnectionSetting{} = setting} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Primary Store",
                 provider: "custom",
                 base_url: "https://store.example.com/",
                 credential_hint: "chv_int_1234"
               })

      assert setting.tenant_id == scope.tenant_id
      assert setting.base_url == "https://store.example.com"
      assert setting.auth_strategy == "bearer"

      assert [^setting] = Ecommerce.list_connection_settings(scope)
      assert [] = Ecommerce.list_connection_settings(other_scope)
      assert Ecommerce.get_connection_setting(other_scope, setting.id) == nil
    end

    test "updates and disables connection settings through tenant-scoped functions" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, name: "Primary Store")

      assert {:ok, updated} =
               Ecommerce.update_connection_setting(scope, setting, %{
                 name: "Updated Store",
                 base_url: "https://updated.example.com"
               })

      assert updated.name == "Updated Store"
      assert updated.base_url == "https://updated.example.com"

      assert {:ok, disabled} = Ecommerce.disable_connection_setting(scope, setting.id)
      assert disabled.status == "disabled"
    end

    test "rejects unsafe or invalid settings" do
      scope = scope_fixture()

      assert {:error, changeset} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Bad Store",
                 provider: "custom",
                 base_url: "store.example.com"
               })

      assert "must be an absolute http or https URL" in errors_on(changeset).base_url

      assert {:error, changeset} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Bad Secret Store",
                 provider: "custom",
                 base_url: "https://store.example.com",
                 settings: %{"token" => "raw-secret"}
               })

      assert "must not contain raw credentials or secrets" in errors_on(changeset).settings
    end

    test "does not expose raw runtime tokens through persisted settings or inspect output" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, credential_hint: "chv_int_abcd")

      refute Map.has_key?(Map.from_struct(setting), :token)
      refute Map.has_key?(Map.from_struct(setting), :token_digest)

      inspected = inspect(setting)

      assert inspected =~ "ConnectionSetting"
      assert inspected =~ "[REDACTED]"
      refute inspected =~ "raw-secret"
    end

    test "build_connection/4 uses explicit runtime tokens without persisting them" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, settings: %{"receive_timeout" => "1234"})
      raw_token = "chv_int_runtime_secret"

      assert {:ok, %Connection{} = connection} =
               Ecommerce.build_connection(scope, setting, raw_token, connect_timeout: 321)

      assert connection.scope.tenant_id == scope.tenant_id
      assert connection.base_url == setting.base_url
      assert connection.token == raw_token
      assert connection.receive_timeout == 1234
      assert connection.connect_timeout == 321

      refute inspect(connection) =~ raw_token

      reloaded = Ecommerce.get_connection_setting(scope, setting.id)
      refute inspect(reloaded) =~ raw_token
    end

    test "build_connection/4 rejects disabled or cross-tenant settings" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      setting = connection_setting_fixture(scope)

      assert {:error, :not_found} =
               Ecommerce.build_connection(other_scope, setting, "chv_int_runtime_secret")

      {:ok, disabled} = Ecommerce.disable_connection_setting(scope, setting.id)

      assert {:error, :connection_inactive} =
               Ecommerce.build_connection(scope, disabled, "chv_int_runtime_secret")
    end
  end
end
