defmodule AgenticAssistantPlatformVe.RAG.QueryTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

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
end
