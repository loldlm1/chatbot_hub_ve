defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Providers.Bumblebee do
  @behaviour AgenticAssistantPlatformVe.RAG.Embeddings.Provider

  alias AgenticAssistantPlatformVe.RAG.Embeddings.Error
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Request
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Response

  @provider "bumblebee"

  @impl true
  def embed(%Request{} = request, opts) do
    timeout = Keyword.get(opts, :timeout, bumblebee_config()[:timeout] || 10_000)

    request
    |> run_serving(opts, timeout)
    |> normalize_response(request)
  end

  defp run_serving(%Request{} = request, opts, timeout) do
    with {:ok, serving} <- resolve_serving(opts) do
      task =
        Task.async(fn ->
          case serving do
            fun when is_function(fun, 1) ->
              fun.(request.texts)

            %Nx.Serving{} ->
              Nx.Serving.run(serving, request.texts)

            name when is_atom(name) ->
              Nx.Serving.batched_run(name, request.texts)

            {:local, name} when is_atom(name) ->
              Nx.Serving.batched_run({:local, name}, request.texts)
          end
        end)

      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, output} -> {:ok, output}
        nil -> {:error, Error.timeout("Local embedding serving timed out")}
        {:exit, reason} -> {:error, Error.temporary_unavailable(inspect(reason))}
      end
    end
  end

  defp normalize_response({:ok, output}, %Request{} = request) do
    with {:ok, vectors} <- output_to_vectors(output, length(request.texts), request.dimensions) do
      Response.new(%{
        vectors: vectors,
        provider: @provider,
        model: request.model,
        dimensions: request.dimensions,
        usage: %{"input_count" => length(request.texts), "network" => false},
        metadata: %{"elixir_native" => true}
      })
    end
  end

  defp normalize_response({:error, %Error{} = error}, %Request{}), do: {:error, error}

  defp resolve_serving(opts) do
    case Keyword.get(opts, :serving, bumblebee_config()[:serving_name] || default_serving_name()) do
      fun when is_function(fun, 1) ->
        {:ok, fun}

      %Nx.Serving{} = serving ->
        {:ok, serving}

      name when is_atom(name) ->
        if Process.whereis(name) do
          {:ok, name}
        else
          {:error,
           Error.configuration_error("Local embedding serving is not running", %{
             serving: inspect(name)
           })}
        end

      {:local, name} = serving when is_atom(name) ->
        if Process.whereis(name) do
          {:ok, serving}
        else
          {:error,
           Error.configuration_error("Local embedding serving is not running", %{
             serving: inspect(serving)
           })}
        end

      other ->
        {:error,
         Error.configuration_error("Invalid local embedding serving", %{serving: inspect(other)})}
    end
  end

  defp output_to_vectors(output, expected_count, dimensions) do
    outputs =
      case output do
        values when is_list(values) -> values
        value -> [value]
      end

    cond do
      length(outputs) != expected_count ->
        {:error, Error.invalid_response("Embedding output count does not match request count")}

      true ->
        outputs
        |> Enum.map(&extract_vector/1)
        |> normalize_vectors(dimensions)
    end
  end

  defp extract_vector(%{embedding: embedding}), do: extract_vector(embedding)
  defp extract_vector(%{"embedding" => embedding}), do: extract_vector(embedding)

  defp extract_vector(%Nx.Tensor{} = tensor) do
    tensor
    |> Nx.backend_transfer(Nx.BinaryBackend)
    |> Nx.to_flat_list()
  end

  defp extract_vector(vector) when is_list(vector) do
    case vector do
      [nested] when is_list(nested) -> nested
      values -> values
    end
  end

  defp extract_vector(_output), do: :invalid

  defp normalize_vectors(vectors, dimensions) do
    if Enum.all?(vectors, &valid_vector?(&1, dimensions)) do
      {:ok, Enum.map(vectors, fn vector -> Enum.map(vector, &(&1 * 1.0)) end)}
    else
      {:error,
       Error.invalid_response("Embedding vector shape does not match configured dimensions")}
    end
  end

  defp valid_vector?(vector, dimensions) when is_list(vector) do
    length(vector) == dimensions and Enum.all?(vector, &(is_float(&1) or is_integer(&1)))
  end

  defp valid_vector?(_vector, _dimensions), do: false

  defp default_serving_name, do: AgenticAssistantPlatformVe.RAG.Embeddings.Serving

  defp bumblebee_config do
    :agentic_assistant_platform_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:bumblebee, [])
  end
end
