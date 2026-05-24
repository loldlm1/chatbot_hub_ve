defmodule ChatbotHubVe.LLM.Router do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent

  def prepare(%Request{} = request, opts \\ []) do
    with {:ok, provider_name, provider_module} <- resolve_provider(opts),
         {:ok, model} <- resolve_model(request, opts) do
      {:ok,
       %{
         provider_name: provider_name,
         provider_module: provider_module,
         model: model,
         request: %{
           request
           | model: model,
             max_output_tokens: request.max_output_tokens || max_output_tokens(provider_name)
         }
       }}
    end
  end

  def complete(%Request{} = request, opts \\ []) do
    with {:ok, route} <- prepare(request, opts) do
      complete_prepared(route, opts)
    end
  end

  def stream(%Request{} = request, opts \\ []) do
    with {:ok, route} <- prepare(request, opts) do
      stream_prepared(route, opts)
    end
  end

  def complete_prepared(
        %{provider_module: provider_module, request: %Request{} = request} = route,
        opts
      ) do
    started_at = System.monotonic_time(:millisecond)

    case provider_module.complete(request, opts) do
      {:ok, %Response{} = response} ->
        latency_ms =
          response.latency_ms || max(System.monotonic_time(:millisecond) - started_at, 0)

        {:ok,
         %{
           response
           | provider: route.provider_name,
             model: response.model || route.model,
             latency_ms: latency_ms
         }}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, Error.invalid_response(inspect(reason))}

      _other ->
        {:error, Error.invalid_response()}
    end
  end

  def stream_prepared(%{provider_module: provider_module, request: %Request{}} = route, opts) do
    case provider_module.stream(route.request, opts) do
      {:ok, stream} ->
        {:ok, normalize_stream(stream, route)}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, Error.invalid_response(inspect(reason))}

      _other ->
        {:error, Error.invalid_response()}
    end
  end

  defp normalize_stream(stream, route) do
    Stream.map(stream, fn
      %StreamEvent{type: :completed, response: %Response{} = response} = event ->
        response = %{
          response
          | provider: route.provider_name,
            model: response.model || route.model
        }

        %{event | response: response}

      %StreamEvent{} = event ->
        event
    end)
  end

  defp resolve_provider(opts) do
    provider_name = opts[:provider] || llm_config()[:default_provider]

    cond do
      module = opts[:provider_module] ->
        {:ok, provider_to_string(provider_name || :custom), module}

      module = Keyword.get(llm_config()[:providers] || [], provider_name) ->
        {:ok, provider_to_string(provider_name), module}

      true ->
        {:error,
         Error.configuration_error("LLM provider is not configured", %{
           provider: provider_to_string(provider_name || :unknown)
         })}
    end
  end

  defp resolve_model(%Request{} = request, opts) do
    case opts[:model] || request.model || default_model(opts) do
      model when is_binary(model) and model != "" ->
        validate_model(model, opts)

      _other ->
        {:error, Error.configuration_error("LLM model is not configured")}
    end
  end

  defp validate_model(model, opts) do
    if catalog_validated_provider?(opts) do
      case ModelCatalog.fetch(model) do
        {:ok, _model} -> {:ok, model}
        {:error, error} -> {:error, error}
      end
    else
      {:ok, model}
    end
  end

  defp default_model(opts) do
    cond do
      openrouter_provider?(opts) ->
        llm_config()
        |> Keyword.get(:openrouter, [])
        |> Keyword.get(:models, [])
        |> List.first()

      cerebras_provider?(opts) ->
        llm_config()
        |> Keyword.get(:cerebras, [])
        |> Keyword.get(:models, [])
        |> List.first()

      true ->
        llm_config()[:default_model]
    end
  end

  defp catalog_validated_provider?(opts),
    do: openrouter_provider?(opts) or cerebras_provider?(opts)

  defp openrouter_provider?(opts) do
    provider = opts[:provider] || llm_config()[:default_provider]
    provider in [:openrouter, "openrouter"]
  end

  defp cerebras_provider?(opts) do
    provider = opts[:provider] || llm_config()[:default_provider]
    provider in [:cerebras, "cerebras"]
  end

  defp max_output_tokens("openrouter"), do: provider_max_output_tokens(:openrouter)
  defp max_output_tokens("cerebras"), do: provider_max_output_tokens(:cerebras)
  defp max_output_tokens(_provider), do: default_max_output_tokens()

  defp provider_max_output_tokens(provider) do
    llm_config()
    |> Keyword.get(provider, [])
    |> Keyword.get(:max_completion_tokens)
    |> positive_integer_or(default_max_output_tokens())
  end

  defp default_max_output_tokens do
    llm_config()
    |> Keyword.get(:max_output_tokens, 240)
    |> positive_integer_or(240)
  end

  defp positive_integer_or(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer_or(_value, default), do: default

  defp provider_to_string(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_to_string(provider) when is_binary(provider), do: provider
  defp provider_to_string(provider), do: inspect(provider)

  defp llm_config, do: Application.get_env(:chatbot_hub_ve, :llm, [])
end
