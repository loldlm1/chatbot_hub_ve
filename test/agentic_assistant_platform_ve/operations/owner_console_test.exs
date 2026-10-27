defmodule AgenticAssistantPlatformVe.Operations.OwnerConsoleTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  alias AgenticAssistantPlatformVe.{Accounts, ApiKeys, Audit, Organizations, Tenants}
  alias AgenticAssistantPlatformVe.Operations.OwnerConsole
  alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}

  setup do
    owner = operator_fixture()
    tenant = tenant_fixture()
    %{owner: owner, tenant: tenant, scope: Tenants.scope_for_tenant(tenant)}
  end

  test "display metadata cannot mass-assign status or settings", %{owner: owner, tenant: tenant} do
    assert {:error, :invalid_request} =
             OwnerConsole.update_store(owner.id, tenant.public_id, %{
               "name" => "Changed",
               "status" => "disabled"
             })

    assert Tenants.get_tenant(tenant.id).status == "active"

    assert {:ok, _} =
             OwnerConsole.update_store(owner.id, tenant.public_id, %{"name" => "Changed"})

    assert Tenants.get_tenant(tenant.id).name == "Changed"

    assert [%{metadata: %{"outcome" => "succeeded"}} | _] =
             Audit.list_events(tenant_id: tenant.id)

    refute inspect(Enum.map(Audit.list_events(tenant_id: tenant.id), & &1.metadata)) =~ "Changed"
  end

  test "fresh owner and active tenant are required for mutations", %{owner: owner, tenant: tenant} do
    {:ok, _} = Tenants.disable_tenant(tenant)

    assert {:error, :tenant_inactive} =
             OwnerConsole.update_store(owner.id, tenant.public_id, %{"name" => "Changed"})

    {:ok, _} = Accounts.disable_user(owner)
    assert {:error, :forbidden} = OwnerConsole.setup(owner.id, tenant.public_id)
  end

  test "setup GET projects closed fields and creates no profile or jobs", %{
    owner: owner,
    tenant: tenant
  } do
    before_jobs = Repo.aggregate(Oban.Job, :count)
    assert {:ok, data} = OwnerConsole.setup(owner.id, tenant.public_id)
    assert data.store.public_id == tenant.public_id
    assert data.profile.enabled == false
    refute Map.has_key?(data.store, :settings)
    assert Tenants.get_assistant_profile(Tenants.scope_for_tenant(tenant)) == nil
    assert Repo.aggregate(Oban.Job, :count) == before_jobs
  end

  test "expertise preserves false and enforces bounded lines", %{
    owner: owner,
    tenant: tenant,
    scope: scope
  } do
    attrs = %{
      "enabled" => "false",
      "store_domain" => "Cycling",
      "customer_segments" => "Beginners\nCommuters"
    }

    assert {:ok, _} = OwnerConsole.update_profile(owner.id, tenant.public_id, attrs)
    profile = Tenants.get_assistant_profile(scope)
    assert profile.enabled == false
    assert profile.customer_segments == ["Beginners", "Commuters"]

    assert {:error, _} =
             OwnerConsole.update_profile(owner.id, tenant.public_id, %{
               "customer_segments" => Enum.join(1..9, "\n")
             })

    assert {:error, :invalid_request} =
             OwnerConsole.update_profile(owner.id, tenant.public_id, %{"tenant_id" => "3"})
  end

  test "status projects configured providers and commerce without credentials or dispatch", %{
    owner: owner,
    tenant: tenant,
    scope: scope
  } do
    alias AgenticAssistantPlatformVe.Providers
    before_jobs = Repo.aggregate(Oban.Job, :count)

    {:ok, _} =
      Providers.connect(
        scope,
        %{role: "primary", provider: "openai", auth_mode: "api_key", model: "safe-model"},
        %{api_key: "synthetic-provider-secret"}
      )

    connection_setting_fixture(scope, %{
      raw_credential: "synthetic-commerce-secret",
      credential_hint: "private-hint",
      settings: %{private_detail: "private-setting"}
    })

    {:ok, data} = OwnerConsole.setup(owner.id, tenant.public_id)
    assert [%{provider: "openai", enabled: true, state: "ready"}] = data.providers
    assert [%{credential_configured: true}] = data.connections
    refute inspect(data) =~ "synthetic-provider-secret"
    refute inspect(data) =~ "synthetic-commerce-secret"
    refute inspect(data) =~ "private-hint"
    refute inspect(data) =~ "private-setting"
    refute inspect(data) =~ "account_fingerprint"
    assert Repo.aggregate(Oban.Job, :count) == before_jobs
  end

  test "malformed activity types and cursors fail closed", %{owner: owner, tenant: tenant} do
    assert {:error, :invalid_request} =
             OwnerConsole.activity(owner.id, tenant.public_id, %{"from" => %{}})

    bad =
      Jason.encode!(%{"at" => %{}, "id" => Ecto.UUID.generate()})
      |> Base.url_encode64(padding: false)

    assert {:error, :invalid_request} =
             OwnerConsole.activity(owner.id, tenant.public_id, %{"cursor" => bad})
  end

  test "organization grouping is assigned once without scope inheritance", %{
    owner: owner,
    tenant: tenant
  } do
    a = organization_fixture()
    b = organization_fixture()

    assert {:ok, _} =
             OwnerConsole.assign_organization(owner.id, tenant.public_id, %{
               "organization_public_id" => a.public_id
             })

    assert {:error, :already_assigned} =
             OwnerConsole.assign_organization(owner.id, tenant.public_id, %{
               "organization_public_id" => b.public_id
             })

    assert Tenants.get_tenant(tenant.id).organization_id == a.id

    assert {:ok, _} =
             OwnerConsole.create_organization(owner.id, tenant.public_id, %{
               "name" => "A grouping",
               "kind" => "other"
             })

    assert Organizations.get_organization(a.id).status == "active"
  end

  test "origin IDs cannot escape the selected tenant", %{
    owner: owner,
    tenant: tenant,
    scope: scope
  } do
    other = tenant_fixture()
    other_scope = Tenants.scope_for_tenant(other)
    {:ok, foreign} = Tenants.add_origin(other_scope, %{origin: "https://foreign.example"})

    assert {:error, :not_found} =
             OwnerConsole.disable_origin(
               owner.id,
               tenant.public_id,
               Integer.to_string(foreign.id)
             )

    assert Tenants.origin_allowed?(other_scope, foreign.origin)

    assert {:ok, _} =
             OwnerConsole.add_origin(owner.id, tenant.public_id, %{
               "origin" => "https://SHOP.example:443/"
             })

    assert Tenants.origin_allowed?(scope, "https://shop.example")

    assert {:error, _} =
             OwnerConsole.add_origin(owner.id, tenant.public_id, %{
               "origin" => "https://shop.example/path"
             })
  end

  test "purpose keys disclose once and rotation requires separate revocation", %{
    owner: owner,
    tenant: tenant,
    scope: scope
  } do
    attrs = %{"name" => "Storefront", "purpose" => "widget_chat", "expires_at" => ""}
    {:ok, _} = Tenants.add_origin(scope, %{origin: "https://shop.example"})
    assert {:ok, result} = OwnerConsole.create_key(owner.id, tenant.public_id, attrs)

    assert {:ok, _} =
             ApiKeys.verify_widget_token(
               tenant.public_id,
               result.raw_token,
               "https://shop.example"
             )

    assert {:ok, replacement} =
             OwnerConsole.rotate_key(owner.id, tenant.public_id, Integer.to_string(result.key.id))

    assert ApiKeys.get_key(scope, result.key.id).status == "active"
    assert replacement.key.id != result.key.id

    assert {:error, :invalid_request} =
             OwnerConsole.rotate_key(owner.id, tenant.public_id, Integer.to_string(result.key.id))

    assert {:ok, _} =
             OwnerConsole.revoke_key(owner.id, tenant.public_id, Integer.to_string(result.key.id))

    assert ApiKeys.get_key(scope, result.key.id).status == "revoked"
    {:ok, data} = OwnerConsole.setup(owner.id, tenant.public_id)
    refute inspect(data) =~ result.raw_token
    refute inspect(data) =~ "token_digest"
    refute inspect(Audit.list_events(tenant_id: tenant.id)) =~ replacement.raw_token
  end

  test "foreign and admin keys cannot be rotated into browser authority", %{
    owner: owner,
    tenant: tenant,
    scope: scope
  } do
    {:ok, admin} = ApiKeys.create_key(scope, "admin", %{name: "Private admin"})

    assert {:error, :invalid_request} =
             OwnerConsole.rotate_key(
               owner.id,
               tenant.public_id,
               Integer.to_string(admin.api_key.id)
             )

    other = tenant_fixture()

    {:ok, foreign} =
      ApiKeys.create_key(Tenants.scope_for_tenant(other), "widget", %{name: "Foreign"})

    assert {:error, :not_found} =
             OwnerConsole.revoke_key(
               owner.id,
               tenant.public_id,
               Integer.to_string(foreign.api_key.id)
             )

    assert {:error, :invalid_request} =
             OwnerConsole.create_key(owner.id, tenant.public_id, %{
               "name" => "Escalation",
               "purpose" => "admin"
             })
  end

  test "valid maximum-length key names remain rotatable across replacements", %{
    owner: owner,
    tenant: tenant
  } do
    name = String.duplicate("n", 160)

    assert {:ok, created} =
             OwnerConsole.create_key(owner.id, tenant.public_id, %{
               "name" => name,
               "purpose" => "widget_chat"
             })

    assert {:ok, first} =
             OwnerConsole.rotate_key(
               owner.id,
               tenant.public_id,
               Integer.to_string(created.key.id)
             )

    assert first.key.name == name

    assert {:ok, second} =
             OwnerConsole.rotate_key(owner.id, tenant.public_id, Integer.to_string(first.key.id))

    assert second.key.name == name
    assert second.key.id != first.key.id
  end

  test "activity preserves nullable exact costs and separates tenants", %{
    owner: owner,
    tenant: tenant
  } do
    run = insert_run(tenant.id)
    insert_request(run, %{provider_cost: nil})
    insert_request(run, %{ordinal: 2, provider_cost: Decimal.new("0"), total_tokens: 0})

    insert_request(run, %{
      ordinal: 3,
      provider_cost: Decimal.new("0.000000123456"),
      cost_currency: "USD"
    })

    other = tenant_fixture()
    insert_request(insert_run(other.id), %{model: "private-other-model"})
    assert {:ok, data} = OwnerConsole.activity(owner.id, tenant.public_id, %{})
    assert Enum.any?(data.requests, &is_nil(&1.provider_cost))
    assert Enum.any?(data.requests, &(&1.provider_cost == "0" && &1.total_tokens == 0))
    assert Enum.any?(data.requests, &(&1.provider_cost == "0.000000123456"))
    refute inspect(data) =~ "private-other-model"
    refute inspect(data) =~ "config_hash"
    assert data.quota == nil

    assert {:error, :invalid_request} =
             OwnerConsole.activity(owner.id, tenant.public_id, %{"status" => "anything-private"})
  end

  defp insert_run(tenant_id) do
    %Run{}
    |> Run.changeset(%{
      tenant_id: tenant_id,
      session_public_id: "chat_sess_test",
      turn_public_id: "chat_turn_" <> Ecto.UUID.generate(),
      attempt: 1,
      config_hash: String.duplicate("a", 64)
    })
    |> Repo.insert!()
  end

  defp insert_request(run, attrs) do
    %RunRequest{}
    |> RunRequest.changeset(
      Map.merge(
        %{
          run_id: run.id,
          tenant_id: run.tenant_id,
          ordinal: 1,
          connection_id: Ecto.UUID.generate(),
          provider: "openrouter",
          model: "safe-model",
          purpose: "answer",
          status: "completed",
          dispatched_at: DateTime.utc_now(),
          completed_at: DateTime.utc_now()
        },
        attrs
      )
    )
    |> Repo.insert!()
  end
end
