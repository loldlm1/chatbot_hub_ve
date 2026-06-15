defmodule AgenticAssistantPlatformVe.AdminOperations.OrganizationWorkspaceTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.AdminOperations.OrganizationWorkspace
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Catalog
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.Tenants

  test "loads organization readiness from scoped aggregate records only" do
    tenant = tenant_fixture(name: "Scoped Store")
    outside_tenant = tenant_fixture(name: "Outside Store")
    scope = Tenants.scope_for_tenant(tenant)
    outside_scope = Tenants.scope_for_tenant(outside_tenant)
    organization = organization_fixture(name: "Mall Readiness")
    organization_tenant_fixture(organization, tenant)
    organization_tenant_fixture(organization, outside_tenant)
    organization_origin_fixture(organization, origin: "https://mall.example.com")

    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant.id)
    organization_widget_settings_fixture(organization)
    %{raw_token: raw_token} = organization_widget_key_fixture(organization)

    setting = connection_setting_fixture(scope)
    outside_setting = connection_setting_fixture(outside_scope)
    product = product_document!(scope, setting, external_id: "scoped_product")

    _outside_product =
      product_document!(outside_scope, outside_setting, external_id: "outside_product")

    chunk_fixture(scope, product, embedding_status: "ready")
    sync_run_fixture(scope, setting, status: "failed")

    assert {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)

    {:ok, _session} =
      Chat.start_session(runtime_scope, %{
        origin: "https://mall.example.com",
        metadata: %{"private" => "ORG_SESSION_PRIVATE"}
      })

    assert %OrganizationWorkspace{} =
             workspace = AdminOperations.organization_workspace(organization)

    assert workspace.organization_public_id == organization.public_id
    assert workspace.assistant.public_id == assistant.public_id
    assert workspace.scope_tenants["active"] == 1
    assert workspace.membership_tenants["active"] == 2
    assert workspace.catalog_products["active"] == 1
    assert workspace.rag_chunks["ready"] == 1
    assert workspace.sync_runs["failed"] == 1
    assert workspace.widget_keys["active"] == 1
    assert workspace.chat_sessions["active"] == 1
    assert workspace.overall_health == :attention
    assert workspace.data_state == :degraded

    scoped_row = Enum.find(workspace.tenant_summaries, &(&1.tenant_public_id == tenant.public_id))

    outside_row =
      Enum.find(workspace.tenant_summaries, &(&1.tenant_public_id == outside_tenant.public_id))

    assert scoped_row.in_knowledge_scope
    assert scoped_row.active_product_count == 1
    assert scoped_row.ready_chunk_count == 1
    assert scoped_row.latest_sync_status == "failed"
    refute outside_row.in_knowledge_scope
    assert outside_row.active_product_count == 1

    safe_dump = inspect(workspace)
    refute safe_dump =~ raw_token
    refute safe_dump =~ "ORG_SESSION_PRIVATE"
    refute safe_dump =~ "outside_product"
    refute safe_dump =~ "source secret"
  end

  defp product_document!(scope, setting, attrs) do
    external_id = Keyword.fetch!(attrs, :external_id)

    {:ok, {_action, document}} =
      Catalog.upsert_product(
        scope,
        setting,
        ecommerce_product(
          external_id: external_id,
          name: "Product #{external_id}",
          description: "source secret #{external_id}"
        ),
        enqueue_chunk_index?: false
      )

    document
  end

  defp chunk_fixture(scope, product, attrs) do
    attrs =
      Enum.into(attrs, %{
        tenant_id: scope.tenant_id,
        catalog_product_id: product.id,
        source_type: "catalog_product",
        source_id: to_string(product.id),
        chunk_key: "identity",
        chunk_kind: "identity",
        chunk_status: "active",
        content: "safe aggregate chunk",
        content_hash: :crypto.hash(:sha256, "safe aggregate chunk"),
        metadata: %{}
      })

    %Chunk{}
    |> Chunk.changeset(attrs)
    |> Repo.insert!()
  end

  defp sync_run_fixture(scope, setting, attrs) do
    attrs =
      Enum.into(attrs, %{
        tenant_id: scope.tenant_id,
        ecommerce_connection_setting_id: setting.id,
        sync_mode: "full",
        started_at: DateTime.utc_now(:second),
        metadata: %{}
      })

    %SyncRun{}
    |> SyncRun.start_changeset(attrs)
    |> Repo.insert!()
  end
end
