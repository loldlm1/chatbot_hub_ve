defmodule AgenticAssistantPlatformVe.RAG.Embeddings.Serving do
  @default_model "sentence-transformers/all-MiniLM-L6-v2"
  @default_name __MODULE__

  def children do
    rag_config = rag_config()
    bumblebee_config = Keyword.get(rag_config, :bumblebee, [])

    if rag_config[:embedding_provider] == :bumblebee and
         Keyword.get(bumblebee_config, :enabled, false) do
      [
        {Nx.Serving,
         serving: build_serving(bumblebee_config),
         name: Keyword.get(bumblebee_config, :serving_name, @default_name),
         batch_size: Keyword.get(bumblebee_config, :batch_size, 8),
         batch_timeout: Keyword.get(bumblebee_config, :batch_timeout, 50)}
      ]
    else
      []
    end
  end

  def build_serving(opts \\ []) do
    model_id = Keyword.get(opts, :model_id, @default_model)
    repository = {:hf, model_id}

    {:ok, model_info} = Bumblebee.load_model(repository)
    {:ok, tokenizer} = Bumblebee.load_tokenizer(repository)

    Bumblebee.Text.text_embedding(model_info, tokenizer,
      output_attribute: Keyword.get(opts, :output_attribute, :hidden_state),
      output_pool: Keyword.get(opts, :output_pool, :mean_pooling),
      embedding_processor: Keyword.get(opts, :embedding_processor, :l2_norm),
      compile: [
        batch_size: Keyword.get(opts, :batch_size, 8),
        sequence_length: Keyword.get(opts, :sequence_length, 128)
      ],
      defn_options: Keyword.get(opts, :defn_options, compiler: EXLA)
    )
  end

  defp rag_config, do: Application.get_env(:agentic_assistant_platform_ve, :rag, [])
end
