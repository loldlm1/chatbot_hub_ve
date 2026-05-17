defmodule Mix.Tasks.Assistant.Evaluate do
  use Mix.Task

  alias ChatbotHubVe.Operations.AssistantEvaluation

  @shortdoc "Runs the bounded tenant assistant evaluation harness"
  @requirements ["app.start"]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          origin: :string,
          models: :string,
          daily_attempt_limit: :integer,
          token_budget: :integer,
          rpm_limit: :integer,
          prompt_budget_mode: :string,
          execute: :boolean
        ],
        aliases: [t: :tenant_public_id, o: :origin, m: :models]
      )

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) || Mix.raise("Pass --tenant-public-id")

    origin = Keyword.get(opts, :origin) || Mix.raise("Pass --origin")
    eval_opts = evaluation_opts(opts)

    if Keyword.get(opts, :execute, false) do
      run_live(tenant_public_id, origin, eval_opts)
    else
      dry_run(tenant_public_id, origin, eval_opts)
    end
  end

  defp dry_run(tenant_public_id, origin, opts) do
    case AssistantEvaluation.dry_run(tenant_public_id, origin, opts) do
      {:ok, summary} ->
        Mix.shell().info("dry_run=#{summary.dry_run}")
        Mix.shell().info("tenant_public_id=#{summary.tenant_public_id}")
        Mix.shell().info("origin=#{summary.origin}")
        Mix.shell().info("planned_cases=#{summary.planned_cases}")
        Mix.shell().info("max_provider_requests=#{summary.max_provider_requests}")
        Mix.shell().info("daily_attempt_limit=#{summary.daily_attempt_limit}")

        Mix.shell().info(
          "remaining_daily_attempts_after_max=#{summary.remaining_daily_attempts_after_max}"
        )

        Mix.shell().info("models=#{Enum.join(summary.models, ",")}")
        Mix.shell().info("behavior_modes=#{Enum.join(summary.behavior_modes, ",")}")
        Mix.shell().info("prompt_families=#{Enum.join(summary.prompt_families, ",")}")
        Mix.shell().info("prompt_budget_modes=#{Enum.join(summary.prompt_budget_modes, ",")}")
        Mix.shell().info("token_budget=#{summary.token_budget}")
        Mix.shell().info("rpm_limit=#{summary.rpm_limit}")
        Mix.shell().info("pass --execute to spend provider requests")

      {:error, reason} ->
        raise_for(reason)
    end
  end

  defp run_live(tenant_public_id, origin, opts) do
    case AssistantEvaluation.run(tenant_public_id, origin, opts) do
      {:ok, results} ->
        Enum.each(results, &print_result/1)
        Mix.shell().info("completed_cases=#{length(results)}")

      {:error, %{results: results}} ->
        Enum.each(results, &print_result/1)
        Mix.raise("assistant evaluation stopped after the first failed case")

      {:error, reason} ->
        raise_for(reason)
    end
  end

  defp print_result(result) do
    usage = result.usage

    Mix.shell().info(
      "case=#{result.case_id} status=#{result.status} workflow=#{result.workflow_contract} route=#{result.model} turns=#{result.prompt_count || 1} provider_requests=#{result.provider_requests} attempt_ids=#{Enum.join(Enum.map(result.attempt_ids, &to_string/1), ",")} duration_ms=#{result.duration_ms} input_tokens=#{usage.input_tokens} output_tokens=#{usage.output_tokens} plain_text=#{result.rubric_flags["plain_text_compliance"] || "n/a"}"
    )
  end

  defp evaluation_opts(opts) do
    []
    |> maybe_put(:models, parse_models(Keyword.get(opts, :models)))
    |> maybe_put(:daily_attempt_limit, Keyword.get(opts, :daily_attempt_limit))
    |> maybe_put(:token_budget, Keyword.get(opts, :token_budget))
    |> maybe_put(:rpm_limit, Keyword.get(opts, :rpm_limit))
    |> maybe_put(:prompt_budget_mode, Keyword.get(opts, :prompt_budget_mode))
  end

  defp parse_models(nil), do: nil

  defp parse_models(models) when is_binary(models) do
    models
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp raise_for(:assistant_profile_not_ready) do
    Mix.raise("assistant expertise profile must be enabled before evaluation")
  end

  defp raise_for(:semantic_rag_not_ready) do
    Mix.raise("semantic RAG gate failed; fix embeddings before assistant evaluation")
  end

  defp raise_for(:unknown_route) do
    Mix.raise("assistant evaluation requires known explicit route ids")
  end

  defp raise_for(
         {:daily_attempt_budget_not_ready,
          %{
            current_daily_openrouter_attempts: current,
            required_provider_requests: required,
            daily_attempt_limit: limit
          }}
       ) do
    Mix.raise(
      "daily OpenRouter attempt budget is not ready: current=#{current} required_max=#{required} limit=#{limit}"
    )
  end

  defp raise_for({:error, :not_found}), do: Mix.raise("tenant not found")
  defp raise_for(:not_found), do: Mix.raise("tenant not found")
  defp raise_for(reason), do: Mix.raise("assistant evaluation failed: #{inspect(reason)}")
end
