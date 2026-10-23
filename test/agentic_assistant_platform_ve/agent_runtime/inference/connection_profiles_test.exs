defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfilesTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Connections, ConnectionProfiles}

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

  setup do
    token = Accounts.generate_user_session_token(operator_fixture())
    {:ok, ref} = Connections.owner_session(token)
    scope = {:tenant, tenant_fixture().id}
    {:ok, connection} = Connections.put_api_key(ref, scope, :openai, "PRIVATE")
    %{ref: ref, scope: scope, id: connection.id}
  end

  test "account discovery and explicit selection never manufacture a completed inference proof",
       ctx do
    assert {:ok, _} = ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, Catalog)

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
             ConnectionProfiles.discover(ctx.ref, ctx.scope, ctx.id, Catalog)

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
