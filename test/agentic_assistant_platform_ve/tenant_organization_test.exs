defmodule AgenticAssistantPlatformVe.TenantOrganizationTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Catalog, Organizations, Providers, RAG, Tenants}

  test "a tenant has at most one explicit organization without silent reassignment" do
    scope = scope_fixture()
    one = organization_fixture()
    two = organization_fixture()
    assert {:ok, assigned} = Organizations.assign_tenant(one, scope)
    assert Map.get(assigned, :organization_id) == one.id
    assert {:ok, again} = Organizations.assign_tenant(one, scope)
    assert again.id == assigned.id
    assert {:error, :already_assigned} = Organizations.assign_tenant(two, scope)
    assert Enum.map(Organizations.list_tenants(one), & &1.id) == [scope.tenant_id]
    assert Organizations.list_tenants(two) == []
    assert Map.get(Tenants.get_tenant!(scope.tenant_id), :organization_id) == one.id
  end

  test "organization grouping cannot inherit another tenant's retrieval or provider authority" do
    organization = organization_fixture()
    one = scope_fixture()
    two = scope_fixture()
    assert {:ok, _} = Organizations.assign_tenant(organization, one)
    assert {:ok, _} = Organizations.assign_tenant(organization, two)
    setting = connection_setting_fixture(two)

    {:ok, {:inserted, _}} =
      Catalog.upsert_product(two, setting, ecommerce_product(name: "Producto secreto sintético"))

    {:ok, _} =
      Providers.connect(two, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-secret"
      })

    assert {:error, :not_found} = Providers.model(one, :primary)

    assert {:ok, %{results: []}} =
             RAG.retrieve_products(one, "producto secreto", use_embeddings: false, trace: false)

    assert {:ok, %{results: [_]}} =
             RAG.retrieve_products(two, "producto secreto", use_embeddings: false, trace: false)
  end

  test "assignment rechecks both persisted identities and active status" do
    organization = organization_fixture()
    scope = scope_fixture()

    assert {:error, :forbidden} =
             Organizations.assign_tenant(%{organization | public_id: "org_foreign"}, scope)

    assert {:error, :not_found} =
             Organizations.assign_tenant(organization, %{scope | tenant_public_id: "ten_foreign"})

    {:ok, _} = Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{status: "suspended"})
    assert {:error, :tenant_inactive} = Organizations.assign_tenant(organization, scope)
  end
end
