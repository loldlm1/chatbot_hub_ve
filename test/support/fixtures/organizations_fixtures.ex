defmodule AgenticAssistantPlatformVe.OrganizationsFixtures do
  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations

  def unique_organization_name do
    "Organization #{System.unique_integer([:positive])}"
  end

  def unique_organization_origin do
    "https://org-#{System.unique_integer([:positive])}.example.com"
  end

  def valid_organization_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      name: unique_organization_name(),
      status: "active",
      kind: "mall",
      settings: %{},
      metadata: %{}
    })
  end

  def organization_fixture(attrs \\ %{}) do
    {:ok, organization} =
      attrs
      |> valid_organization_attrs()
      |> Organizations.create_organization()

    organization
  end

  def organization_tenant_fixture(organization, tenant, attrs \\ %{}) do
    {:ok, membership} = Organizations.add_tenant(organization, tenant, attrs)
    membership
  end

  def organization_origin_fixture(organization, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{origin: unique_organization_origin()})
    {:ok, origin} = Organizations.add_origin(organization, attrs)
    origin
  end

  def organization_widget_settings_fixture(organization, attrs \\ %{}) do
    attrs = Map.new(attrs)

    {:ok, settings} =
      organization
      |> OrganizationWidget.get_or_create_settings()
      |> then(fn {:ok, settings} ->
        OrganizationWidget.update_settings(organization, settings, attrs)
      end)

    settings
  end

  def organization_widget_key_fixture(organization, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{name: "Organization widget #{System.unique_integer([:positive])}"})
    {:ok, result} = OrganizationWidget.create_key(organization, attrs)
    result
  end
end
