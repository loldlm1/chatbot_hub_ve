defmodule ChatbotHubVe.AdminOperations.OperationsOverview do
  @moduledoc """
  Global, aggregate-only read model for the admin operations landing page.
  """

  import Ecto.Query

  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.Catalog.ProductDocument
  alias ChatbotHubVe.Catalog.SyncRun
  alias ChatbotHubVe.Chat.Retention
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.RAG.Chunk
  alias ChatbotHubVe.RAG.Embeddings.Health, as: EmbeddingHealth
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Usage.DailyRollup
  alias Oban.Job

  defstruct tenants: %{},
            api_keys: %{},
            catalog_products: %{},
            sync_runs: %{},
            rag_chunks: %{},
            embedding_runtime: %{},
            chat_sessions: %{},
            llm_attempts: %{},
            usage_rollups: %{},
            retention_backlog: %{},
            jobs: [],
            recent_failed_jobs: [],
            data_state: :empty,
            coverage: %{scope: :global, raw_content: :excluded}

  @type t :: %__MODULE__{}

  @spec load() :: t()
  def load do
    tenants = count_by(Tenant, :status)
    chat_sessions = count_by(Session, :status)
    llm_attempts = count_by(Attempt, :status)

    %__MODULE__{
      tenants: tenants,
      api_keys: count_by(ApiKey, :status),
      catalog_products: count_by(ProductDocument, :catalog_status),
      sync_runs: count_by(SyncRun, :status),
      rag_chunks: count_by(Chunk, :embedding_status),
      embedding_runtime: EmbeddingHealth.runtime_summary(),
      chat_sessions: chat_sessions,
      llm_attempts: llm_attempts,
      usage_rollups: count_by(DailyRollup, :source),
      retention_backlog: Retention.backlog(),
      jobs: job_counts(),
      recent_failed_jobs: recent_failed_jobs(5),
      data_state: data_state(tenants, chat_sessions, llm_attempts)
    }
  end

  @spec job_counts() :: [map()]
  def job_counts do
    Job
    |> group_by([job], [job.queue, job.state])
    |> order_by([job], asc: job.queue, asc: job.state)
    |> select([job], %{queue: job.queue, state: job.state, count: count(job.id)})
    |> Repo.all()
  end

  @spec recent_failed_jobs(pos_integer()) :: [map()]
  def recent_failed_jobs(limit \\ 10) do
    Job
    |> where([job], job.state in ["retryable", "cancelled", "discarded"])
    |> order_by([job], desc: job.attempted_at, desc: job.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&safe_job/1)
  end

  defp count_by(schema, field) do
    schema
    |> group_by([record], field(record, ^field))
    |> select([record], {field(record, ^field), count(record.id)})
    |> Repo.all()
    |> Map.new(fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp data_state(tenants, sessions, attempts) do
    if Enum.any?([tenants, sessions, attempts], &(map_size(&1) > 0)), do: :ready, else: :empty
  end

  defp safe_job(%Job{} = job) do
    %{
      id: job.id,
      queue: job.queue,
      worker: job.worker,
      state: job.state,
      attempt: job.attempt,
      max_attempts: job.max_attempts,
      inserted_at: job.inserted_at,
      attempted_at: job.attempted_at,
      errors: Enum.map(job.errors || [], &safe_job_error/1)
    }
  end

  defp safe_job_error(error) when is_map(error) do
    %{
      "at" => Map.get(error, "at") || Map.get(error, :at),
      "attempt" => Map.get(error, "attempt") || Map.get(error, :attempt),
      "error" => safe_error_text(Map.get(error, "error") || Map.get(error, :error))
    }
  end

  defp safe_job_error(error), do: %{"error" => safe_error_text(inspect(error))}

  defp safe_error_text(nil), do: nil

  defp safe_error_text(error) when is_binary(error) do
    error
    |> String.replace(~r/(chv_(?:wgt|int|adm)_[A-Za-z0-9_-]+)/, "[REDACTED_TOKEN]")
    |> String.replace(~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i, "\\1[REDACTED]")
    |> String.slice(0, 500)
  end

  defp safe_error_text(error), do: error |> inspect() |> safe_error_text()
end
