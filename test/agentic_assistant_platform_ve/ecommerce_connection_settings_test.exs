defmodule AgenticAssistantPlatformVe.EcommerceConnectionSettingsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Credentials

  describe "connection settings" do
    test "creates and lists tenant-scoped e-commerce connection settings" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      raw_token = "test-source-owned-ecommerce-token"

      assert {:ok, %ConnectionSetting{} = setting} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Primary Store",
                 provider: "custom",
                 source_store_id: "store_ve_1",
                 base_url: "https://store.example.com/",
                 credential_hint: "source-owned token",
                 raw_credential: raw_token
               })

      assert setting.tenant_id == scope.tenant_id
      assert setting.source_store_id == "store_ve_1"
      assert setting.base_url == "https://store.example.com"
      assert setting.auth_strategy == "bearer"
      assert setting.credential_source == "encrypted"
      assert setting.credential_status == "configured"
      assert setting.encrypted_credential == nil

      assert [^setting] = Ecommerce.list_connection_settings(scope)
      assert [] = Ecommerce.list_connection_settings(other_scope)
      assert Ecommerce.get_connection_setting(other_scope, setting.id) == nil
      assert {:ok, ^raw_token} = Credentials.resolve(scope, setting)

      assert {:ok, resolved} =
               Ecommerce.resolve_connection_setting_by_source_store(scope, "custom", "store_ve_1")

      assert resolved.id == setting.id

      assert {:error, :connection_not_found} =
               Ecommerce.resolve_connection_setting_by_source_store(
                 other_scope,
                 "custom",
                 "store_ve_1"
               )
    end

    test "updates and disables connection settings through tenant-scoped functions" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, name: "Primary Store")

      assert {:ok, updated} =
               Ecommerce.update_connection_setting(scope, setting, %{
                 name: "Updated Store",
                 source_store_id: "updated_store",
                 base_url: "https://updated.example.com"
               })

      assert updated.name == "Updated Store"
      assert updated.source_store_id == "updated_store"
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
                 base_url: "store.example.com",
                 raw_credential: "test-source-owned-ecommerce-token"
               })

      assert "must be an absolute http or https URL" in errors_on(changeset).base_url

      assert {:error, changeset} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Bad Secret Store",
                 provider: "custom",
                 base_url: "https://store.example.com",
                 raw_credential: "test-source-owned-ecommerce-token",
                 settings: %{"token" => "raw-secret"}
               })

      assert "must not contain raw credentials or secrets" in errors_on(changeset).settings
    end

    test "requires a credential for active connections without env fallback" do
      scope = scope_fixture()

      assert {:error, changeset} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Missing Credential Store",
                 provider: "custom",
                 base_url: "https://store.example.com"
               })

      assert "is required for active e-commerce connections" in errors_on(changeset).raw_credential
    end

    test "source store references are unique per active tenant/provider" do
      scope = scope_fixture()
      other_scope = scope_fixture()

      _setting =
        connection_setting_fixture(scope,
          provider: "custom",
          source_store_id: "store_1",
          name: "Primary Store"
        )

      assert {:error, changeset} =
               Ecommerce.create_connection_setting(scope, %{
                 name: "Duplicate Source Store",
                 provider: "custom",
                 source_store_id: "store_1",
                 base_url: "https://store.example.com",
                 raw_credential: "test-source-owned-ecommerce-token"
               })

      assert "has already been taken" in errors_on(changeset).source_store_id

      assert {:ok, _other_tenant_setting} =
               Ecommerce.create_connection_setting(other_scope, %{
                 name: "Other Tenant Source Store",
                 provider: "custom",
                 source_store_id: "store_1",
                 base_url: "https://store.example.com",
                 raw_credential: "test-source-owned-ecommerce-token"
               })
    end

    test "encrypts raw credentials and keeps public context results redacted" do
      scope = scope_fixture()
      raw_token = "test-source-owned-ecommerce-token"

      setting =
        connection_setting_fixture(scope,
          credential_hint: "source-owned token",
          raw_credential: raw_token
        )

      refute Map.has_key?(Map.from_struct(setting), :token)
      refute Map.has_key?(Map.from_struct(setting), :token_digest)
      assert setting.encrypted_credential == nil

      inspected = inspect(setting)

      assert inspected =~ "ConnectionSetting"
      assert inspected =~ "[REDACTED]"
      refute inspected =~ raw_token

      public_setting = Ecommerce.get_connection_setting(scope, setting.id)
      assert public_setting.encrypted_credential == nil
      refute inspect(public_setting) =~ raw_token

      %{rows: [[ciphertext]]} =
        Ecto.Adapters.SQL.query!(
          Repo,
          "SELECT encrypted_credential FROM ecommerce_connection_settings WHERE id = $1",
          [setting.id]
        )

      assert is_binary(ciphertext)
      refute ciphertext == raw_token
      assert {:ok, ^raw_token} = Credentials.resolve(scope, setting)
    end

    test "build_connection/4 uses explicit runtime tokens without persisting them" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, settings: %{"receive_timeout" => "1234"})
      raw_token = "aapv_int_runtime_secret"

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
               Ecommerce.build_connection(other_scope, setting, "aapv_int_runtime_secret")

      {:ok, disabled} = Ecommerce.disable_connection_setting(scope, setting.id)

      assert {:error, :connection_inactive} =
               Ecommerce.build_connection(scope, disabled, "aapv_int_runtime_secret")
    end

    test "updates preserve existing encrypted credential and rotation replaces it" do
      scope = scope_fixture()
      setting = connection_setting_fixture(scope, raw_credential: "test-original-token-value")

      assert {:ok, updated} =
               Ecommerce.update_connection_setting(scope, setting, %{
                 name: "Updated Store",
                 base_url: "https://updated.example.com"
               })

      assert {:ok, "test-original-token-value"} = Credentials.resolve(scope, updated)
      assert updated.credential_source == "encrypted"

      assert {:ok, rotated} =
               Ecommerce.update_connection_setting(scope, updated, %{
                 raw_credential: "test-rotated-token-value",
                 base_url: "https://updated.example.com"
               })

      assert {:ok, "test-rotated-token-value"} = Credentials.resolve(scope, rotated)
      assert rotated.credential_last_rotated_at
    end
  end
end
