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
    assert model.capabilities.response_format
    assert model.route_status == :strict_approved

    assert {:ok, deepseek} = ModelCatalog.fetch("deepseek/deepseek-v4-flash")
    assert deepseek.prompt_micros_per_million == 100_000
    assert deepseek.completion_micros_per_million == 200_000
    assert deepseek.context_length == 1_048_576
    assert deepseek.max_completion_tokens == 16_384
    assert deepseek.capabilities.structured_outputs

    assert {:ok, minimax} = ModelCatalog.fetch("minimax/minimax-m2.7")
    assert minimax.prompt_micros_per_million == 260_000
    assert minimax.completion_micros_per_million == 1_200_000
    assert minimax.context_length == 204_800
    assert minimax.capabilities.tools
    assert minimax.capabilities.structured_outputs

    assert {:ok, gemini} = ModelCatalog.fetch("google/gemini-3.1-flash-lite")
    assert gemini.prompt_micros_per_million == 250_000
    assert gemini.completion_micros_per_million == 1_500_000
    assert gemini.context_length == 1_048_576
    assert gemini.max_completion_tokens == 65_536
    assert gemini.capabilities.response_format

    assert {:ok, cerebras_model} = ModelCatalog.fetch("gpt-oss-120b")
    assert cerebras_model.prompt_micros_per_million == 250_000
    assert cerebras_model.completion_micros_per_million == 690_000
    assert cerebras_model.route_type == :cerebras_free
    assert cerebras_model.capabilities.reasoning
  end

  test "tracks free route metadata without treating compatibility routes as strict" do
    assert {:ok, nemotron_nano} = ModelCatalog.fetch("nvidia/nemotron-nano-9b-v2:free")
    assert nemotron_nano.prompt_micros_per_million == 0
    assert nemotron_nano.completion_micros_per_million == 0
    assert nemotron_nano.context_length == 32_000
    assert nemotron_nano.route_status == :strict_rejected

    assert {:ok, nemotron_super} =
             ModelCatalog.fetch("nvidia/nemotron-3-super-120b-a12b:free")

    assert nemotron_super.prompt_micros_per_million == 0
    assert nemotron_super.route_status == :strict_rejected

    assert {:ok, gpt_oss_20b} = ModelCatalog.fetch("openai/gpt-oss-20b:free")
    assert gpt_oss_20b.prompt_micros_per_million == 0
    assert gpt_oss_20b.completion_micros_per_million == 0
    refute gpt_oss_20b.capabilities.response_format
    assert gpt_oss_20b.route_status == :compatibility_only

    assert {:ok, gemma} = ModelCatalog.fetch("google/gemma-4-26b-a4b-it:free")
    assert gemma.context_length == 262_144
    assert gemma.max_completion_tokens == 32_768
    refute gemma.capabilities.structured_outputs

    assert {:ok, gpt_oss_120b} = ModelCatalog.fetch("openai/gpt-oss-120b:free")
    assert gpt_oss_120b.prompt_micros_per_million == 0
    assert gpt_oss_120b.completion_micros_per_million == 0
    assert gpt_oss_120b.route_status == :compatibility_only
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
               :structured_outputs,
               :response_format
             ])

    assert {:error, %Error{type: :configuration_error, metadata: metadata}} =
             ModelCatalog.require_capabilities(
               "openai/gpt-oss-20b:free",
               ModelCatalog.strict_runtime_capabilities()
             )

    assert metadata["missing_capabilities"] == ["structured_outputs", "response_format"]
  end

  test "lists only strict approved routes as admitted" do
    assert ModelCatalog.strict_approved_ids() == [
             "deepseek/deepseek-v4-flash",
             "google/gemini-3.1-flash-lite",
             "google/gemma-4-26b-a4b-it",
             "google/gemma-4-31b-it",
             "gpt-oss-120b",
             "minimax/minimax-m2.7",
             "openai/gpt-5.4-nano",
             "openai/gpt-oss-120b",
             "openai/gpt-oss-20b"
           ]

    assert ModelCatalog.strict_approved?("openai/gpt-oss-120b")
    assert ModelCatalog.strict_approved?("gpt-oss-120b")
    refute ModelCatalog.strict_approved?("openai/gpt-oss-120b:free")
    assert ModelCatalog.route_status("missing/model") == :unknown
  end
end
