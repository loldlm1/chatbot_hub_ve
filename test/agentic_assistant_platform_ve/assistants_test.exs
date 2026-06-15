defmodule AgenticAssistantPlatformVe.AssistantsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScopeTenant
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Tenants

  test "creates tenant and organization assistants with generated public ids" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    assert {:ok, %Assistant{} = tenant_assistant} =
             Assistants.create_assistant(%{
               scope_type: "tenant",
               tenant_id: tenant.id,
               role: "tenant_ecommerce",
               name: "Tenant assistant"
             })

    assert tenant_assistant.public_id =~ ~r/^asst_/

    assert {:ok, %Assistant{} = organization_assistant} =
             Assistants.create_assistant(%{
               scope_type: "organization",
               organization_id: organization.id,
               role: "organization_catalog",
               name: "Organization assistant"
             })

    assert organization_assistant.public_id =~ ~r/^asst_/
  end

  test "assistant changesets reject mixed owners and role/scope mismatches" do
    tenant = tenant_fixture()
    organization = organization_fixture()

    assert {:error, changeset} =
             Assistants.create_assistant(%{
               scope_type: "tenant",
               tenant_id: tenant.id,
               organization_id: organization.id,
               role: "tenant_ecommerce",
               name: "Mixed owner"
             })

    assert %{organization_id: [_message]} = errors_on(changeset)

    assert {:error, changeset} =
             Assistants.create_assistant(%{
               scope_type: "tenant",
               tenant_id: tenant.id,
               role: "organization_catalog",
               name: "Wrong role"
             })

    assert %{role: [_message]} = errors_on(changeset)
  end

  test "default tenant assistant provisioning is idempotent and scoped to its tenant" do
    tenant = tenant_fixture()
    other_tenant = tenant_fixture()

    assert {:ok, assistant} = Assistants.ensure_default_tenant_assistant(tenant)
    assert assistant.scope_type == "tenant"
    assert assistant.role == "tenant_ecommerce"
    assert assistant.default_knowledge_scope_id

    assert {:ok, same_assistant} =
             tenant
             |> Tenants.scope_for_tenant()
             |> Tenants.ensure_default_assistant()

    assert same_assistant.id == assistant.id

    scope = Assistants.get_default_knowledge_scope(same_assistant)
    assert %KnowledgeScope{public_id: "ks_" <> _rest} = scope
    assert Assistants.list_knowledge_scope_tenant_ids(scope, status: "active") == [tenant.id]

    assert {:error, :tenant_outside_scope} =
             Assistants.add_scope_tenant(scope, other_tenant.id)
  end

  test "default organization assistant can include only active organization member tenants" do
    member_tenant = tenant_fixture(name: "Member Store")
    outside_tenant = tenant_fixture(name: "Outside Store")
    disabled_member_tenant = tenant_fixture(name: "Disabled Member Store")
    organization = organization_fixture(name: "Mall Group")

    organization_tenant_fixture(organization, member_tenant)
    organization_tenant_fixture(organization, disabled_member_tenant)
    {:ok, _membership} = Organizations.remove_tenant(organization, disabled_member_tenant.id)

    assert {:ok, assistant} = Organizations.ensure_default_assistant(organization)
    assert assistant.scope_type == "organization"
    assert assistant.role == "organization_catalog"

    assert {:ok, same_assistant} = Assistants.ensure_default_organization_assistant(organization)
    assert same_assistant.id == assistant.id

    scope = Assistants.get_default_knowledge_scope(same_assistant)
    assert scope.organization_id == organization.id

    assert {:ok, %KnowledgeScopeTenant{} = scope_tenant} =
             Assistants.add_scope_tenant(scope, member_tenant.id, priority: "2")

    assert scope_tenant.priority == 2

    assert {:error, :tenant_outside_organization} =
             Assistants.add_scope_tenant(scope, outside_tenant.id)

    assert {:error, :tenant_outside_organization} =
             Assistants.add_scope_tenant(scope, disabled_member_tenant.id)

    assert Assistants.list_knowledge_scope_tenant_ids(scope, status: "active") == [
             member_tenant.id
           ]
  end

  test "scope tenant removal disables without deleting and can be reactivated" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, scope_tenant} = Assistants.add_scope_tenant(scope, tenant.id)

    assert {:ok, disabled} = Assistants.remove_scope_tenant(scope, tenant.id)
    assert disabled.id == scope_tenant.id
    assert disabled.status == "disabled"
    assert Assistants.list_knowledge_scope_tenant_ids(scope, status: "active") == []

    assert {:ok, reactivated} = Assistants.add_scope_tenant(scope, tenant.id, priority: 4)
    assert reactivated.id == scope_tenant.id
    assert reactivated.status == "active"
    assert reactivated.priority == 4
  end

  test "disabled assistants and scopes cannot resolve runtime retrieval tenant ids" do
    tenant = tenant_fixture()
    {:ok, assistant} = Assistants.ensure_default_tenant_assistant(tenant)
    scope = Assistants.get_default_knowledge_scope(assistant)

    assert {:ok, [tenant_id]} = Assistants.active_knowledge_scope_tenant_ids(assistant)
    assert tenant_id == tenant.id

    assert {:ok, disabled_scope} =
             KnowledgeScope.update_changeset(scope, %{status: "disabled"}) |> Repo.update()

    assistant = %{assistant | default_knowledge_scope: disabled_scope}

    assert {:error, :knowledge_scope_inactive} =
             Assistants.active_knowledge_scope_tenant_ids(assistant)

    assert {:ok, disabled_assistant} =
             assistant.id
             |> Assistants.get_assistant!()
             |> Assistants.disable_assistant()

    assert {:error, :assistant_inactive} =
             Assistants.active_knowledge_scope_tenant_ids(disabled_assistant)
  end

  test "expertise profiles are one per assistant and tenant isolated from old profile table" do
    tenant = tenant_fixture()
    {:ok, assistant} = Assistants.ensure_default_tenant_assistant(tenant)

    assert {:ok, %ExpertiseProfile{} = profile} =
             Assistants.get_or_create_expertise_profile(assistant)

    refute profile.enabled

    assert {:ok, updated} =
             Assistants.update_expertise_profile(assistant, profile, %{
               enabled: true,
               store_domain: " Moda ",
               jobs_to_be_done: [" comprar regalos ", ""]
             })

    assert updated.enabled
    assert updated.store_domain == "Moda"
    assert updated.jobs_to_be_done == ["comprar regalos"]

    assert {:ok, same_profile} = Assistants.get_or_create_expertise_profile(assistant)
    assert same_profile.id == profile.id

    scope = Tenants.scope_for_tenant(tenant)
    assert Tenants.get_assistant_profile(scope) == nil
  end
end
