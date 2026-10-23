defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfilesTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import AgenticAssistantPlatformVe.AccountsFixtures
  import AgenticAssistantPlatformVe.TenantsFixtures
  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Connections, ConnectionProfiles}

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
