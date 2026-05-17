defmodule ChatbotHubVe.LLM.RouteCatalogTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.RouteCatalog

  test "keeps explicit provider-owned route ids" do
    assert {:ok, openrouter} = RouteCatalog.fetch("openrouter/openai/gpt-oss-120b")
    assert openrouter.provider == :openrouter
    assert openrouter.model == "openai/gpt-oss-120b"

    assert {:ok, cerebras} = RouteCatalog.fetch("cerebras/gpt-oss-120b")
    assert cerebras.provider == :cerebras
    assert cerebras.model == "gpt-oss-120b"
  end

  test "normalizes route lists and rejects ambiguous ids" do
    assert RouteCatalog.normalize_route_ids([
             " openrouter/openai/gpt-oss-120b ",
             "openrouter/openai/gpt-oss-120b",
             ""
           ]) == ["openrouter/openai/gpt-oss-120b"]

    assert {:error, %Error{type: :configuration_error}} =
             RouteCatalog.fetch("openai/gpt-oss-120b")
  end
end
