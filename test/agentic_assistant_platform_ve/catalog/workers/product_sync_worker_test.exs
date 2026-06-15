defmodule AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import Mox

  alias AgenticAssistantPlatformVe.Catalog.Workers.ProductSyncWorker

  setup :verify_on_exit!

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

  test "uses encrypted connection credential without storing it in job args" do
    scope = scope_fixture()
    raw_token = "test-encrypted-sync-token-value"
    setting = connection_setting_fixture(scope, raw_credential: raw_token)

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn connection,
                                                                                 _opts ->
      assert connection.token == raw_token
      {:ok, product_page([])}
    end)

    job = %Oban.Job{
      args: %{"tenant_id" => scope.tenant_id, "connection_setting_id" => setting.id}
    }

    assert :ok = ProductSyncWorker.perform(job)
    refute inspect(job.args) =~ raw_token
  end

  test "supports env fallback and cancels safely when missing" do
    scope = scope_fixture()
    System.put_env("TEST_ECOMMERCE_RUNTIME_TOKEN", "test-runtime-sync-token-value")

    {:ok, setting} =
      AgenticAssistantPlatformVe.Ecommerce.create_connection_setting(scope, %{
        name: "Env Sync Store",
        provider: "custom",
        base_url: "https://store.example.com",
        settings: %{"runtime_env_var" => "TEST_ECOMMERCE_RUNTIME_TOKEN"}
      })

    expect(AgenticAssistantPlatformVe.Ecommerce.MockProvider, :list_products, fn connection,
                                                                                 _opts ->
      assert connection.token == "test-runtime-sync-token-value"
      {:ok, product_page([])}
    end)

    job = %Oban.Job{
      args: %{"tenant_id" => scope.tenant_id, "connection_setting_id" => setting.id}
    }

    assert :ok = ProductSyncWorker.perform(job)

    System.delete_env("TEST_ECOMMERCE_RUNTIME_TOKEN")

    assert {:cancel, "missing_credential"} = ProductSyncWorker.perform(job)
  end
end
