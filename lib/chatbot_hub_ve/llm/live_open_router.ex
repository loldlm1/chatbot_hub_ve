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

  def free_models, do: @free_models
  def default_free_model, do: @default_free_model
  def default_daily_attempt_limit, do: @default_daily_attempt_limit
  def max_daily_attempt_limit, do: @max_daily_attempt_limit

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
    throughput_p90 =
      Keyword.get(opts, :preferred_min_throughput_p90) ||
        runtime_preferred_min_throughput_p90() ||
        @default_paid_throughput_p90

    %{
      allow_fallbacks: true,
      require_parameters: true,
      data_collection: "deny",
      sort: "throughput"
    }
    |> maybe_put_preferred_min_throughput(model, throughput_p90)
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

  defp maybe_put_preferred_min_throughput(policy, "openai/gpt-oss-120b", throughput_p90)
       when is_integer(throughput_p90) and throughput_p90 > 0 do
    Map.put(policy, :preferred_min_throughput, %{p90: throughput_p90})
  end

  defp maybe_put_preferred_min_throughput(policy, _model, _throughput_p90), do: policy

  defp runtime_preferred_min_throughput_p90 do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:provider, %{})
    |> provider_value(:preferred_min_throughput)
    |> provider_value(:p90)
  end

  defp provider_value(map, key) when is_map(map),
    do: Map.get(map, key) || Map.get(map, to_string(key))

  defp provider_value(_value, _key), do: nil
end
