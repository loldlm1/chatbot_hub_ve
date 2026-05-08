defmodule ChatbotHubVe.LLM.Router do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response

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
             max_output_tokens: request.max_output_tokens || max_output_tokens()
         }
       }}
    end
  end

  def complete(%Request{} = request, opts \\ []) do
    with {:ok, route} <- prepare(request, opts) do
      complete_prepared(route, opts)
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
         %{response | provider: route.provider_name, model: route.model, latency_ms: latency_ms}}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, reason} ->
        {:error, Error.invalid_response(inspect(reason))}

      _other ->
        {:error, Error.invalid_response()}
    end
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
    case opts[:model] || request.model || llm_config()[:default_model] do
      model when is_binary(model) and model != "" ->
        {:ok, model}

      _other ->
        {:error, Error.configuration_error("LLM model is not configured")}
    end
  end

  defp max_output_tokens do
    llm_config()
    |> Keyword.get(:max_output_tokens, 240)
  end

  defp provider_to_string(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_to_string(provider) when is_binary(provider), do: provider
  defp provider_to_string(provider), do: inspect(provider)

  defp llm_config, do: Application.get_env(:chatbot_hub_ve, :llm, [])
end
