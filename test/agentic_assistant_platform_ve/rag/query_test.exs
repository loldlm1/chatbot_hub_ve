defmodule AgenticAssistantPlatformVe.RAG.QueryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.RAG.Query

  test "new/3 preserves the existing tenant query contract" do
    tenant = tenant_fixture()
    scope = AgenticAssistantPlatformVe.Tenants.scope_for_tenant(tenant)

    assert {:ok, query} = Query.new(scope, "  Zapatos rojos  ", top_k: 20)

    assert query.tenant_scope == scope
    assert query.retrieval_scope.scope_type == "tenant"
    assert query.allowed_tenant_ids == [tenant.id]
    assert query.top_k == 5
    assert query.text_redacted == "Zapatos rojos"
    assert query.metadata["retrieval_scope"]["tenant_public_id"] == tenant.public_id
    assert query.metadata["retrieval_scope"]["allowed_tenant_count"] == 1
  end

  test "new/3 stores organization allowed tenants and safe owner metadata" do
    member_tenant = tenant_fixture()
    other_member_tenant = tenant_fixture()
    organization = organization_fixture()

    organization_tenant_fixture(organization, member_tenant)
    organization_tenant_fixture(organization, other_member_tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, member_tenant.id)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, other_member_tenant.id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    assert {:ok, query} =
             Query.new(runtime_scope, "busco zapatos aapv_int_private_token", top_k: 3)

    assert query.tenant_scope == nil
    assert query.retrieval_scope.scope_type == "organization"
    assert query.allowed_tenant_ids == Enum.sort([member_tenant.id, other_member_tenant.id])
    assert query.top_k == 3

    metadata = query.metadata["retrieval_scope"]
    assert metadata["scope_type"] == "organization"
    assert metadata["organization_public_id"] == organization.public_id
    assert metadata["assistant_public_id"] == assistant.public_id
    assert metadata["allowed_tenant_count"] == 2
    refute Map.has_key?(metadata, "organization_id")
    refute Map.has_key?(metadata, "assistant_id")
    refute inspect(query.metadata) =~ "private_token"
  end
end
