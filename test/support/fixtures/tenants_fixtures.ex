defmodule AgenticAssistantPlatformVe.TenantsFixtures do
  alias AgenticAssistantPlatformVe.Tenants

  def unique_tenant_name do
    "Tenant #{System.unique_integer([:positive])}"
  end

  def unique_origin do
    "https://store-#{System.unique_integer([:positive])}.example.com"
  end

  def valid_tenant_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      name: unique_tenant_name(),
      settings: %{},
      status: "active",
      tier: "starter"
    })
  end

  def tenant_fixture(attrs \\ %{}) do
    {:ok, tenant} =
      attrs
      |> valid_tenant_attrs()
      |> Tenants.create_tenant()

    tenant
  end

  def scope_fixture(attrs \\ %{}) do
    attrs
    |> tenant_fixture()
    |> Tenants.scope_for_tenant()
  end

  def origin_fixture(scope, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{origin: unique_origin()})
    {:ok, origin} = Tenants.add_origin(scope, attrs)
    origin
  end
end
