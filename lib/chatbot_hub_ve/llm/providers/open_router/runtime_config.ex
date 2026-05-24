defmodule ChatbotHubVe.LLM.Providers.OpenRouter.RuntimeConfig do
  def config do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> merge_system_env()
  end

  def merge_system_env(config) do
    if system_env_enabled?() do
      config
      |> maybe_put_api_key()
      |> maybe_put_models()
      |> maybe_put_optional_models()
      |> maybe_put_max_completion_tokens()
      |> maybe_put_provider_max_price()
      |> maybe_put_provider_min_throughput()
      |> maybe_put_provider_strategy()
      |> maybe_put_provider_data_collection()
      |> maybe_put_provider_ignores()
    else
      config
    end
  end

  defp maybe_put_api_key(config) do
    case System.get_env("OPENROUTER_API_KEY") do
      value when is_binary(value) and value != "" -> Keyword.put(config, :api_key, value)
      _other -> config
    end
  end

  defp maybe_put_models(config) do
    case System.get_env("OPENROUTER_MODELS") do
      value when is_binary(value) ->
        config
        |> Keyword.put(:models, parse_csv(value))
        |> maybe_clear_optional_models()

      _other ->
        config
    end
  end

  defp maybe_clear_optional_models(config) do
    case System.get_env("OPENROUTER_OPTIONAL_MODELS") do
      value when is_binary(value) -> config
      _other -> Keyword.put(config, :optional_models, [])
    end
  end

  defp maybe_put_optional_models(config) do
    case System.get_env("OPENROUTER_OPTIONAL_MODELS") do
      value when is_binary(value) -> Keyword.put(config, :optional_models, parse_csv(value))
      _other -> config
    end
  end

  defp maybe_put_max_completion_tokens(config) do
    case parse_positive_integer(System.get_env("OPENROUTER_MAX_COMPLETION_TOKENS")) do
      value when is_integer(value) -> Keyword.put(config, :max_completion_tokens, value)
      _other -> config
    end
  end

  defp maybe_put_provider_max_price(config) do
    prompt_price = parse_float(System.get_env("OPENROUTER_MAX_PROMPT_PRICE"))
    completion_price = parse_float(System.get_env("OPENROUTER_MAX_COMPLETION_PRICE"))

    if is_float(prompt_price) and is_float(completion_price) do
      provider_config = Keyword.get(config, :provider, %{})
      max_price = %{prompt: prompt_price, completion: completion_price}
      Keyword.put(config, :provider, Map.put(provider_config, :max_price, max_price))
    else
      config
    end
  end

  defp maybe_put_provider_min_throughput(config) do
    throughput_p90 =
      parse_positive_integer(System.get_env("OPENROUTER_PREFERRED_MIN_THROUGHPUT_P90"))

    if is_integer(throughput_p90) do
      provider_config = Keyword.get(config, :provider, %{})

      Keyword.put(
        config,
        :provider,
        Map.put(provider_config, :preferred_min_throughput, %{p90: throughput_p90})
      )
    else
      config
    end
  end

  defp maybe_put_provider_strategy(config) do
    case System.get_env("OPENROUTER_PROVIDER_STRATEGY") do
      value when value in ["capability_only", "capability_throughput_price"] ->
        provider_config = Keyword.get(config, :provider, %{})
        Keyword.put(config, :provider, Map.put(provider_config, :strategy, value))

      _other ->
        config
    end
  end

  defp maybe_put_provider_data_collection(config) do
    case System.get_env("OPENROUTER_DATA_COLLECTION") do
      value when value in ["allow", "deny"] ->
        provider_config = Keyword.get(config, :provider, %{})
        Keyword.put(config, :provider, Map.put(provider_config, :data_collection, value))

      _other ->
        config
    end
  end

  defp maybe_put_provider_ignores(config) do
    case System.get_env("OPENROUTER_PROVIDER_IGNORES") do
      value when is_binary(value) ->
        Keyword.put(config, :provider_ignores, %{"*" => parse_csv(value)})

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

  defp parse_float(value) when is_binary(value) do
    case Float.parse(value) do
      {price, ""} when price >= 0 -> price
      _other -> nil
    end
  end

  defp parse_float(_value), do: nil

  defp parse_positive_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> integer
      _other -> nil
    end
  end

  defp parse_positive_integer(_value), do: nil

  defp system_env_enabled? do
    Application.get_env(:chatbot_hub_ve, :provider_system_env_enabled, true)
  end
end
