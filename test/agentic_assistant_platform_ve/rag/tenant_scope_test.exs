defmodule AgenticAssistantPlatformVe.RAG.TenantScopeTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.{Catalog, RAG, Tenants}
  alias AgenticAssistantPlatformVe.RAG.{Query, RetrievalScope, Retriever}

  test "a prebuilt retrieval scope cannot grant organization fan-out" do
    scope = scope_fixture()
    other = scope_fixture()

    forged =
      scope
      |> RetrievalScope.from_tenant_scope()
      |> Map.merge(%{
        scope_type: "organization",
        allowed_tenant_ids: [scope.tenant_id, other.tenant_id]
      })

    assert {:error, :invalid_retrieval_scope} = Query.new(forged, "linterna")
  end

  test "the direct retriever entrypoint rejects a query widened after construction" do
    scope = scope_fixture()
    other = scope_fixture()
    setting = connection_setting_fixture(other)

    assert {:ok, {:inserted, _}} =
             Catalog.upsert_product(
               other,
               setting,
               ecommerce_product(external_id: "foreign-lantern", name: "Linterna privada"),
               enqueue_chunk_index?: false
             )

    {:ok, query} = Query.new(scope, "linterna")
    forged_scope = Map.merge(query.retrieval_scope, %{allowed_tenant_ids: [other.tenant_id]})
    forged_query = %{query | allowed_tenant_ids: [other.tenant_id], retrieval_scope: forged_scope}

    assert {:error, :invalid_retrieval_scope} =
             Retriever.do_retrieve_products(forged_query,
               use_chunks: false,
               use_embeddings: false
             )
  end

  test "a stale active scope cannot retrieve after its tenant is disabled" do
    tenant = tenant_fixture()
    scope = Tenants.scope_for_tenant(tenant)
    {:ok, _} = Tenants.disable_tenant(tenant)

    assert {:error, :tenant_inactive} =
             RAG.retrieve_products(scope, "linterna", use_chunks: false, use_embeddings: false)
  end

  test "malformed raw tenant identities return bounded rejection" do
    scope = scope_fixture()
    {:ok, query} = Query.new(scope, "linterna")

    for malformed <- [
          %{scope | tenant_id: nil},
          %{scope | tenant_id: "invalid"},
          %{scope | tenant_id: 0},
          %{scope | tenant_public_id: nil},
          %{scope | tenant_public_id: ""}
        ] do
      assert {:error, :invalid_scope} = Query.new(malformed, "linterna")

      assert {:error, :invalid_scope} =
               Retriever.do_retrieve_products(%{query | tenant_scope: malformed}, [])
    end
  end
end
