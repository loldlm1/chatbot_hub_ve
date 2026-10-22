defmodule AgenticAssistantPlatformVe.RAG.Cache do
  @moduledoc """
  Local retrieval cache with TTL expiry and owner, query, retrieval-mode and version identity.

  Entries expire by monotonic time. Missing/disabled tables behave as cache misses;
  this module never grants tenant access or replaces scoped retrieval queries.
  """

  use GenServer

  alias AgenticAssistantPlatformVe.RAG.Embeddings
  alias AgenticAssistantPlatformVe.RAG.Query
  alias AgenticAssistantPlatformVe.RAG.RetrievalScope

  @default_table :agentic_assistant_platform_ve_rag_cache

  @doc "Starts the named ETS cache owner; the optional `:table` selects its table."
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Returns `{:hit, value}` or `:miss`; expired entries are removed on lookup."
  def get(key, opts \\ []) do
    if enabled?(opts) and table_exists?(table(opts)) do
      now = monotonic_ms()

      case :ets.lookup(table(opts), key) do
        [{^key, expires_at, value}] when expires_at > now -> {:hit, value}
        [{^key, _expires_at, _value}] -> delete(key, opts)
        [] -> :miss
      end
    else
      :miss
    end
  end

  @doc "Stores a value with the configured millisecond TTL when caching is enabled."
  def put(key, value, opts \\ []) do
    if enabled?(opts) and table_exists?(table(opts)) do
      expires_at = monotonic_ms() + ttl_ms(opts)
      :ets.insert(table(opts), {key, expires_at, value})
      :ok
    else
      :ok
    end
  end

  @doc "Deletes one entry when its table exists and returns `:miss`."
  def delete(key, opts \\ []) do
    if table_exists?(table(opts)), do: :ets.delete(table(opts), key)
    :miss
  end

  @doc "Clears the selected cache table without changing retrieval configuration."
  def clear(opts \\ []) do
    if table_exists?(table(opts)), do: :ets.delete_all_objects(table(opts))
    :ok
  end

  @doc "Builds an owner-scoped key including lexical/embedding mode, model and catalog version."
  def key(%Query{} = query, version, opts \\ []) do
    {
      :rag_retrieval,
      RetrievalScope.cache_identity(query.retrieval_scope),
      query.query_hash,
      query.top_k,
      Keyword.get(opts, :use_embeddings, true),
      Keyword.get(opts, :embedding_model) || Embeddings.embedding_model(opts),
      version
    }
  end

  @impl GenServer
  def init(opts) do
    table = Keyword.get(opts, :table, @default_table)

    if :ets.whereis(table) == :undefined do
      :ets.new(table, [:named_table, :public, read_concurrency: true, write_concurrency: true])
    end

    {:ok, %{table: table}}
  end

  defp enabled?(opts) do
    Keyword.get(opts, :cache, cache_config()[:enabled] != false)
  end

  defp ttl_ms(opts) do
    Keyword.get(opts, :cache_ttl_ms) || Keyword.get(opts, :ttl_ms) ||
      cache_config()[:ttl_ms] || 60_000
  end

  defp table(opts) do
    Keyword.get(opts, :cache_table) || Keyword.get(opts, :table) ||
      cache_config()[:table] || @default_table
  end

  defp table_exists?(table), do: :ets.whereis(table) != :undefined
  defp monotonic_ms, do: System.monotonic_time(:millisecond)

  defp cache_config do
    :agentic_assistant_platform_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:retrieval_cache, [])
  end
end
