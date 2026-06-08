defmodule ChatbotHubVe.SeedsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Accounts.User
  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.LLM.OpenRouterModel
  alias ChatbotHubVe.Seeds
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Tenants.TenantOrigin
  alias ChatbotHubVe.Widget.Settings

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
    assert Repo.aggregate(ApiKey, :count) == 0
    assert Repo.aggregate(Settings, :count) == 0
    assert Repo.aggregate(ConnectionSetting, :count) == 0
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
end
