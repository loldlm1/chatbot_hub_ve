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

  test "allowlists staging free model ids with zero price metadata" do
    assert {:ok, nemotron_nano} = ModelCatalog.fetch("nvidia/nemotron-nano-9b-v2:free")
    assert nemotron_nano.prompt_micros_per_million == 0
    assert nemotron_nano.completion_micros_per_million == 0
    assert nemotron_nano.context_length == 32_000

    assert {:ok, gpt_oss_20b} = ModelCatalog.fetch("openai/gpt-oss-20b:free")
    assert gpt_oss_20b.prompt_micros_per_million == 0
    assert gpt_oss_20b.completion_micros_per_million == 0

    assert {:ok, gemma} = ModelCatalog.fetch("google/gemma-4-26b-a4b-it:free")
    assert gemma.context_length == 262_144
    assert gemma.max_completion_tokens == 32_768

    assert {:ok, gpt_oss_120b} = ModelCatalog.fetch("openai/gpt-oss-120b:free")
    assert gpt_oss_120b.prompt_micros_per_million == 0
    assert gpt_oss_120b.completion_micros_per_million == 0
  end

  test "rejects broad aliases and unknown models" do
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("auto")
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("latest")
    assert {:error, %Error{type: :configuration_error}} = ModelCatalog.fetch("other/model")
  end

  test "checks required capabilities" do
    assert {:ok, _model} =
             ModelCatalog.require_capabilities("nvidia/nemotron-nano-9b-v2:free", [
               :reasoning,
               :tools,
               :structured_outputs
             ])
  end
end
