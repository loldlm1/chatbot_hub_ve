defmodule AgenticAssistantPlatformVe.RAG.Embeddings do
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Request
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Response
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def embed_texts(%Scope{} = scope, texts, opts \\ []) when is_list(texts) do
    with {:ok, provider_name, provider_module} <- resolve_provider(opts),
         {:ok, model} <- resolve_model(opts),
         dimensions <- dimensions(opts),
         {:ok, request} <-
           Request.new(scope, %{
             texts: texts,
             model: model,
             dimensions: dimensions,
             metadata: Keyword.get(opts, :metadata, %{})
           }) do
      case provider_module.embed(request, opts) do
        {:ok, %Response{} = response} ->
          validate_response(response, provider_name, model, dimensions)

        {:error, %Error{} = error} ->
          {:error, error}

        {:error, reason} ->
          {:error, Error.invalid_response(inspect(reason))}

        _other ->
          {:error, Error.invalid_response()}
      end
    else
      {:error, %Error{} = error} -> {:error, error}
      {:error, :invalid_request} -> {:error, Error.invalid_request()}
    end
  end

  def embedding_dimensions(opts \\ []), do: dimensions(opts)

  def embedding_model(opts \\ []) do
    case Keyword.get(opts, :model) do
      model when is_binary(model) and model != "" -> model
      _other -> configured_model(provider_name(opts))
    end
  end

  defp validate_response(%Response{} = response, provider_name, model, dimensions) do
    if response.dimensions == dimensions and
         Enum.all?(response.vectors, &(length(&1) == dimensions)) do
      {:ok, %{response | provider: provider_to_string(provider_name), model: model}}
    else
      {:error, Error.invalid_response("Embedding dimensions do not match")}
    end
  end

  defp resolve_provider(opts) do
    provider_name = provider_name(opts)

    cond do
      module = opts[:provider_module] ->
        {:ok, provider_name || :custom, module}

      module = Keyword.get(rag_config()[:embedding_providers] || [], provider_name) ->
        {:ok, provider_name, module}

      true ->
        {:error,
         Error.configuration_error("Embedding provider is not configured", %{
           provider: provider_to_string(provider_name || :unknown)
         })}
    end
  end

  defp resolve_model(opts) do
    case embedding_model(opts) do
      model when is_binary(model) and model != "" -> {:ok, model}
      _other -> {:error, Error.configuration_error("Embedding model is not configured")}
    end
  end

  defp provider_name(opts), do: Keyword.get(opts, :provider, rag_config()[:embedding_provider])

  defp configured_model(:bumblebee) do
    rag_config()
    |> Keyword.get(:bumblebee, [])
    |> Keyword.get(:model_id, rag_config()[:embedding_model])
  end

  defp configured_model(_provider), do: rag_config()[:embedding_model]

  defp dimensions(opts) do
    Keyword.get(opts, :dimensions, rag_config()[:embedding_dimensions] || 384)
  end

  defp provider_to_string(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_to_string(provider) when is_binary(provider), do: provider
  defp provider_to_string(provider), do: inspect(provider)

  defp rag_config, do: Application.get_env(:agentic_assistant_platform_ve, :rag, [])
end
