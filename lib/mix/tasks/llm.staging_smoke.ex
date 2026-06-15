defmodule Mix.Tasks.Llm.StagingSmoke do
  use Mix.Task

  alias AgenticAssistantPlatformVe.Operations.LiveLlmSmoke
  alias AgenticAssistantPlatformVe.Tenants

  @shortdoc "Runs an explicit capped staging OpenRouter smoke"

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          origin: :string,
          model: :string,
          execute: :boolean,
          attempt_limit: :integer,
          daily_attempt_limit: :integer
        ],
        aliases: [t: :tenant_public_id, o: :origin, m: :model]
      )

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) || Mix.raise("Pass --tenant-public-id")

    origin = Keyword.get(opts, :origin) || Mix.raise("Pass --origin")
    execute? = Keyword.get(opts, :execute, false)
    attempt_limit = Keyword.get(opts, :attempt_limit, 3)
    model = Keyword.get(opts, :model)

    if execute? and is_nil(model) do
      Mix.raise("Pass --model with an approved OpenRouter Free model id")
    end

    with {:ok, _scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id) do
      if execute? do
        run_live(
          tenant_public_id,
          origin,
          model,
          attempt_limit,
          Keyword.get(opts, :daily_attempt_limit)
        )
      else
        case LiveLlmSmoke.dry_run(tenant_public_id, origin, attempt_limit: attempt_limit) do
          {:ok, result} ->
            Mix.shell().info("dry_run=#{result.dry_run}")
            Mix.shell().info("tenant_public_id=#{result.tenant_public_id}")
            Mix.shell().info("origin=#{result.origin}")
            Mix.shell().info("planned_attempts=#{result.planned_attempts}")
            Mix.shell().info("pass --execute to spend OpenRouter Free-model requests")

          {:error, :semantic_rag_not_ready} ->
            Mix.raise("semantic RAG gate failed; fix embeddings before live LLM smoke")
        end
      end
    else
      {:error, :not_found} -> Mix.raise("tenant not found")
    end
  end

  defp run_live(tenant_public_id, origin, model, attempt_limit, daily_attempt_limit) do
    case LiveLlmSmoke.run(tenant_public_id, origin,
           model: model,
           attempt_limit: attempt_limit,
           daily_attempt_limit: daily_attempt_limit
         ) do
      {:ok, attempts} ->
        Enum.each(attempts, fn attempt ->
          Mix.shell().info(
            "attempt=#{attempt.id} status=#{attempt.status} provider=#{attempt.provider} model=#{attempt.model} input_tokens=#{attempt.input_tokens} output_tokens=#{attempt.output_tokens} latency_ms=#{attempt.latency_ms}"
          )
        end)

        Mix.shell().info("completed_attempts=#{length(attempts)}")

      {:error, %{attempts: attempts, error_type: error_type, retryable: retryable}} ->
        attempt_ids =
          attempts
          |> Enum.map(& &1.id)
          |> Enum.reject(&is_nil/1)
          |> Enum.join(",")

        Mix.shell().error(
          "failed attempt_ids=#{attempt_ids} error_type=#{error_type} retryable=#{retryable}"
        )

      {:error, :semantic_rag_not_ready} ->
        Mix.raise("semantic RAG gate failed; fix embeddings before live LLM smoke")

      {:error, :non_free_model} ->
        Mix.raise("live smoke requires an approved OpenRouter Free model id")

      {:error, reason} ->
        Mix.raise("live smoke failed: #{inspect(reason)}")
    end
  end
end
