defmodule AgenticAssistantPlatformVe.RAG.TracesTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Traces
  alias AgenticAssistantPlatformVe.Tenants

  test "organization grounding stores a safe organization retrieval trace" do
    tenant = tenant_fixture()
    outside_tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture()

    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)
    assert {:ok, runtime_scope} = RuntimeScope.from_organization(organization)

    setting = connection_setting_fixture(scope, source_store_id: "store-main")
    outside_setting = connection_setting_fixture(outside_scope, source_store_id: "store-outside")

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               scope,
               setting,
               ecommerce_product(external_id: "prod_main", name: "Zapatos rojos principal")
             )

    assert {:ok, {:inserted, _document}} =
             Catalog.upsert_product(
               outside_scope,
               outside_setting,
               ecommerce_product(external_id: "prod_outside", name: "Zapatos rojos externo")
             )

    assert {:ok, session} =
             Chat.start_session(runtime_scope, %{origin: "https://org.example.com"})

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(runtime_scope, session, "Busco zapatos rojos")

    assert {:ok, context, trace} =
             RAG.build_grounding(runtime_scope, session, user_message,
               use_chunks: false,
               use_embeddings: false
             )

    assert context.trace_public_id == trace.public_id
    assert trace.scope_type == "organization"
    assert trace.tenant_id == nil
    assert trace.organization_id == organization.id
    assert trace.assistant_id == runtime_scope.assistant_id
    assert trace.query_redacted == "Busco zapatos rojos"
    assert trace.result_count == 1

    assert [
             %{
               "citation_key" => "P1",
               "external_id" => "prod_main",
               "tenant_public_id" => tenant_public_id,
               "source_store_id" => "store-main"
             }
           ] = trace.items

    assert tenant_public_id == tenant.public_id
    refute inspect(trace.items) =~ "prod_outside"
    refute inspect(trace.items) =~ "store-outside"

    metadata = trace.metadata["retrieval_scope"]
    assert metadata["scope_type"] == "organization"
    assert metadata["organization_public_id"] == organization.public_id
    assert metadata["assistant_public_id"] == assistant.public_id
    assert metadata["allowed_tenant_count"] == 1
    refute Map.has_key?(metadata, "organization_id")
    refute Map.has_key?(metadata, "assistant_id")

    assert [stored_trace] = Traces.list_for_session(runtime_scope, session)
    assert stored_trace.id == trace.id
  end
end
