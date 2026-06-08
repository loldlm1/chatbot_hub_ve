defmodule ChatbotHubVe.SeedsTest do
  use ChatbotHubVe.DataCase, async: false

  alias ChatbotHubVe.Accounts
  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.ApiKeys.TokenCrypto
  alias ChatbotHubVe.Audit.Event, as: AuditEvent
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.Seeds
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.TenantOrigin
  alias ChatbotHubVe.Usage.Event, as: UsageEvent
  alias ChatbotHubVe.Widget

  @env_keys ~w(
    ADMIN_EMAIL
    ADMIN_PASSWORD
    ADMIN_STATUS
    ADMIN_ROLE
    SEED_TENANT_PUBLIC_ID
    OPENROUTER_VALIDATION_TENANT_PUBLIC_ID
    SEED_TENANT_NAME
    SEED_TENANT_TIER
    SEED_STOREFRONT_ORIGIN
    WIDGET_ORIGIN
    STOREFRONT_URL
    SEED_ECOMMERCE_BASE_URL
    SEED_ECOMMERCE_CONNECTION_NAME
    SEED_ECOMMERCE_PROVIDER
    SEED_ECOMMERCE_SOURCE_STORE_ID
    SEED_ECOMMERCE_TOKEN_ENV
    SEED_WIDGET_TOKEN
    SEED_WIDGET_KEY_NAME
    SEED_WIDGET_LLM_MODE
    SEED_PROMPT_BUDGET_MODE
    SEED_OPENROUTER_PROVIDER_STRATEGY
    SEED_LIVE_DAILY_ATTEMPT_LIMIT
    OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS
    SEED_LLM_RESPONSE_RETRY_BUDGET
    SEED_LIVE_ROUTES
    SEED_SYNC_CATALOG
    SEED_SYNC_MAX_PAGES
  )

  setup do
    previous_env =
      Map.new(@env_keys, fn key ->
        {key, System.get_env(key)}
      end)

    Enum.each(@env_keys, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(@env_keys, fn key ->
        case Map.fetch!(previous_env, key) do
          nil -> System.delete_env(key)
          value -> System.put_env(key, value)
        end
      end)
    end)
  end

  test "run/1 creates an idempotent production-like baseline without conversations" do
    route_id = "openrouter/openai/gpt-oss-120b"
    raw_widget_token = "chv_wgt_seed_widget_token_for_phase_51_sprint_16"
    tenant_public_id = "ten_seed#{System.unique_integer([:positive])}"

    seed_required_env(
      tenant_public_id: tenant_public_id,
      raw_widget_token: raw_widget_token,
      route_id: route_id
    )

    assert {:ok, first_summary} =
             Seeds.run(
               require_owner?: true,
               require_tenant_public_id?: true,
               require_origin?: true
             )

    assert first_summary.owner.status == "created"
    assert first_summary.tenant.public_id == tenant_public_id
    assert first_summary.origin.status == "created"
    assert first_summary.widget_api_key.status == "created_from_env"
    assert first_summary.raw_tokens == %{}
    assert first_summary.widget_settings.live_llm_routes == [route_id]
    assert first_summary.catalog_sync.status == "skipped"

    assert {:ok, second_summary} =
             Seeds.run(
               require_owner?: true,
               require_tenant_public_id?: true,
               require_origin?: true
             )

    assert second_summary.owner.status == "updated"
    assert second_summary.tenant.public_id == tenant_public_id
    assert second_summary.widget_api_key.status == "updated_from_env"
    assert second_summary.raw_tokens == %{}

    owner = Accounts.get_user_by_email("seed-owner@example.test")
    assert owner.role == "owner"
    assert owner.status == "active"

    tenant = Tenants.get_tenant_by_public_id(tenant_public_id)
    scope = Tenants.scope_for_tenant(tenant)

    assert Repo.aggregate(
             from(origin in TenantOrigin,
               where: origin.tenant_id == ^scope.tenant_id and origin.status == "active"
             ),
             :count
           ) == 1

    assert settings = Widget.get_settings(scope)
    assert settings.llm_mode == "live_openrouter"
    assert settings.workflow_contract == "planned_tool_answer"
    assert settings.live_llm_routes == [route_id]
    assert settings.live_llm_daily_attempt_limit == 50
    assert settings.openrouter_provider_strategy == "weighted"

    digest = TokenCrypto.digest_token(raw_widget_token)

    assert api_key =
             Repo.get_by(ApiKey,
               tenant_id: scope.tenant_id,
               token_type: "widget",
               token_digest: digest,
               status: "active"
             )

    assert api_key.scopes == ["widget:chat"]

    assert Repo.aggregate(
             from(key in ApiKey,
               where:
                 key.tenant_id == ^scope.tenant_id and key.token_type == "widget" and
                   key.status == "active"
             ),
             :count
           ) == 1

    assert connection =
             Repo.get_by(ConnectionSetting,
               tenant_id: scope.tenant_id,
               provider: "spree_store_ve",
               source_store_id: "spree-main-ve",
               status: "active"
             )

    assert connection.credential_source == "runtime_env_var"
    assert connection.credential_status == "configured"
    assert connection.settings["runtime_env_var"] == "SPREE_STORE_TOKEN"
    refute connection.encrypted_credential

    assert Repo.aggregate(Session, :count) == 0
    assert Repo.aggregate(Turn, :count) == 0
    assert Repo.aggregate(Message, :count) == 0
    assert Repo.aggregate(Attempt, :count) == 0
    assert Repo.aggregate(UsageEvent, :count) == 0
    assert Repo.aggregate(AuditEvent, :count) == 0
  end

  test "run/1 filters supplied routes to tenant-selectable OpenRouter catalog entries" do
    tenant_public_id = "ten_seed#{System.unique_integer([:positive])}"

    seed_required_env(
      tenant_public_id: tenant_public_id,
      raw_widget_token: "chv_wgt_seed_widget_token_for_route_filter",
      route_id: "openrouter/openai/gpt-oss-120b"
    )

    System.put_env(
      "SEED_LIVE_ROUTES",
      "openrouter/not-real,openrouter/openai/gpt-oss-120b"
    )

    assert "openrouter/openai/gpt-oss-120b" in OpenRouterCatalog.tenant_selectable_route_ids()

    assert {:ok, summary} =
             Seeds.run(
               require_owner?: true,
               require_tenant_public_id?: true,
               require_origin?: true
             )

    assert summary.widget_settings.live_llm_routes == ["openrouter/openai/gpt-oss-120b"]
  end

  defp seed_required_env(opts) do
    tenant_public_id = Keyword.fetch!(opts, :tenant_public_id)
    raw_widget_token = Keyword.fetch!(opts, :raw_widget_token)
    route_id = Keyword.fetch!(opts, :route_id)

    System.put_env("ADMIN_EMAIL", "seed-owner@example.test")
    System.put_env("ADMIN_PASSWORD", "seed-owner-password-123")
    System.put_env("SEED_TENANT_PUBLIC_ID", tenant_public_id)
    System.put_env("SEED_TENANT_NAME", "Spree Store VE")
    System.put_env("SEED_STOREFRONT_ORIGIN", "http://storefront.example.test")
    System.put_env("SEED_ECOMMERCE_BASE_URL", "http://storefront.example.test")
    System.put_env("SEED_ECOMMERCE_SOURCE_STORE_ID", "spree-main-ve")
    System.put_env("SEED_ECOMMERCE_TOKEN_ENV", "SPREE_STORE_TOKEN")
    System.put_env("SEED_WIDGET_TOKEN", raw_widget_token)
    System.put_env("SEED_LIVE_ROUTES", route_id)
    System.put_env("OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS", "50")
    System.put_env("SEED_SYNC_CATALOG", "false")
  end
end
