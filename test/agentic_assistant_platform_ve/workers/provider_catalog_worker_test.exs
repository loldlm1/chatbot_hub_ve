defmodule AgenticAssistantPlatformVe.Workers.ProviderCatalogWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Connections
  alias AgenticAssistantPlatformVe.Workers.ProviderCatalogWorker

  defmodule Catalog do
    def models(_) do
      if callback = Process.get(:catalog_worker_callback), do: callback.()

      {:ok,
       [
         %{
           "slug" => "exact",
           "supports_tools" => true,
           "reasoning_efforts" => ["low"],
           "context_window" => 32_000
         }
       ]}
    end
  end

  setup do
    user = operator_fixture()
    token = Accounts.generate_user_session_token(user)
    {:ok, ref} = Connections.owner_session(token)
    scope = {:tenant, tenant_fixture().id}
    {:ok, connection} = Connections.put_api_key(ref, scope, :openai, "PRIVATE")
    {:ok, job} = ProviderCatalogWorker.enqueue(ref, connection)
    %{ref: ref, scope: scope, id: connection.id, job: Repo.reload!(job), token: token}
  end

  test "queued credential version reaches discovery and cannot read a replacement account", ctx do
    {:ok, _} = Connections.put_api_key(ctx.ref, ctx.scope, :openai, "REPLACEMENT")
    Process.put(:catalog_worker_callback, fn -> flunk("stale job reached the provider") end)

    assert {:cancel, :provider_discovery_unavailable} =
             ProviderCatalogWorker.perform(ctx.job, Catalog)

    assert {:ok, [current]} = Connections.list(ctx.ref, ctx.scope)
    assert current.catalog["models"] == []
  end

  test "current authorized job persists safe discovered choices but never supplies inference proof",
       ctx do
    assert :ok = ProviderCatalogWorker.perform(ctx.job, Catalog)
    assert {:ok, [current]} = Connections.list(ctx.ref, ctx.scope)
    assert [%{"slug" => "exact"}] = current.catalog["models"]
    assert current.status == "pending_proof"
    assert current.proofs == %{}
    refute inspect(ctx.job.args) =~ "PRIVATE"
    Accounts.delete_user_session_token(ctx.token)
    Process.put(:catalog_worker_callback, fn -> flunk("revoked job reached the provider") end)

    assert {:cancel, :provider_discovery_unavailable} =
             ProviderCatalogWorker.perform(ctx.job, Catalog)
  end
end
