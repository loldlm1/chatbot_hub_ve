defmodule AgenticAssistantPlatformVe.OrganizationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant

  test "creates, lists, updates, and disables organizations" do
    assert {:ok, %Organization{} = organization} =
             Organizations.create_organization(%{
               name: "Sambil Mall",
               kind: "mall",
               status: "active"
             })

    assert organization.public_id =~ ~r/^org_/
    assert organization.name == "Sambil Mall"
    assert organization.kind == "mall"

    assert [listed] = Organizations.list_organizations(kind: "mall")
    assert listed.id == organization.id

    assert {:ok, organization} =
             Organizations.update_organization(organization, %{name: "Sambil Caracas"})

    assert organization.name == "Sambil Caracas"

    assert {:ok, organization} = Organizations.disable_organization(organization)
    assert organization.status == "disabled"
  end

  test "organization changesets validate input and constraints" do
    assert {:error, changeset} =
             Organizations.create_organization(%{name: "", status: "active", kind: "mall"})

    assert %{name: [_message]} = errors_on(changeset)

    assert {:error, changeset} =
             Organizations.create_organization(%{name: "Bad Kind", kind: "unknown"})

    assert %{kind: [_message]} = errors_on(changeset)
  end

  test "a tenant can belong to many organizations" do
    tenant = tenant_fixture(name: "Shared Store")
    mall = organization_fixture(name: "Mall Group")
    franchise = organization_fixture(name: "Franchise Group", kind: "franchise")

    assert {:ok, %OrganizationTenant{} = mall_membership} =
             Organizations.add_tenant(mall, tenant,
               relationship_type: "anchor",
               display_order: 1
             )

    assert {:ok, %OrganizationTenant{} = franchise_membership} =
             Organizations.add_tenant(franchise, tenant,
               relationship_type: "franchise",
               display_order: 2
             )

    assert mall_membership.organization_id == mall.id
    assert franchise_membership.organization_id == franchise.id

    assert [mall_tenant] = Organizations.list_tenants(mall)
    assert [franchise_tenant] = Organizations.list_tenants(franchise)
    assert mall_tenant.id == tenant.id
    assert franchise_tenant.id == tenant.id
  end

  test "duplicate membership reactivates and updates the existing row" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    assert {:ok, membership} =
             Organizations.add_tenant(organization, tenant, relationship_type: "member")

    assert {:ok, disabled} = Organizations.remove_tenant(organization, tenant.id)
    assert disabled.status == "disabled"

    assert {:ok, reactivated} =
             Organizations.add_tenant(organization, tenant,
               relationship_type: "managed",
               display_order: "3"
             )

    assert reactivated.id == membership.id
    assert reactivated.status == "active"
    assert reactivated.relationship_type == "managed"
    assert reactivated.display_order == 3
  end

  test "membership removal is organization scoped" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    other_organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)

    assert {:error, :not_found} = Organizations.remove_tenant(other_organization, tenant.id)

    assert [active_tenant] = Organizations.list_tenants(organization)
    assert active_tenant.id == tenant.id
  end

  test "lists membership rows and filters active tenants" do
    active_tenant = tenant_fixture(name: "Active Store")
    disabled_tenant = tenant_fixture(name: "Disabled Store")
    organization = organization_fixture()
    organization_tenant_fixture(organization, active_tenant)
    organization_tenant_fixture(organization, disabled_tenant)
    {:ok, _membership} = Organizations.remove_tenant(organization, disabled_tenant.id)

    assert [tenant] = Organizations.list_tenants(organization)
    assert tenant.id == active_tenant.id

    memberships = Organizations.list_memberships(organization)
    assert Enum.map(memberships, & &1.tenant.name) == ["Active Store", "Disabled Store"]
  end

  test "organization origins normalize and enforce organization scope" do
    organization = organization_fixture()
    other_organization = organization_fixture()

    assert {:ok, %OrganizationOrigin{} = origin} =
             Organizations.add_origin(organization, %{origin: "HTTPS://Org.Example.com/"})

    assert origin.origin == "https://org.example.com"
    assert Organizations.origin_allowed?(organization, "https://org.example.com")
    refute Organizations.origin_allowed?(other_organization, "https://org.example.com")

    assert {:error, changeset} =
             Organizations.add_origin(organization, %{origin: "https://org.example.com"})

    assert %{origin: [_message]} = errors_on(changeset)

    assert {:ok, disabled} = Organizations.disable_origin(organization, origin.id)
    assert disabled.status == "disabled"
    refute Organizations.origin_allowed?(organization, "https://org.example.com")
  end

  test "invalid origins are rejected" do
    organization = organization_fixture()

    assert {:error, changeset} =
             Organizations.add_origin(organization, %{origin: "https://example.com/path"})

    assert %{origin: [_message]} = errors_on(changeset)
  end
end
