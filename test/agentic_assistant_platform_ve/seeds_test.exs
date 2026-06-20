defmodule AgenticAssistantPlatformVe.SeedsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScopeTenant
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.OrganizationOrigin
  alias AgenticAssistantPlatformVe.Organizations.OrganizationTenant
  alias AgenticAssistantPlatformVe.Organizations.WidgetKey
  alias AgenticAssistantPlatformVe.Organizations.WidgetSettings
  alias AgenticAssistantPlatformVe.Seeds
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Widget.Settings

  test "run/1 restores and updates the platform OpenRouter model catalog only" do
    Repo.delete_all(OpenRouterModel)

    assert {:ok, summary} = Seeds.run()

    assert summary.model_catalog.seeded_count == 8
    assert summary.model_catalog.created_count == 8
    assert summary.model_catalog.updated_count == 0
    assert summary.model_catalog.route_count == 8

    assert "openrouter/openai/gpt-oss-120b" in summary.model_catalog.route_ids
    assert "openrouter/openai/gpt-oss-20b" in summary.model_catalog.route_ids
    assert "openrouter/google/gemma-4-26b-a4b-it" in summary.model_catalog.route_ids

    assert {:ok, model} =
             OpenRouterCatalog.fetch_validated_model_by_route_id("openrouter/openai/gpt-oss-120b")

    assert model.enabled
    assert model.metadata["seeded_from"] == "phase51_sprint16_model_catalog"

    assert Repo.aggregate(User, :count) == 0
    assert Repo.aggregate(Tenant, :count) == 0
    assert Repo.aggregate(TenantOrigin, :count) == 0
    assert Repo.aggregate(Organization, :count) == 0
    assert Repo.aggregate(OrganizationOrigin, :count) == 0
    assert Repo.aggregate(OrganizationTenant, :count) == 0
    assert Repo.aggregate(Assistant, :count) == 0
    assert Repo.aggregate(KnowledgeScopeTenant, :count) == 0
    assert Repo.aggregate(WidgetSettings, :count) == 0
    assert Repo.aggregate(WidgetKey, :count) == 0
    assert Repo.aggregate(ApiKey, :count) == 0
    assert Repo.aggregate(Settings, :count) == 0
    assert Repo.aggregate(ConnectionSetting, :count) == 0
    assert Repo.aggregate(ProductDocument, :count) == 0
    assert Repo.aggregate(Session, :count) == 0
    assert Repo.aggregate(Turn, :count) == 0
    assert Repo.aggregate(Message, :count) == 0
    assert Repo.aggregate(Attempt, :count) == 0
  end

  test "run/1 is idempotent for existing OpenRouter catalog rows" do
    assert {:ok, first_summary} = Seeds.run()
    assert first_summary.model_catalog.created_count == 0
    assert first_summary.model_catalog.updated_count == 8

    before_count = Repo.aggregate(OpenRouterModel, :count)

    assert {:ok, second_summary} = Seeds.run()
    assert second_summary.model_catalog.created_count == 0
    assert second_summary.model_catalog.updated_count == 8
    assert Repo.aggregate(OpenRouterModel, :count) == before_count
  end

  test "phase54_staging_setup/1 creates an idempotent organization widget QA fixture" do
    opts = [origin: "https://mall.phase54.example.com"]

    assert {:ok, %{phase54_staging: first}} = Seeds.phase54_staging_setup(opts)

    assert first.organization_name == "Phase 54 QA Mall"
    assert String.starts_with?(first.organization_public_id, "org_")
    assert first.organization_origin == "https://mall.phase54.example.com"
    assert first.tenant_count == 2
    assert length(first.tenant_public_ids) == 2
    assert first.knowledge_scope_tenant_count == 2
    assert first.widget_settings_enabled == true
    assert first.product_count == 4
    assert first.widget_token == %{status: "not_generated", active_key_count: 0}

    assert Repo.aggregate(Organization, :count) == 1
    assert Repo.aggregate(Tenant, :count) == 2
    assert Repo.aggregate(OrganizationTenant, :count) == 2
    assert Repo.aggregate(KnowledgeScopeTenant, :count) == 2
    assert Repo.aggregate(OrganizationOrigin, :count) == 1
    assert Repo.aggregate(TenantOrigin, :count) == 2
    assert Repo.aggregate(WidgetSettings, :count) == 1
    assert Repo.aggregate(ConnectionSetting, :count) == 2
    assert Repo.aggregate(ProductDocument, :count) == 4
    assert Repo.aggregate(WidgetKey, :count) == 0

    assert {:ok, %{phase54_staging: second}} = Seeds.phase54_staging_setup(opts)

    assert second.organization_public_id == first.organization_public_id
    assert second.tenant_public_ids == first.tenant_public_ids
    assert second.product_count == 4
    assert second.widget_token == %{status: "not_generated", active_key_count: 0}

    assert Repo.aggregate(Organization, :count) == 1
    assert Repo.aggregate(Tenant, :count) == 2
    assert Repo.aggregate(OrganizationTenant, :count) == 2
    assert Repo.aggregate(KnowledgeScopeTenant, :count) == 2
    assert Repo.aggregate(ProductDocument, :count) == 4
    assert Repo.aggregate(WidgetKey, :count) == 0
  end

  test "phase54_staging_setup/1 reveals a raw organization widget token only when explicit" do
    opts = [origin: "https://mall-token.phase54.example.com"]

    assert {:ok, %{phase54_staging: safe_summary}} = Seeds.phase54_staging_setup(opts)
    refute inspect(safe_summary) =~ "aap_org_wgt_"

    assert {:ok, %{phase54_staging: token_summary}} =
             Seeds.phase54_staging_setup(Keyword.put(opts, :reveal_widget_token?, true))

    assert token_summary.widget_token.status == "created"
    assert String.starts_with?(token_summary.widget_token.raw_token, "aap_org_wgt_")

    assert token_summary.widget_token.token_prefix ==
             String.slice(token_summary.widget_token.raw_token, 0, 16)

    assert Repo.aggregate(WidgetKey, :count) == 1
    stored_key = Repo.one!(WidgetKey)

    refute inspect(stored_key) =~ token_summary.widget_token.raw_token
    refute token_summary.widget_token.raw_token == stored_key.token_prefix

    assert {:ok, %{phase54_staging: later_summary}} = Seeds.phase54_staging_setup(opts)
    assert later_summary.widget_token == %{status: "not_generated", active_key_count: 1}
    refute inspect(later_summary) =~ token_summary.widget_token.raw_token
  end

  test "phase56_staging_setup/1 creates an idempotent Spree Store VE staging fixture without raw tokens" do
    opts = [
      origin: "https://phase56-store.example.com",
      tenant_name: "Phase 56 QA Store",
      source_store_id: "phase56-store",
      base_url: "https://phase56-store.example.com/",
      public_storefront_base_url: "https://public.phase56-store.example.com/ve/es/",
      runtime_env_var: "SPREE_STORE_TOKEN"
    ]

    assert {:ok, %{phase56_staging: first}} = Seeds.phase56_staging_setup(opts)

    assert first.tenant_name == "Phase 56 QA Store"
    assert String.starts_with?(first.tenant_public_id, "ten_")
    assert first.tenant_origin == "https://phase56-store.example.com"
    assert first.widget_settings_enabled == true
    assert first.connection_provider == "spree_store_ve"
    assert first.connection_source_store_id == "phase56-store"
    assert first.connection_base_url == "https://phase56-store.example.com"

    assert first.public_storefront_base_url ==
             "https://public.phase56-store.example.com/ve/es"

    assert first.connection_credential_source == "runtime_env_var"
    assert first.connection_credential_status == "configured"
    assert first.catalog_product_count == 0
    assert first.active_catalog_product_count == 0
    assert first.widget_token == %{status: "not_generated", active_key_count: 0}
    assert first.integration_token == %{status: "not_generated", active_key_count: 0}
    refute inspect(first) =~ "aapv_wgt_"
    refute inspect(first) =~ "aapv_int_"

    assert Repo.aggregate(Tenant, :count) == 1
    assert Repo.aggregate(TenantOrigin, :count) == 1
    assert Repo.aggregate(Settings, :count) == 1
    assert Repo.aggregate(ConnectionSetting, :count) == 1
    assert Repo.aggregate(ProductDocument, :count) == 0
    assert Repo.aggregate(ApiKey, :count) == 0

    assert {:ok, %{phase56_staging: second}} = Seeds.phase56_staging_setup(opts)

    assert second.tenant_public_id == first.tenant_public_id
    assert second.connection_provider == "spree_store_ve"
    assert second.connection_source_store_id == "phase56-store"

    assert second.public_storefront_base_url ==
             "https://public.phase56-store.example.com/ve/es"

    assert second.widget_token == %{status: "not_generated", active_key_count: 0}
    assert second.integration_token == %{status: "not_generated", active_key_count: 0}

    assert Repo.aggregate(Tenant, :count) == 1
    assert Repo.aggregate(TenantOrigin, :count) == 1
    assert Repo.aggregate(Settings, :count) == 1
    assert Repo.aggregate(ConnectionSetting, :count) == 1
    assert Repo.aggregate(ApiKey, :count) == 0
  end

  test "phase56_staging_setup/1 reveals raw widget and integration tokens only when explicit" do
    opts = [
      origin: "https://phase56-token.example.com",
      tenant_name: "Phase 56 Token QA Store",
      source_store_id: "phase56-token-store",
      base_url: "https://phase56-token.example.com"
    ]

    assert {:ok, %{phase56_staging: safe_summary}} = Seeds.phase56_staging_setup(opts)
    refute inspect(safe_summary) =~ "aapv_wgt_"
    refute inspect(safe_summary) =~ "aapv_int_"

    assert {:ok, %{phase56_staging: token_summary}} =
             Seeds.phase56_staging_setup(
               opts ++ [reveal_widget_token: true, reveal_integration_token: true]
             )

    assert token_summary.widget_token.status == "created"
    assert token_summary.widget_token.active_key_count == 1
    assert String.starts_with?(token_summary.widget_token.raw_token, "aapv_wgt_")

    assert token_summary.widget_token.token_prefix ==
             String.slice(token_summary.widget_token.raw_token, 0, 16)

    assert token_summary.integration_token.status == "created"
    assert token_summary.integration_token.active_key_count == 1
    assert String.starts_with?(token_summary.integration_token.raw_token, "aapv_int_")

    assert token_summary.integration_token.token_prefix ==
             String.slice(token_summary.integration_token.raw_token, 0, 16)

    assert Repo.aggregate(ApiKey, :count) == 2
    stored_keys = Repo.all(ApiKey)

    refute inspect(stored_keys) =~ token_summary.widget_token.raw_token
    refute inspect(stored_keys) =~ token_summary.integration_token.raw_token

    assert {:ok, %{phase56_staging: later_summary}} = Seeds.phase56_staging_setup(opts)
    assert later_summary.widget_token == %{status: "not_generated", active_key_count: 1}
    assert later_summary.integration_token == %{status: "not_generated", active_key_count: 1}
    refute inspect(later_summary) =~ token_summary.widget_token.raw_token
    refute inspect(later_summary) =~ token_summary.integration_token.raw_token
  end

  test "phase56_staging_setup/1 rejects an invalid public storefront base URL" do
    assert_raise ArgumentError, "invalid public storefront base URL", fn ->
      Seeds.phase56_staging_setup(public_storefront_base_url: "javascript:alert(1)")
    end
  end
end
