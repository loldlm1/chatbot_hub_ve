defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfilesTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Connections, ConnectionProfiles}

  defmodule NativeCatalog do
    def models(_) do
      callback = Process.get(:discovery_callback, fn -> :ok end)
      callback.()

      {:ok,
       [
         %{
           "slug" => "gpt-6-luna",
           "display_name" => "GPT-6-Luna",
           "visibility" => "list",
           "supports_parallel_tool_calls" => true,
           "supported_reasoning_levels" =>
             Process.get(:native_catalog_reasoning, [%{"effort" => "low"}, %{"effort" => "ultra"}]),
           "context_window" => Process.get(:native_catalog_capacity, 272_000),
           "base_instructions" => "PRIVATE-PROVIDER-INSTRUCTIONS",
           "access_token" => "PRIVATE-PROVIDER-TOKEN"
         }
       ]}
    end
  end

  test "native-shaped discovery is selectable and exposes only sanitized account model metadata",
       ctx do
    assert {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)
    assert {:ok, [public]} = Connections.list(ctx.ref, ctx.scope)

    assert [%{"slug" => "gpt-6-luna", "reasoning_efforts" => ["low"], "supports_tools" => true}] =
             public.catalog["models"]

    refute inspect(public) =~ "PRIVATE"

    assert {:ok, selected} =
             ConnectionProfiles.select(
               ctx.ref,
               ctx.scope,
               ctx.id,
               "storefront",
               "gpt-6-luna",
               "low"
             )

    assert selected.status == "pending_proof"

    assert {:error, :unsupported_reasoning} =
             ConnectionProfiles.select(
               ctx.ref,
               ctx.scope,
               ctx.id,
               "storefront",
               "gpt-6-luna",
               "ultra"
             )

    assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai)
  end

  test "unchanged rediscovery preserves a proof completed while catalog loading was in flight",
       ctx do
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProfileProof, ProviderConnection}
    {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)

    {:ok, _} =
      ConnectionProfiles.select(ctx.ref, ctx.scope, ctx.id, "storefront", "gpt-6-luna", "low")

    Process.put(:discovery_callback, fn ->
      c = Repo.get!(ProviderConnection, ctx.id)

      proof = %{
        "completed" => true,
        "auth_version" => c.auth_version,
        "selection_digest" =>
          Base.encode16(ProfileProof.digest(c.selections["storefront"]), case: :lower)
      }

      c
      |> Ecto.Changeset.change(status: "ready", proofs: %{"storefront" => proof})
      |> Repo.update!()
    end)

    assert {:ok, updated} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)
    assert updated.status == "ready"
    assert {:ok, _} = Connections.resolve(ctx.scope, :openai, "storefront")

    Process.delete(:discovery_callback)

    assert {:ok, changed} =
             ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, __MODULE__.Catalog)

    assert changed.selections == %{}
    assert changed.proofs == %{}
    assert changed.status == "pending_proof"
  end

  test "credential replacement during catalog loading rejects the old discovery result", ctx do
    Process.put(:discovery_callback, fn ->
      Connections.put_api_key(ctx.ref, ctx.scope, :openai, "REPLACEMENT")
    end)

    assert {:error, :stale_provider_registration} =
             ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)

    assert {:ok, [current]} = Connections.list(ctx.ref, ctx.scope)
    assert Map.get(current.catalog, "models", []) == []
  end

  test "a queued old credential version is rejected before any catalog request", ctx do
    {:ok, old} = Connections.snapshot(ctx.ref, ctx.scope, ctx.id)
    {:ok, _} = Connections.put_api_key(ctx.ref, ctx.scope, :openai, "REPLACEMENT")
    Process.put(:discovery_callback, fn -> flunk("stale discovery reached the provider") end)

    assert {:error, :stale_provider_registration} =
             ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog,
               expected_version: old.auth_version
             )
  end

  test "selecting a second profile preserves the proven profile's availability", ctx do
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProfileProof, ProviderConnection}
    {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, __MODULE__.Catalog)

    {:ok, _} =
      ConnectionProfiles.select(ctx.ref, ctx.scope, ctx.id, "storefront", "exact-model", "low")

    current = Repo.get!(ProviderConnection, ctx.id)

    proof = %{
      "completed" => true,
      "auth_version" => current.auth_version,
      "selection_digest" =>
        Base.encode16(ProfileProof.digest(current.selections["storefront"]), case: :lower)
    }

    current
    |> Ecto.Changeset.change(status: "ready", proofs: %{"storefront" => proof})
    |> Repo.update!()

    assert {:ok, updated} =
             ConnectionProfiles.select(ctx.ref, ctx.scope, ctx.id, "admin", "exact-model", "low")

    assert updated.status == "ready"
    assert {:ok, _} = Connections.resolve(ctx.scope, :openai, "storefront")
    assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai, "admin")
  end

  defmodule Catalog do
    def models(_),
      do:
        {:ok,
         [
           %{
             "slug" => "exact-model",
             "supports_tools" => true,
             "reasoning_efforts" => ["low"],
             "context_window" => 16_384
           }
         ]}
  end

  test "changed capacity or removed exact reasoning invalidates both selection and proof", ctx do
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ProfileProof, ProviderConnection}

    for change <- [:capacity, :reasoning] do
      Process.delete(:native_catalog_capacity)
      Process.delete(:native_catalog_reasoning)
      {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)

      {:ok, _} =
        ConnectionProfiles.select(ctx.ref, ctx.scope, ctx.id, "storefront", "gpt-6-luna", "low")

      current = Repo.get!(ProviderConnection, ctx.id)

      proof = %{
        "completed" => true,
        "auth_version" => current.auth_version,
        "selection_digest" =>
          Base.encode16(ProfileProof.digest(current.selections["storefront"]), case: :lower)
      }

      current
      |> Ecto.Changeset.change(status: "ready", proofs: %{"storefront" => proof})
      |> Repo.update!()

      case change do
        :capacity -> Process.put(:native_catalog_capacity, 32_000)
        :reasoning -> Process.put(:native_catalog_reasoning, [%{"effort" => "high"}])
      end

      assert {:ok, updated} =
               ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, NativeCatalog)

      assert updated.selections == %{}
      assert updated.proofs == %{}
      assert updated.status == "pending_proof"
      assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai)
    end
  end

  setup do
    token = Accounts.generate_user_session_token(operator_fixture())
    {:ok, ref} = Connections.owner_session(token)
    scope = {:tenant, tenant_fixture().id}
    {:ok, connection} = Connections.put_api_key(ref, scope, :openai, "PRIVATE")
    %{ref: ref, scope: scope, id: connection.id}
  end

  test "account discovery and explicit selection never manufacture a completed inference proof",
       ctx do
    assert {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, __MODULE__.Catalog)

    assert {:error, :unsupported_model} =
             ConnectionProfiles.select(ctx.ref, ctx.scope, ctx.id, "storefront", "latest", "low")

    assert {:ok, connection} =
             ConnectionProfiles.select(
               ctx.ref,
               ctx.scope,
               ctx.id,
               "storefront",
               "exact-model",
               "low"
             )

    assert connection.selections["storefront"]["model"] == "exact-model"
    assert connection.status == "pending_proof"
    assert {:error, :provider_unverified} = Connections.resolve(ctx.scope, :openai)
    refute inspect(connection) =~ "PRIVATE"
  end

  test "a revoked owner cannot discover or change a selection after mounting", ctx do
    Accounts.disable_user(Repo.get!(AgenticAssistantPlatformVe.Accounts.User, ctx.ref.owner_id))

    assert {:error, :unauthorized} =
             ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, __MODULE__.Catalog)

    assert {:error, :unauthorized} =
             ConnectionProfiles.select(
               ctx.ref,
               ctx.scope,
               ctx.id,
               "storefront",
               "exact-model",
               "low"
             )
  end
end
