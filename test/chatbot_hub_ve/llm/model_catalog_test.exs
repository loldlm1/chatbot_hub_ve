defmodule ChatbotHubVe.LLM.ModelCatalogTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ModelCatalog

  test "allowlists exact planned model ids" do
    assert {:ok, model} = ModelCatalog.fetch("openai/gpt-oss-120b")
    assert model.prompt_micros_per_million == 39_000
    assert model.completion_micros_per_million == 180_000
    assert model.capabilities.reasoning
    assert model.capabilities.tools
  end

  test "rejects broad aliases and unknown models" do
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("auto")
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("latest")
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("other/model")
  end

  test "checks required capabilities" do
    assert {:ok, _model} =
             ModelCatalog.require_capabilities("openai/gpt-oss-20b", [
               :reasoning,
               :tools,
               :structured_outputs
             ])
  end
end
