defmodule ChatbotHubVe.LLM.RouteCatalog do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.LiveCerebras
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.ModelCatalog

  @routes %{
    "openrouter/openai/gpt-oss-120b:free" => %{
      provider: :openrouter,
      model: "openai/gpt-oss-120b:free",
      label: "OpenRouter GPT OSS 120B Free"
    },
    "openrouter/openai/gpt-oss-20b:free" => %{
      provider: :openrouter,
      model: "openai/gpt-oss-20b:free",
      label: "OpenRouter GPT OSS 20B Free"
    },
    "openrouter/google/gemma-4-26b-a4b-it:free" => %{
      provider: :openrouter,
      model: "google/gemma-4-26b-a4b-it:free",
      label: "OpenRouter Gemma 4 26B A4B Free"
    },
    "openrouter/nvidia/nemotron-nano-9b-v2:free" => %{
      provider: :openrouter,
      model: "nvidia/nemotron-nano-9b-v2:free",
      label: "OpenRouter Nemotron Nano 9B V2 Free"
    },
    "openrouter/openai/gpt-5.4-nano" => %{
      provider: :openrouter,
      model: "openai/gpt-5.4-nano",
      label: "OpenRouter GPT 5.4 Nano"
    },
    "openrouter/openai/gpt-oss-120b" => %{
      provider: :openrouter,
      model: "openai/gpt-oss-120b",
      label: "OpenRouter GPT OSS 120B"
    },
    "openrouter/openai/gpt-oss-20b" => %{
      provider: :openrouter,
      model: "openai/gpt-oss-20b",
      label: "OpenRouter GPT OSS 20B"
    },
    "openrouter/google/gemma-4-26b-a4b-it" => %{
      provider: :openrouter,
      model: "google/gemma-4-26b-a4b-it",
      label: "OpenRouter Gemma 4 26B A4B"
    },
    "openrouter/google/gemma-4-31b-it" => %{
      provider: :openrouter,
      model: "google/gemma-4-31b-it",
      label: "OpenRouter Gemma 4 31B"
    },
    "cerebras/gpt-oss-120b" => %{
      provider: :cerebras,
      model: "gpt-oss-120b",
      label: "Cerebras GPT OSS 120B"
    }
  }

  def route_ids do
    @routes
    |> Map.keys()
    |> Enum.sort()
  end

  def options do
    @routes
    |> Enum.map(fn {id, route} -> {route.label, id} end)
    |> Enum.sort()
  end

  def normalize_route_ids(route_ids) when is_list(route_ids) do
    route_ids
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  def normalize_route_ids(_route_ids), do: []

  def fetch(route_id) when is_binary(route_id) do
    case Map.fetch(@routes, route_id) do
      {:ok, route} ->
        {:ok, Map.put(route, :id, route_id)}

      :error ->
        {:error,
         Error.configuration_error("LLM route is not allowed", %{
           route_id: String.slice(route_id, 0, 180)
         })}
    end
  end

  def fetch(_route_id), do: {:error, Error.configuration_error("LLM route is not configured")}

  def first_route_attrs(route_ids, opts \\ []) do
    case normalize_route_ids(route_ids) do
      [route_id | _rest] -> route_attrs(route_id, opts)
      [] -> {:error, Error.configuration_error("No LLM routes configured")}
    end
  end

  def route_attrs(route_id, opts \\ []) do
    with {:ok, route} <- fetch(route_id),
         :ok <- validate_route_model(route) do
      {:ok, %{route_id: route.id, model: route.model, llm_opts: llm_opts(route, opts)}}
    end
  end

  def route_candidate_attrs(route_ids, opts \\ []) do
    route_ids = normalize_route_ids(route_ids)

    if route_ids == [] do
      {:error, Error.configuration_error("No LLM routes configured")}
    else
      route_ids
      |> Enum.reduce_while({:ok, []}, fn route_id, {:ok, candidates} ->
        case route_candidate_attrs_for(route_id, opts, length(candidates)) do
          {:ok, route_candidates} -> {:cont, {:ok, candidates ++ route_candidates}}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end
  end

  def from_legacy_model(model) when is_binary(model) do
    cond do
      LiveCerebras.allowed_model?(model) -> model
      true -> "openrouter/" <> model
    end
  end

  def from_legacy_model(_model), do: "openrouter/" <> LiveOpenRouter.default_free_model()

  def legacy_model(route_id) do
    case fetch(route_id) do
      {:ok, %{provider: :cerebras, id: id}} -> id
      {:ok, %{model: model}} -> model
      {:error, _error} -> LiveOpenRouter.default_free_model()
    end
  end

  defp validate_route_model(%{model: model}) do
    if ModelCatalog.allowed?(model), do: :ok, else: {:error, Error.configuration_error()}
  end

  defp llm_opts(%{provider: :openrouter, model: model}, opts) do
    models =
      if String.ends_with?(model, ":free"),
        do: [model],
        else: paid_model_fallbacks(model, opts)

    base_opts = [
      provider: :openrouter,
      model: model,
      models: models,
      reasoning_policy: "request_metadata"
    ]

    if String.ends_with?(model, ":free") do
      base_opts
      |> Keyword.put(:reasoning, false)
      |> Keyword.put(:reasoning_policy, "disabled_free_route_compatibility")
      |> Keyword.put(:provider_policy, LiveOpenRouter.free_provider_policy(model))
      |> maybe_mark_live_qa(model, opts)
    else
      base_opts
      |> Keyword.put(
        :provider_policy,
        LiveOpenRouter.paid_provider_policy(model,
          provider_strategy: Keyword.get(opts, :openrouter_provider_strategy)
        )
      )
    end
  end

  defp llm_opts(%{provider: :cerebras, id: route_id}, opts) do
    LiveCerebras.llm_opts(route_id, daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit))
  end

  defp maybe_mark_live_qa(opts, model, attrs) do
    if String.ends_with?(model, ":free") do
      opts
      |> Keyword.put(:live_qa, true)
      |> maybe_put(:live_qa_daily_attempt_limit, Keyword.get(attrs, :daily_attempt_limit))
    else
      opts
    end
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp route_candidate_attrs_for(route_id, opts, candidate_offset) do
    with {:ok, route} <- fetch(route_id),
         :ok <- validate_route_model(route) do
      {:ok, route_candidates(route, opts, candidate_offset)}
    end
  end

  defp route_candidates(%{provider: :openrouter, model: model} = route, opts, candidate_offset) do
    if String.ends_with?(model, ":free") do
      [
        candidate_attrs(
          route,
          candidate_offset + 1,
          "primary",
          [model],
          llm_opts(route, opts)
        )
      ]
    else
      primary_opts =
        openrouter_candidate_opts(
          model,
          [model],
          Keyword.get(opts, :openrouter_provider_strategy)
        )
        |> Keyword.put(:reasoning_policy, "request_metadata")

      primary_strategy = provider_strategy(primary_opts[:provider_policy])

      fallback_strategy =
        Keyword.get(opts, :openrouter_fallback_provider_strategy) ||
          "capability_throughput_price"

      fallback_models =
        opts
        |> configured_openrouter_model_fallbacks()
        |> maybe_drop_primary_model_fallback(model, primary_strategy, fallback_strategy)

      fallback_candidates =
        case fallback_models do
          [] ->
            []

          [fallback_model | _rest] ->
            fallback_opts =
              openrouter_candidate_opts(fallback_model, fallback_models, fallback_strategy)
              |> Keyword.put(:reasoning_policy, "request_metadata")

            [
              candidate_attrs(
                route,
                candidate_offset + 2,
                "model_fallback",
                fallback_models,
                fallback_opts
              )
            ]
        end

      [
        candidate_attrs(route, candidate_offset + 1, "primary", [model], primary_opts)
        | fallback_candidates
      ]
    end
  end

  defp route_candidates(route, opts, candidate_offset) do
    [
      candidate_attrs(
        route,
        candidate_offset + 1,
        "primary",
        [route.model],
        llm_opts(route, opts)
      )
    ]
  end

  defp candidate_attrs(route, index, role, models, llm_opts) do
    model = List.first(models) || route.model
    provider_strategy = provider_strategy(llm_opts[:provider_policy])

    %{
      route_id: route.id,
      candidate_id: "#{route.id}:#{role}:#{index}",
      candidate_index: index,
      candidate_role: role,
      model: model,
      models: models,
      llm_opts:
        llm_opts
        |> Keyword.put(:model, model)
        |> Keyword.put(:models, models)
        |> Keyword.put(:route_candidate_id, "#{route.id}:#{role}:#{index}")
        |> Keyword.put(:route_candidate_index, index)
        |> Keyword.put(:route_candidate_role, role)
        |> Keyword.put(:route_candidate_models, models)
        |> maybe_put(:route_candidate_provider_strategy, provider_strategy)
    }
  end

  defp openrouter_candidate_opts(model, models, provider_strategy) do
    [
      provider: :openrouter,
      model: model,
      models: models,
      provider_policy:
        LiveOpenRouter.paid_provider_policy(model, provider_strategy: provider_strategy)
    ]
  end

  defp paid_model_fallbacks(model, opts) do
    configured = configured_openrouter_model_fallbacks(opts)

    [model | configured]
    |> Enum.uniq()
    |> case do
      [] -> [model]
      models -> models
    end
  end

  defp configured_openrouter_model_fallbacks(opts) do
    opts
    |> Keyword.get(:openrouter_model_fallbacks, [])
    |> List.wrap()
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp provider_strategy(%{} = provider_policy) do
    Map.get(provider_policy, :strategy) || Map.get(provider_policy, "strategy")
  end

  defp provider_strategy(_provider_policy), do: nil

  defp maybe_drop_primary_model_fallback(models, model, primary_strategy, fallback_strategy)
       when primary_strategy == fallback_strategy do
    Enum.reject(models, &(&1 == model))
  end

  defp maybe_drop_primary_model_fallback(models, _model, _primary_strategy, _fallback_strategy),
    do: models
end
