defmodule AgenticAssistantPlatformVe.LLM.LiveOpenRouter do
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
  @default_paid_provider_profile "weighted"
  @provider_profiles ~w(none weighted)

  def free_models, do: @free_models
  def default_free_model, do: @default_free_model
  def default_daily_attempt_limit, do: @default_daily_attempt_limit
  def max_daily_attempt_limit, do: @max_daily_attempt_limit
  def provider_profiles, do: @provider_profiles
  def provider_strategies, do: @provider_profiles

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
    profile =
      Keyword.get(opts, :provider_profile) ||
        Keyword.get(opts, :provider_strategy) ||
        runtime_provider_profile(model) ||
        @default_paid_provider_profile

    %{
      allow_fallbacks: true,
      require_parameters: true,
      data_collection: runtime_data_collection()
    }
    |> apply_provider_profile(
      valid_provider_profile(profile) || @default_paid_provider_profile,
      model
    )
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

  defp apply_provider_profile(policy, "none", _model), do: Map.put(policy, :profile, "none")

  defp apply_provider_profile(policy, "weighted", model) when is_binary(model) do
    {policy, ranking} =
      AgenticAssistantPlatformVe.LLM.OpenRouterProviderRanking.weighted_policy_for_model(
        model,
        Map.put(policy, :profile, "weighted")
      )

    if ranking.order == [] do
      policy
      |> Map.put(:profile, "none")
      |> Map.put(:degraded_from_profile, "weighted")
    else
      policy
    end
  end

  defp apply_provider_profile(policy, "weighted", _model), do: Map.put(policy, :profile, "none")

  defp maybe_put_provider_ignores(policy, []), do: policy
  defp maybe_put_provider_ignores(policy, providers), do: Map.put(policy, :ignore, providers)

  defp runtime_provider_profile(model) do
    model_profile(model) ||
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider, %{})
      |> provider_value(:profile)
      |> valid_provider_profile()
  end

  defp runtime_data_collection do
    value =
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider, %{})
      |> provider_value(:data_collection)

    if value in ["allow", "deny"], do: value, else: "deny"
  end

  defp runtime_provider_ignores(model) do
    ignores =
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:provider_ignores, %{})

    ignores
    |> provider_ignores_for("*")
    |> Kernel.++(provider_ignores_for(ignores, model))
    |> Enum.uniq()
  end

  defp model_profile(model) when is_binary(model) do
    openrouter_config =
      :agentic_assistant_platform_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])

    openrouter_config
    |> Keyword.get(:provider_profiles, %{})
    |> provider_value(model)
    |> valid_provider_profile() ||
      openrouter_config
      |> Keyword.get(:provider_strategies, %{})
      |> provider_value(model)
      |> valid_provider_profile()
  end

  defp model_profile(_model), do: nil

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

  defp valid_provider_profile("capability_only"), do: "none"
  defp valid_provider_profile("capability_throughput_price"), do: "weighted"
  defp valid_provider_profile(profile) when profile in @provider_profiles, do: profile
  defp valid_provider_profile(_profile), do: nil

  defp provider_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, to_string(key))

  defp provider_value(_value, _key), do: nil
end
