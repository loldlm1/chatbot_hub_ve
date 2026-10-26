defmodule AgenticAssistantPlatformVe.OrganizationsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization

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
end
