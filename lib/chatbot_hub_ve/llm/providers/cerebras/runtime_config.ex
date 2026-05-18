defmodule ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig do
  def config do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:cerebras, [])
    |> merge_system_env()
  end

  def merge_system_env(config) do
    if system_env_enabled?() do
      config
      |> maybe_put_api_key()
      |> maybe_put_base_url()
      |> maybe_put_models()
      |> maybe_put_timeout()
    else
      config
    end
  end

  defp maybe_put_api_key(config) do
    case System.get_env("CEREBRAS_API_KEY") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :api_key, value)
      _other -> config
    end
  end

  defp maybe_put_base_url(config) do
    case System.get_env("CEREBRAS_BASE_URL") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :base_url, value)
      _other -> config
    end
  end

  defp maybe_put_models(config) do
    case System.get_env("CEREBRAS_MODELS") do
      value when is_binary(value) -> Keyword.put(config, :models, parse_csv(value))
      _other -> config
    end
  end

  defp maybe_put_timeout(config) do
    case System.get_env("CEREBRAS_TIMEOUT_MS") do
      value when is_binary(value) ->
        case Integer.parse(value) do
          {timeout, ""} when timeout > 0 -> Keyword.put(config, :timeout, timeout)
          _other -> config
        end

      _other ->
        config
    end
  end

  defp parse_csv(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp system_env_enabled? do
    Application.get_env(:chatbot_hub_ve, :provider_system_env_enabled, true)
  end
end
