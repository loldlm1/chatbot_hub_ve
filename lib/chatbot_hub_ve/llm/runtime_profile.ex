defmodule ChatbotHubVe.LLM.RuntimeProfile do
  alias ChatbotHubVe.LLM.LiveCerebras
  alias ChatbotHubVe.LLM.LiveOpenRouter

  @profiles ~w(demo live_basic live_production_like live_agentic)

  def profiles, do: @profiles

  def live_profile?(profile), do: profile in (@profiles -- ["demo"])

  def chat_response_attrs(profile, model, opts \\ [])

  def chat_response_attrs("demo", _model, _opts) do
    [model: "fake:test", llm_opts: [provider: :fake, runtime_profile: "demo"]]
  end

  def chat_response_attrs(profile, model, opts)
      when profile in ["live_basic", "live_production_like", "live_agentic"] and
             is_binary(model) do
    [
      model: api_model(model),
      llm_opts:
        model
        |> live_llm_opts(daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit))
        |> Keyword.put(:runtime_profile, profile)
        |> apply_profile(profile, opts)
    ]
  end

  def chat_response_attrs(_profile, _model, _opts), do: chat_response_attrs("demo", nil, [])

  def summary("demo"), do: %{reasoning: false, tools: false, live: false}
  def summary("live_basic"), do: %{reasoning: false, tools: false, live: true}
  def summary("live_production_like"), do: %{reasoning: true, tools: false, live: true}
  def summary("live_agentic"), do: %{reasoning: true, tools: true, live: true}
  def summary(_profile), do: summary("demo")

  defp api_model(model) do
    cond do
      LiveCerebras.allowed_model?(model) -> LiveCerebras.api_model(model)
      true -> model
    end
  end

  defp live_llm_opts(model, opts) do
    cond do
      LiveCerebras.allowed_model?(model) -> LiveCerebras.llm_opts(model, opts)
      true -> LiveOpenRouter.llm_opts(model, opts)
    end
  end

  defp apply_profile(opts, "live_basic", _profile_opts) do
    opts
    |> Keyword.put(:max_attempts, 1)
    |> Keyword.put(:tools_enabled, false)
    |> Keyword.put(:reasoning, false)
  end

  defp apply_profile(opts, "live_production_like", _profile_opts) do
    opts
    |> Keyword.put(:max_attempts, 1)
    |> Keyword.put(:tools_enabled, false)
    |> Keyword.delete(:reasoning)
  end

  defp apply_profile(opts, "live_agentic", profile_opts) do
    opts
    |> Keyword.put(:max_attempts, 1)
    |> Keyword.put(:tools_enabled, true)
    |> Keyword.put(:live_facts_enabled, Keyword.get(profile_opts, :live_facts_enabled, false))
    |> Keyword.delete(:reasoning)
    |> maybe_disable_provider_incompatible_tools()
  end

  defp maybe_disable_provider_incompatible_tools(opts) do
    if Keyword.get(opts, :provider) == :cerebras do
      opts
      |> Keyword.put(:tools_enabled, false)
      |> Keyword.put(:tool_contract_mode, :structured_output_without_tools)
    else
      opts
    end
  end
end
