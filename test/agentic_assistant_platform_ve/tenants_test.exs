defmodule AgenticAssistantPlatformVe.TenantsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  describe "tenants" do
    test "create_tenant/1 creates a tenant with a generated public id" do
      assert {:ok, %Tenant{} = tenant} =
               Tenants.create_tenant(%{
                 name: "Acme Store",
                 settings: %{"locale" => "es-VE"},
                 tier: "growth"
               })

      assert tenant.name == "Acme Store"
      assert tenant.status == "active"
      assert tenant.tier == "growth"
      assert tenant.settings == %{"locale" => "es-VE"}
      assert tenant.public_id =~ ~r/^ten_[A-Za-z0-9_-]+$/
    end

    test "create_tenant/1 does not accept caller supplied public ids" do
      assert {:ok, tenant} =
               Tenants.create_tenant(%{
                 name: "Protected Store",
                 public_id: "ten_attacker"
               })

      assert tenant.public_id != "ten_attacker"
      assert tenant.public_id =~ ~r/^ten_[A-Za-z0-9_-]+$/
    end

    test "create_tenant/1 validates required fields, status, and tier" do
      assert {:error, changeset} =
               Tenants.create_tenant(%{
                 name: "",
                 status: "unknown",
                 tier: "vip"
               })

      assert "can't be blank" in errors_on(changeset).name
      assert "is invalid" in errors_on(changeset).status
      assert "is invalid" in errors_on(changeset).tier
    end

    test "tenant public ids are unique" do
      tenant = tenant_fixture()

      changeset =
        Tenant.system_changeset(%Tenant{}, %{
          name: "Duplicate Tenant",
          public_id: tenant.public_id
        })

      assert {:error, changeset} = Repo.insert(changeset)
      assert "has already been taken" in errors_on(changeset).public_id
    end

    test "list_tenants/1, get_tenant!/1, and get_tenant_by_public_id/1 return tenant records" do
      tenant = tenant_fixture(name: "A Store", tier: "starter")
      disabled_tenant = tenant_fixture(name: "B Store", status: "disabled", tier: "enterprise")

      assert Enum.map(Tenants.list_tenants(), & &1.id) == [tenant.id, disabled_tenant.id]
      assert Enum.map(Tenants.list_tenants(status: "active"), & &1.id) == [tenant.id]
      assert Tenants.get_tenant!(tenant.id).id == tenant.id
      assert Tenants.get_tenant_by_public_id(tenant.public_id).id == tenant.id
      assert Tenants.get_tenant_by_public_id("ten_missing") == nil
    end

    test "update_tenant/2 updates safe tenant fields" do
      tenant = tenant_fixture()

      assert {:ok, updated_tenant} =
               Tenants.update_tenant(tenant, %{
                 name: "Updated Store",
                 tier: "enterprise",
                 settings: %{"timezone" => "America/Caracas"}
               })

      assert updated_tenant.name == "Updated Store"
      assert updated_tenant.tier == "enterprise"
      assert updated_tenant.settings == %{"timezone" => "America/Caracas"}
    end

    test "disable_tenant/1 marks a tenant disabled instead of deleting it" do
      tenant = tenant_fixture()

      assert {:ok, disabled_tenant} = Tenants.disable_tenant(tenant)
      assert disabled_tenant.status == "disabled"
      assert Tenants.get_tenant!(tenant.id).status == "disabled"
    end

    test "change_tenant/2 returns a tenant changeset" do
      tenant = tenant_fixture()

      assert %Ecto.Changeset{} = changeset = Tenants.change_tenant(tenant, %{name: "Draft"})
      assert Ecto.Changeset.get_change(changeset, :name) == "Draft"
    end
  end

  describe "tenant scopes" do
    test "scope_for_tenant/1 builds trusted tenant identity" do
      tenant = tenant_fixture(tier: "growth")

      assert %Scope{} = scope = Tenants.scope_for_tenant(tenant)
      assert scope.tenant_id == tenant.id
      assert scope.tenant_public_id == tenant.public_id
      assert scope.status == "active"
      assert scope.tier == "growth"
      assert Scope.active?(scope)
    end

    test "fetch_scope_by_public_id/1 returns a scope or controlled not found error" do
      tenant = tenant_fixture()

      assert {:ok, scope} = Tenants.fetch_scope_by_public_id(tenant.public_id)
      assert scope.tenant_id == tenant.id
      assert {:error, :not_found} = Tenants.fetch_scope_by_public_id("ten_missing")
    end

    test "ensure_active_scope/1 rejects disabled and suspended tenants" do
      active_scope = scope_fixture()
      disabled_tenant = tenant_fixture(status: "disabled")
      suspended_tenant = tenant_fixture(status: "suspended")

      assert {:ok, ^active_scope} = Tenants.ensure_active_scope(active_scope)

      assert {:error, :tenant_inactive} =
               disabled_tenant |> Tenants.scope_for_tenant() |> Tenants.ensure_active_scope()

      assert {:error, :tenant_inactive} =
               suspended_tenant |> Tenants.scope_for_tenant() |> Tenants.ensure_active_scope()
    end
  end

  describe "tenant origins" do
    test "add_origin/2 stores a normalized origin scoped to the tenant" do
      scope = scope_fixture()

      assert {:ok, origin} =
               Tenants.add_origin(scope, %{
                 origin: "HTTPS://Store.Example.COM/",
                 tenant_id: -1
               })

      assert origin.tenant_id == scope.tenant_id
      assert origin.origin == "https://store.example.com"
      assert origin.status == "active"
    end

    test "add_origin/2 rejects invalid origins" do
      scope = scope_fixture()

      assert {:error, missing_scheme} = Tenants.add_origin(scope, %{origin: "store.example.com"})

      assert "must be a valid http or https origin without a path" in errors_on(missing_scheme).origin

      assert {:error, with_path} =
               Tenants.add_origin(scope, %{origin: "https://store.example.com/shop"})

      assert "must be a valid http or https origin without a path" in errors_on(with_path).origin
    end

    test "list_origins/1 only returns origins for the scoped tenant" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      origin_a = origin_fixture(scope_a, origin: "https://a.example.com")
      _origin_b = origin_fixture(scope_b, origin: "https://b.example.com")

      assert Tenants.list_origins(scope_a) == [origin_a]
    end

    test "origin_allowed?/2 only allows active origins for the scoped tenant" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      _origin_a = origin_fixture(scope_a, origin: "https://shared.example.com")
      _origin_b = origin_fixture(scope_b, origin: "https://other.example.com")

      assert Tenants.origin_allowed?(scope_a, "https://shared.example.com")
      assert Tenants.origin_allowed?(scope_a, "https://shared.example.com/")
      refute Tenants.origin_allowed?(scope_a, "https://other.example.com")
      refute Tenants.origin_allowed?(scope_a, "https://shared.example.com/path")
    end

    test "disable_origin/2 only disables origins for the scoped tenant" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      origin = origin_fixture(scope_a, origin: "https://store.example.com")

      assert {:error, :not_found} = Tenants.disable_origin(scope_b, origin.id)
      assert {:ok, disabled_origin} = Tenants.disable_origin(scope_a, origin.id)
      assert disabled_origin.status == "disabled"
      refute Tenants.origin_allowed?(scope_a, "https://store.example.com")
    end

    test "origins are unique per tenant and reusable across tenants" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()

      assert {:ok, _origin} = Tenants.add_origin(scope_a, %{origin: "https://shared.example.com"})
      assert {:ok, _origin} = Tenants.add_origin(scope_b, %{origin: "https://shared.example.com"})

      assert {:error, changeset} =
               Tenants.add_origin(scope_a, %{origin: "https://shared.example.com"})

      assert "has already been taken" in errors_on(changeset).origin
    end
  end

  describe "assistant profiles" do
    test "get_or_create_assistant_profile/1 creates one tenant-scoped default profile" do
      scope = scope_fixture()

      assert {:ok, %AssistantProfile{} = profile} = Tenants.get_or_create_assistant_profile(scope)
      refute profile.enabled
      assert profile.tenant_id == scope.tenant_id
      assert profile.jobs_to_be_done == []

      assert {:ok, same_profile} = Tenants.get_or_create_assistant_profile(scope)
      assert same_profile.id == profile.id
    end

    test "update_assistant_profile/3 normalizes structured guidance and enforces tenant isolation" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      {:ok, profile} = Tenants.get_or_create_assistant_profile(scope_a)

      assert {:ok, updated} =
               Tenants.update_assistant_profile(scope_a, profile, %{
                 enabled: true,
                 store_domain: " Ferreteria ",
                 jobs_to_be_done: [" obra liviana ", ""],
                 selection_dimensions: ["Prioriza medida y compatibilidad"],
                 niche_boundaries: ["No inferir compatibilidad sin datos"]
               })

      assert updated.enabled
      assert updated.store_domain == "Ferreteria"
      assert updated.jobs_to_be_done == ["obra liviana"]

      assert {:error, :not_found} =
               Tenants.update_assistant_profile(scope_b, updated, %{store_domain: "Wrong tenant"})
    end
  end
end
