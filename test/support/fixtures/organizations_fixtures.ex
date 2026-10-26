defmodule AgenticAssistantPlatformVe.OrganizationsFixtures do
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
end
