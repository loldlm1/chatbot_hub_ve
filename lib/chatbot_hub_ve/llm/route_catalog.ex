defmodule ChatbotHubVe.LLM.RouteCatalog do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.LLM.OpenRouterModel

  def route_ids do
    OpenRouterCatalog.tenant_selectable_route_ids()
  end

  def options do
    OpenRouterCatalog.validated_models()
    |> Enum.map(fn model -> {route_label(model), OpenRouterModel.route_id(model)} end)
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
    with "openrouter/" <> model_id <- route_id,
         {:ok, %OpenRouterModel{} = model} <- OpenRouterCatalog.fetch_model_by_model_id(model_id),
         true <- model.status == "validated" and model.enabled do
      {:ok,
       %{
         id: OpenRouterModel.route_id(model),
         provider: :openrouter,
         model: model.model_id,
         label: route_label(model)
       }}
    else
      _reason ->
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
    with {:ok, route} <- fetch(route_id) do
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
    model = String.trim(model)

    if String.starts_with?(model, "openrouter/") do
      model
    else
      "openrouter/" <> model
    end
  end

  def from_legacy_model(_model), do: default_route_id()

  def legacy_model(route_id) do
    case fetch(route_id) do
      {:ok, %{model: model}} -> model
      {:error, _error} -> default_model_id()
    end
  end

  defp llm_opts(%{provider: :openrouter, model: model}, opts) do
    base_opts = [
      provider: :openrouter,
      model: model,
      models: [model],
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
          provider_profile: Keyword.get(opts, :openrouter_provider_strategy)
        )
      )
    end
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
    with {:ok, route} <- fetch(route_id) do
      {:ok, route_candidates(route, opts, candidate_offset)}
    end
  end

  defp route_label(%OpenRouterModel{label: label}) when is_binary(label) and label != "",
    do: label

  defp route_label(%OpenRouterModel{model_id: model_id}), do: "OpenRouter #{model_id}"

  defp route_candidates(%{provider: :openrouter, model: model} = route, opts, candidate_offset) do
    [
      candidate_attrs(
        route,
        candidate_offset + 1,
        "primary",
        [model],
        llm_opts(route, opts)
      )
    ]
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
    provider_strategy = provider_profile(llm_opts[:provider_policy])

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

  defp provider_profile(%{} = provider_policy) do
    Map.get(provider_policy, :profile) ||
      Map.get(provider_policy, "profile") ||
      Map.get(provider_policy, :strategy) ||
      Map.get(provider_policy, "strategy")
  end

  defp provider_profile(_provider_policy), do: nil

  defp default_route_id do
    OpenRouterCatalog.default_route_ids()
    |> List.first()
    |> case do
      route_id when is_binary(route_id) -> route_id
      nil -> "openrouter/openai/gpt-5.4-nano"
    end
  end

  defp default_model_id do
    default_route_id()
    |> String.replace_prefix("openrouter/", "")
  end
end
