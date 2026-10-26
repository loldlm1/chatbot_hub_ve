defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Serving do
  require Logger

  @default_model "sentence-transformers/all-MiniLM-L6-v2"
  @default_revision "1110a243fdf4706b3f48f1d95db1a4f5529b4d41"
  @default_name __MODULE__

  def children(rag_config \\ rag_config()) do
    bumblebee_config = Keyword.get(rag_config, :bumblebee, [])

    if rag_config[:embedding_provider] == :bumblebee and
         Keyword.get(bumblebee_config, :enabled, false) do
      serving_builder = Keyword.get(bumblebee_config, :serving_builder, &build_serving/1)

      case build_serving_with(serving_builder, bumblebee_config) do
        {:ok, serving} ->
          [
            {Nx.Serving,
             serving: serving,
             name: Keyword.get(bumblebee_config, :serving_name, @default_name),
             batch_size: Keyword.get(bumblebee_config, :batch_size, 8),
             batch_timeout: Keyword.get(bumblebee_config, :batch_timeout, 50)}
          ]

        {:error, reason} ->
          Logger.error(
            "Bumblebee embedding serving unavailable during boot; " <>
              "semantic RAG remains blocked until model loading succeeds: #{safe_reason(reason)}"
          )

          []
      end
    else
      []
    end
  end

  def build_serving(opts \\ []) do
    repository = repository(opts)

    with {:ok, model_info} <- load_model(repository),
         {:ok, tokenizer} <- load_tokenizer(repository) do
      {:ok,
       Bumblebee.Text.text_embedding(model_info, tokenizer,
         output_attribute: Keyword.get(opts, :output_attribute, :hidden_state),
         output_pool: Keyword.get(opts, :output_pool, :mean_pooling),
         embedding_processor: Keyword.get(opts, :embedding_processor, :l2_norm),
         compile: [
           batch_size: Keyword.get(opts, :batch_size, 8),
           sequence_length: Keyword.get(opts, :sequence_length, 128)
         ],
         defn_options: Keyword.get(opts, :defn_options, compiler: EXLA)
       )}
    else
      {:error, reason} -> {:error, reason}
    end
  rescue
    exception ->
      {:error, {exception.__struct__, Exception.message(exception)}}
  end

  def repository(opts \\ []) do
    model = Keyword.get(opts, :model_id, @default_model)
    revision = opts[:revision] || if(model == @default_model, do: @default_revision)
    repository_opts = Keyword.take(opts, [:cache_dir, :offline])

    repository_opts =
      if revision, do: Keyword.put(repository_opts, :revision, revision), else: repository_opts

    {:hf, model, repository_opts}
  end

  defp load_model(repository), do: Bumblebee.load_model(repository)
  defp load_tokenizer(repository), do: Bumblebee.load_tokenizer(repository)

  defp build_serving_with(serving_builder, opts) when is_function(serving_builder, 1) do
    serving_builder.(opts)
  rescue
    exception ->
      {:error, {exception.__struct__, Exception.message(exception)}}
  end

  defp build_serving_with(serving_builder, _opts) do
    {:error, {:invalid_serving_builder, inspect(serving_builder)}}
  end

  defp safe_reason(reason) do
    reason
    |> inspect()
    |> String.replace(~r/\s+/, " ")
    |> String.slice(0, 300)
  end

  defp rag_config, do: Application.get_env(:agentic_assistant_platform_ve, :rag, [])
end
