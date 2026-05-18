defmodule ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfigTest do
  use ExUnit.Case, async: false

  alias ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig

  setup do
    original_flag = Application.get_env(:chatbot_hub_ve, :provider_system_env_enabled, true)
    original_api_key = System.get_env("CEREBRAS_API_KEY")
    original_base_url = System.get_env("CEREBRAS_BASE_URL")
    original_models = System.get_env("CEREBRAS_MODELS")
    original_timeout = System.get_env("CEREBRAS_TIMEOUT_MS")

    on_exit(fn ->
      Application.put_env(:chatbot_hub_ve, :provider_system_env_enabled, original_flag)
      restore_env("CEREBRAS_API_KEY", original_api_key)
      restore_env("CEREBRAS_BASE_URL", original_base_url)
      restore_env("CEREBRAS_MODELS", original_models)
      restore_env("CEREBRAS_TIMEOUT_MS", original_timeout)
    end)

    :ok
  end

  test "merges safe Cerebras runtime environment" do
    Application.put_env(:chatbot_hub_ve, :provider_system_env_enabled, true)
    System.put_env("CEREBRAS_API_KEY", "csk-test")
    System.put_env("CEREBRAS_BASE_URL", "http://localhost:4002/v1")
    System.put_env("CEREBRAS_MODELS", "gpt-oss-120b, ignored-empty, ")
    System.put_env("CEREBRAS_TIMEOUT_MS", "75000")

    config = RuntimeConfig.merge_system_env(api_key: nil, models: [])

    assert config[:api_key] == "csk-test"
    assert config[:base_url] == "http://localhost:4002/v1"
    assert config[:models] == ["gpt-oss-120b", "ignored-empty"]
    assert config[:timeout] == 75_000
  end

  test "can disable system env merging for tests" do
    Application.put_env(:chatbot_hub_ve, :provider_system_env_enabled, false)
    System.put_env("CEREBRAS_API_KEY", "csk-test")

    assert RuntimeConfig.merge_system_env(api_key: nil)[:api_key] == nil
  end

  defp restore_env(key, nil), do: System.delete_env(key)
  defp restore_env(key, value), do: System.put_env(key, value)
end
