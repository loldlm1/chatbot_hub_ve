defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RuntimeConfigTest do
  use ExUnit.Case, async: false

  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RuntimeConfig

  setup do
    old_flag = Application.get_env(:agentic_assistant_platform_ve, :provider_system_env_enabled)

    old_env =
      Map.new(env_names(), fn name ->
        {name, System.get_env(name)}
      end)

    on_exit(fn ->
      restore_env(old_env)

      if is_nil(old_flag) do
        Application.delete_env(:agentic_assistant_platform_ve, :provider_system_env_enabled)
      else
        Application.put_env(
          :agentic_assistant_platform_ve,
          :provider_system_env_enabled,
          old_flag
        )
      end
    end)

    :ok
  end

  test "merges OpenRouter runtime env when enabled" do
    Application.put_env(:agentic_assistant_platform_ve, :provider_system_env_enabled, true)
    System.put_env("OPENROUTER_API_KEY", "sk-runtime-test")
    System.put_env("OPENROUTER_MODELS", "openai/gpt-oss-20b:free, google/gemma-4-26b-a4b-it:free")
    System.put_env("OPENROUTER_MAX_COMPLETION_TOKENS", "4096")
    System.put_env("OPENROUTER_MAX_PROMPT_PRICE", "0.0")
    System.put_env("OPENROUTER_MAX_COMPLETION_PRICE", "0.0")
    System.put_env("OPENROUTER_PROVIDER_PROFILE", "none")
    System.put_env("OPENROUTER_PROVIDER_IGNORES", "deepinfra, invalid-provider ")

    config =
      RuntimeConfig.merge_system_env(
        api_key: nil,
        models: ["openai/gpt-oss-120b"],
        optional_models: ["google/gemma-4-31b-it"],
        provider: %{data_collection: "deny", profile: "weighted"}
      )

    assert config[:api_key] == "sk-runtime-test"
    assert config[:models] == ["openai/gpt-oss-20b:free", "google/gemma-4-26b-a4b-it:free"]
    assert config[:optional_models] == []
    assert config[:max_completion_tokens] == 4096
    assert config[:provider].max_price == %{prompt: 0.0, completion: 0.0}
    assert config[:provider].profile == "none"
    assert config[:provider].data_collection == "deny"
    assert config[:provider_ignores] == %{"*" => ["deepinfra", "invalid-provider"]}
  end

  test "maps legacy provider strategy env values to provider profiles" do
    Application.put_env(:agentic_assistant_platform_ve, :provider_system_env_enabled, true)
    System.put_env("OPENROUTER_PROVIDER_STRATEGY", "capability_throughput_price")

    config = RuntimeConfig.merge_system_env(provider: %{profile: "none"})

    assert config[:provider].profile == "weighted"
  end

  test "ignores provider system env when disabled" do
    Application.put_env(:agentic_assistant_platform_ve, :provider_system_env_enabled, false)
    System.put_env("OPENROUTER_API_KEY", "sk-runtime-test")

    config = RuntimeConfig.merge_system_env(api_key: nil, models: ["openai/gpt-oss-120b"])

    assert config[:api_key] == nil
    assert config[:models] == ["openai/gpt-oss-120b"]
  end

  defp env_names do
    ~w(
      OPENROUTER_API_KEY
      OPENROUTER_MODELS
      OPENROUTER_OPTIONAL_MODELS
      OPENROUTER_MAX_COMPLETION_TOKENS
      OPENROUTER_MAX_PROMPT_PRICE
      OPENROUTER_MAX_COMPLETION_PRICE
      OPENROUTER_PROVIDER_PROFILE
      OPENROUTER_PROVIDER_STRATEGY
      OPENROUTER_PROVIDER_IGNORES
    )
  end

  defp restore_env(old_env) do
    Enum.each(old_env, fn
      {name, nil} -> System.delete_env(name)
      {name, value} -> System.put_env(name, value)
    end)
  end
end
