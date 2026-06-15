defmodule Mix.Tasks.Rag.EmbeddingBenchmark do
  use Mix.Task

  alias AgenticAssistantPlatformVe.RAG.Embeddings
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @shortdoc "Runs a manual RAG embedding benchmark"
  @requirements ["app.start"]

  @sample_texts [
    "Zapatos deportivos rojos para correr con buena amortiguacion.",
    "Camisa negra de algodon para uso diario en clima calido.",
    "Producto disponible con envio nacional y pago movil.",
    "Busco un regalo economico para una tienda online en Venezuela.",
    "Necesito saber si hay stock, precio y tallas disponibles."
  ]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          provider: :string,
          model: :string,
          dimensions: :integer,
          limit: :integer,
          timeout: :integer
        ],
        aliases: [p: :provider, m: :model, d: :dimensions, l: :limit]
      )

    texts = Enum.take(@sample_texts, Keyword.get(opts, :limit, length(@sample_texts)))
    embed_opts = embed_opts(opts)

    run_once("cold", texts, embed_opts)
    run_once("warm", texts, embed_opts)
  end

  defp run_once(label, texts, opts) do
    started_at = System.monotonic_time(:millisecond)

    case Embeddings.embed_texts(scope(), texts, opts) do
      {:ok, response} ->
        latency_ms = System.monotonic_time(:millisecond) - started_at
        per_text_ms = latency_ms / max(length(texts), 1)

        Mix.shell().info(
          "#{label}: provider=#{response.provider} model=#{response.model} dimensions=#{response.dimensions} inputs=#{length(texts)} latency_ms=#{latency_ms} per_text_ms=#{Float.round(per_text_ms, 2)}"
        )

      {:error, error} ->
        Mix.shell().error("#{label}: failed type=#{error.type} message=#{error.message}")
    end
  end

  defp embed_opts(opts) do
    []
    |> maybe_put(:provider, provider(opts))
    |> maybe_put(:model, Keyword.get(opts, :model))
    |> maybe_put(:dimensions, Keyword.get(opts, :dimensions))
    |> maybe_put(:timeout, Keyword.get(opts, :timeout))
  end

  defp provider(opts) do
    case Keyword.get(opts, :provider) do
      nil -> nil
      "" -> nil
      "local" -> :local
      "bumblebee" -> :bumblebee
      other -> Mix.raise("Unsupported provider #{inspect(other)}. Use local or bumblebee.")
    end
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp scope do
    %Scope{
      tenant_id: 0,
      tenant_public_id: "ten_embedding_benchmark",
      status: "active",
      tier: "internal"
    }
  end
end
