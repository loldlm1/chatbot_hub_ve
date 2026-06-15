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
end
