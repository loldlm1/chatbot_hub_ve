defmodule ChatbotHubVe.LLM.LiveOpenRouter do
  @moduledoc """
  Staging-safe OpenRouter Free-model policy for explicit live QA and widget demos.
  """

  @free_models [
    "nvidia/nemotron-nano-9b-v2:free",
    "openai/gpt-oss-20b:free",
    "google/gemma-4-26b-a4b-it:free",
    "openai/gpt-oss-120b:free"
  ]

  @strict_free_models [
    "nvidia/nemotron-nano-9b-v2:free"
  ]

  @default_free_model "openai/gpt-oss-120b:free"
  @default_daily_attempt_limit 3
  @max_daily_attempt_limit 1_000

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
  def strict_free_model?(model), do: model in @strict_free_models

  def free_provider_policy(model \\ nil) do
    %{
      allow_fallbacks: true,
      require_parameters: strict_free_model?(model),
      sort: "price",
      max_price: %{prompt: 0.0, completion: 0.0}
    }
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
end
