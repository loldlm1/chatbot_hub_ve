defmodule AgenticAssistantPlatformVe.Ecommerce.CredentialsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.Credentials

  setup do
    previous_token = System.get_env("TEST_ECOMMERCE_RUNTIME_TOKEN")

    on_exit(fn ->
      if previous_token do
        System.put_env("TEST_ECOMMERCE_RUNTIME_TOKEN", previous_token)
      else
        System.delete_env("TEST_ECOMMERCE_RUNTIME_TOKEN")
      end
    end)

    :ok
  end

  test "resolves encrypted credentials for tenant-scoped active settings" do
    scope = scope_fixture()
    raw_token = "test-encrypted-source-owned-token"
    setting = connection_setting_fixture(scope, raw_credential: raw_token)

    assert {:ok, ^raw_token} = Credentials.resolve(scope, setting)
  end

  test "prefers encrypted credential over env fallback" do
    scope = scope_fixture()
    raw_token = "test-encrypted-source-owned-token"

    System.put_env("TEST_ECOMMERCE_RUNTIME_TOKEN", "test-runtime-env-token-value")

    setting =
      connection_setting_fixture(scope,
        raw_credential: raw_token,
        settings: %{"runtime_env_var" => "TEST_ECOMMERCE_RUNTIME_TOKEN"}
      )

    assert {:ok, ^raw_token} = Credentials.resolve(scope, setting)
  end

  test "supports explicit env fallback for external providers" do
    scope = scope_fixture()
    System.put_env("TEST_ECOMMERCE_RUNTIME_TOKEN", "test-runtime-env-token-value")

    assert {:ok, setting} =
             Ecommerce.create_connection_setting(scope, %{
               name: "Env Fallback Store",
               provider: "custom",
               base_url: "https://store.example.com",
               settings: %{"runtime_env_var" => "TEST_ECOMMERCE_RUNTIME_TOKEN"}
             })

    assert setting.credential_source == "runtime_env_var"
    assert {:ok, "test-runtime-env-token-value"} = Credentials.resolve(scope, setting)
  end

  test "returns safe typed errors for missing, disabled, and cross-tenant settings" do
    scope = scope_fixture()
    other_scope = scope_fixture()

    assert {:ok, missing} =
             Ecommerce.create_connection_setting(scope, %{
               name: "Disabled Missing Store",
               provider: "custom",
               base_url: "https://store.example.com",
               status: "disabled"
             })

    assert {:error, :connection_inactive} = Credentials.resolve(scope, missing)

    assert {:ok, env_missing} =
             Ecommerce.create_connection_setting(scope, %{
               name: "Missing Env Store",
               provider: "custom",
               base_url: "https://store.example.com",
               settings: %{"runtime_env_var" => "TEST_ECOMMERCE_RUNTIME_TOKEN"}
             })

    System.delete_env("TEST_ECOMMERCE_RUNTIME_TOKEN")

    assert {:error, :missing_credential} = Credentials.resolve(scope, env_missing)

    setting = connection_setting_fixture(scope, raw_credential: "test-encrypted-source-token")
    assert {:error, :not_found} = Credentials.resolve(other_scope, setting)
  end
end
