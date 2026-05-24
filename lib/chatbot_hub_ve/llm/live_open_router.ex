defmodule ChatbotHubVe.LLM.LiveOpenRouter do
  @moduledoc """
  Staging-safe OpenRouter route policies for explicit live QA and widget demos.
  """

  @free_models [
    "nvidia/nemotron-nano-9b-v2:free",
    "openai/gpt-oss-20b:free",
    "google/gemma-4-26b-a4b-it:free",
    "openai/gpt-oss-120b:free"
  ]

  @default_free_model "openai/gpt-oss-120b:free"
  @default_daily_attempt_limit 3
  @max_daily_attempt_limit 1_000
  @default_paid_throughput_p90 50
  @default_paid_provider_strategy "capability_throughput_price"
  @provider_strategies ~w(capability_only capability_throughput_price)

  def free_models, do: @free_models
  def default_free_model, do: @default_free_model
  def default_daily_attempt_limit, do: @default_daily_attempt_limit
  def max_daily_attempt_limit, do: @max_daily_attempt_limit
  def provider_strategies, do: @provider_strategies

  def model_options do
    [
      {"NVIDIA Nemotron Nano 9B V2 Free", "nvidia/nemotron-nano-9b-v2:free"},
      {"OpenAI GPT OSS 20B Free", "openai/gpt-oss-20b:free"},
      {"Google Gemma 4 26B A4B Free", "google/gemma-4-26b-a4b-it:free"},
      {"OpenAI GPT OSS 120B Free", "openai/gpt-oss-120b:free"}
    ]
  end

  def allowed_model?(model), do: model in @free_models

  def free_provider_policy(_model \\ nil) do
    %{
      allow_fallbacks: true,
      require_parameters: true,
      data_collection: "deny",
      sort: "price",
      max_price: %{prompt: 0.0, completion: 0.0}
    }
  end

  def paid_provider_policy(model \\ nil, opts \\ []) do
    strategy =
      Keyword.get(opts, :provider_strategy) ||
        runtime_provider_strategy(model) ||
        @default_paid_provider_strategy

    throughput_p90 =
      Keyword.get(opts, :preferred_min_throughput_p90) ||
        runtime_preferred_min_throughput_p90() ||
        @default_paid_throughput_p90

    %{
      allow_fallbacks: true,
      require_parameters: true,
      data_collection: runtime_data_collection(),
      strategy: strategy
    }
    |> apply_provider_strategy(strategy, throughput_p90)
    |> maybe_put_provider_ignores(runtime_provider_ignores(model))
  end

  def llm_opts(model, opts \\ [])

  def llm_opts(model, opts) when is_binary(model) do
    [
      provider: :openrouter,
      live_qa: true,
      tools_enabled: false,
      reasoning: false,
      provider_policy: free_provider_policy(model),
      models: [model]
    ]
    |> maybe_put(:live_qa_daily_attempt_limit, Keyword.get(opts, :daily_attempt_limit))
  end

  def llm_opts(_model, _opts), do: []

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp apply_provider_strategy(policy, "capability_only", _throughput_p90), do: policy

  defp apply_provider_strategy(policy, _strategy, throughput_p90) do
    policy
    |> Map.put(:preferred_min_throughput, %{p90: throughput_p90})
    |> Map.put(:sort, %{by: "price", partition: "model"})
  end

  defp maybe_put_provider_ignores(policy, []), do: policy
  defp maybe_put_provider_ignores(policy, providers), do: Map.put(policy, :ignore, providers)

  defp runtime_preferred_min_throughput_p90 do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:provider, %{})
    |> provider_value(:preferred_min_throughput)
    |> provider_value(:p90)
  end

  defp runtime_provider_strategy(model) do
    model_strategy(model) ||
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider, %{})
      |> provider_value(:strategy)
      |> valid_provider_strategy()
  end

  defp runtime_data_collection do
    value =
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider, %{})
      |> provider_value(:data_collection)

    if value in ["allow", "deny"], do: value, else: "deny"
  end

  defp runtime_provider_ignores(model) do
    ignores =
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider_ignores, %{})

    ignores
    |> provider_ignores_for("*")
    |> Kernel.++(provider_ignores_for(ignores, model))
    |> Enum.uniq()
  end

  defp model_strategy(model) when is_binary(model) do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:provider_strategies, %{})
    |> provider_value(model)
    |> valid_provider_strategy()
  end

  defp model_strategy(_model), do: nil

  defp provider_ignores_for(ignores, key) when is_map(ignores) and is_binary(key) do
    ignores
    |> provider_value(key)
    |> normalize_provider_ignores()
  end

  defp provider_ignores_for(_ignores, _key), do: []

  defp normalize_provider_ignores(providers) when is_list(providers) do
    providers
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp normalize_provider_ignores(providers) when is_binary(providers) do
    providers
    |> String.split(",", trim: true)
    |> normalize_provider_ignores()
  end

  defp normalize_provider_ignores(_providers), do: []

  defp valid_provider_strategy(strategy) when strategy in @provider_strategies, do: strategy
  defp valid_provider_strategy(_strategy), do: nil

  defp provider_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, to_string(key))

  defp provider_value(_value, _key), do: nil
end
