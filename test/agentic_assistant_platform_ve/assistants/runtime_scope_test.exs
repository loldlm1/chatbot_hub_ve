defmodule AgenticAssistantPlatformVe.Assistants.RuntimeScopeTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Tenants

  test "builds a tenant runtime scope from an existing tenant scope" do
    tenant_scope = scope_fixture()

    assert {:ok, %RuntimeScope{} = runtime_scope} =
             RuntimeScope.from_tenant_scope(tenant_scope)

    assert runtime_scope.scope_type == "tenant"
    assert runtime_scope.tenant_id == tenant_scope.tenant_id
    assert runtime_scope.tenant_public_id == tenant_scope.tenant_public_id
    assert runtime_scope.role == "tenant_ecommerce"
    assert runtime_scope.allowed_tenant_ids == [tenant_scope.tenant_id]
    assert runtime_scope.assistant_public_id =~ ~r/^asst_/
    refute inspect(runtime_scope) =~ "aapv_"
  end

  test "builds an organization runtime scope from an active organization assistant" do
    tenant = tenant_fixture()
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(scope, tenant)

    assert {:ok, %RuntimeScope{} = runtime_scope} =
             RuntimeScope.from_organization_assistant(assistant)

    assert runtime_scope.scope_type == "organization"
    assert runtime_scope.organization_id == organization.id
    assert runtime_scope.organization_public_id == organization.public_id
    assert runtime_scope.tenant_id == nil
    assert runtime_scope.role == "organization_catalog"
    assert runtime_scope.allowed_tenant_ids == [tenant.id]
  end

  test "organization runtime scope excludes disabled memberships and scope tenants" do
    active_tenant = tenant_fixture()
    disabled_membership_tenant = tenant_fixture()
    disabled_scope_tenant = tenant_fixture()
    organization = organization_fixture()

    organization_tenant_fixture(organization, active_tenant)
    organization_tenant_fixture(organization, disabled_membership_tenant)
    organization_tenant_fixture(organization, disabled_scope_tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(scope, active_tenant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(scope, disabled_membership_tenant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(scope, disabled_scope_tenant)

    {:ok, _membership} = Organizations.remove_tenant(organization, disabled_membership_tenant.id)
    {:ok, _scope_tenant} = Assistants.remove_scope_tenant(scope, disabled_scope_tenant.id)

    assert {:ok, %RuntimeScope{} = runtime_scope} =
             RuntimeScope.from_organization_assistant(assistant)

    assert runtime_scope.allowed_tenant_ids == [active_tenant.id]
  end

  test "rejects inactive organization runtime scopes" do
    organization = organization_fixture()
    {:ok, assistant} = Organizations.ensure_default_assistant(organization)

    assert {:ok, _disabled_organization} = Organizations.disable_organization(organization)
    assert {:error, :organization_inactive} = RuntimeScope.from_organization_assistant(assistant)

    active_organization = organization_fixture()
    {:ok, active_assistant} = Organizations.ensure_default_assistant(active_organization)

    assert {:ok, disabled_assistant} = Assistants.disable_assistant(active_assistant)

    assert {:error, :assistant_inactive} =
             RuntimeScope.from_organization_assistant(disabled_assistant)
  end

  test "can derive a tenant runtime scope from a tenant record" do
    tenant = tenant_fixture()

    assert {:ok, %RuntimeScope{tenant_id: tenant_id}} = RuntimeScope.from_tenant(tenant)
    assert tenant_id == tenant.id
    assert {:ok, same_assistant} = Tenants.ensure_default_assistant(tenant)
    assert same_assistant.tenant_id == tenant.id
  end
end
