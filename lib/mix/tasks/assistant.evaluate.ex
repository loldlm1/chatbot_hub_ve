defmodule Mix.Tasks.Assistant.Evaluate do
  use Mix.Task

  alias ChatbotHubVe.Operations.AssistantEvaluation

  @shortdoc "Runs the bounded tenant assistant evaluation harness"
  @requirements ["app.start"]

  @doc false
  def route_diagnostic_lines(%{route_diagnostics: %{routes: routes}} = result)
      when is_list(routes) do
    Enum.map(routes, fn route ->
      "route_diag case=#{result.case_id} route_index=#{route_position(route)} route=#{route_label(route)} attempts=#{route.attempts} succeeded=#{route.succeeded} failed=#{route.failed} timeouts=#{route.timeout_count} invalid_responses=#{route.invalid_response_count} fallbacks=#{route.fallback_count} structured_retries=#{route.structured_retry_count} input_tokens=#{route.input_tokens} output_tokens=#{route.output_tokens} provider_actual_cost_micros=#{route.provider_actual_cost_micros} failure_types=#{Enum.join(route.failure_types, ",")} fallback_reasons=#{Enum.join(route.fallback_reasons, ",")}"
    end)
  end

  def route_diagnostic_lines(_result), do: []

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
          prompt_budget_modes: :string,
          workflow_contracts: :string,
          corpus: :keep,
          corpus_dir: :string,
          latest_session_limit: :integer,
          report_dir: :string,
          tenant_routes: :boolean,
          tenant_route_limit: :integer,
          compaction: :boolean,
          context_smoke: :boolean,
          tool_smoke: :boolean,
          execute: :boolean
        ],
        aliases: [t: :tenant_public_id, o: :origin, m: :models]
      )

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) || Mix.raise("Pass --tenant-public-id")

    origin = Keyword.get(opts, :origin) || Mix.raise("Pass --origin")
    eval_opts = evaluation_opts(opts)

    if Keyword.get(opts, :execute, false) do
      run_live(tenant_public_id, origin, eval_opts, opts)
    else
      dry_run(tenant_public_id, origin, eval_opts, opts)
    end
  end

  defp dry_run(tenant_public_id, origin, eval_opts, task_opts) do
    result =
      case evaluation_kind(task_opts) do
        :tool_smoke ->
          AssistantEvaluation.tool_smoke_dry_run(tenant_public_id, origin, eval_opts)

        :context_smoke ->
          AssistantEvaluation.context_smoke_dry_run(tenant_public_id, origin, eval_opts)

        :compaction ->
          AssistantEvaluation.compaction_dry_run(tenant_public_id, origin, eval_opts)

        :corpus ->
          AssistantEvaluation.corpus_dry_run(tenant_public_id, origin, eval_opts)

        :standard ->
          AssistantEvaluation.dry_run(tenant_public_id, origin, eval_opts)
      end

    case result do
      {:ok, summary} ->
        print_summary(summary)

      {:error, reason} ->
        raise_for(reason)
    end
  end

  defp run_live(tenant_public_id, origin, eval_opts, task_opts) do
    result =
      case evaluation_kind(task_opts) do
        :tool_smoke ->
          AssistantEvaluation.run_tool_smoke(tenant_public_id, origin, eval_opts)

        :context_smoke ->
          AssistantEvaluation.run_context_smoke(tenant_public_id, origin, eval_opts)

        :compaction ->
          AssistantEvaluation.run_compaction(tenant_public_id, origin, eval_opts)

        :corpus ->
          AssistantEvaluation.run_corpus(tenant_public_id, origin, eval_opts)

        :standard ->
          AssistantEvaluation.run(tenant_public_id, origin, eval_opts)
      end

    case result do
      {:ok, %{results: results, report: report}} ->
        Enum.each(results, &print_result/1)
        maybe_write_report(report, eval_opts)
        Mix.shell().info("completed_cases=#{length(results)}")

      {:ok, results} ->
        Enum.each(results, &print_result/1)
        Mix.shell().info("completed_cases=#{length(results)}")

      {:error, %{results: results, report: report}} ->
        Enum.each(results, &print_result/1)
        maybe_write_report(report, eval_opts)
        Mix.raise("assistant evaluation stopped after the first failed case")

      {:error, %{results: results}} ->
        Enum.each(results, &print_result/1)
        Mix.raise("assistant evaluation stopped after the first failed case")

      {:error, reason} ->
        raise_for(reason)
    end
  end

  defp print_summary(summary) do
    Mix.shell().info("dry_run=#{summary.dry_run}")
    Mix.shell().info("evaluation_kind=#{Map.get(summary, :evaluation_kind, "standard_matrix")}")
    Mix.shell().info("tenant_public_id=#{summary.tenant_public_id}")
    Mix.shell().info("origin=#{summary.origin}")
    Mix.shell().info("planned_cases=#{summary.planned_cases}")

    if Map.has_key?(summary, :planned_chat_sessions) do
      Mix.shell().info("planned_chat_sessions=#{summary.planned_chat_sessions}")
    end

    Mix.shell().info("max_provider_requests=#{summary.max_provider_requests}")
    Mix.shell().info("daily_attempt_limit=#{summary.daily_attempt_limit}")

    Mix.shell().info(
      "remaining_daily_attempts_after_max=#{summary.remaining_daily_attempts_after_max}"
    )

    Mix.shell().info("models=#{Enum.join(summary.models, ",")}")
    Mix.shell().info("route_mode=#{Map.get(summary, :route_mode, "single_model")}")
    print_route_ids(Map.get(summary, :route_ids, []))
    print_tenant_route_limit(Map.get(summary, :tenant_route_limit))

    if Map.has_key?(summary, :provider_request_route_multiplier) do
      Mix.shell().info(
        "provider_request_route_multiplier=#{summary.provider_request_route_multiplier}"
      )
    end

    Mix.shell().info("behavior_modes=#{Enum.join(summary.behavior_modes, ",")}")

    if Map.has_key?(summary, :prompt_families) do
      Mix.shell().info("prompt_families=#{Enum.join(summary.prompt_families, ",")}")
    end

    if Map.has_key?(summary, :corpus_tracks) do
      Mix.shell().info("corpus_tracks=#{Enum.join(summary.corpus_tracks, ",")}")
    end

    Mix.shell().info("prompt_budget_modes=#{Enum.join(summary.prompt_budget_modes, ",")}")
    Mix.shell().info("token_budget=#{summary.token_budget}")
    Mix.shell().info("rpm_limit=#{summary.rpm_limit}")
    print_staging_baseline(Map.get(summary, :staging_baseline))
    Enum.each(Map.get(summary, :cases, []), &print_case_plan(summary, &1))
    Mix.shell().info("pass --execute to spend provider requests")
  end

  defp print_result(result) do
    usage = result.usage

    cond do
      Map.get(result, :evaluation_kind) == "corpus" ->
        Mix.shell().info(
          "case=#{result.case_id} status=#{result.status} corpus=#{result.corpus_id} track=#{result.corpus_track} scenario=#{result.scenario_id} session=#{result.session_id || "n/a"} turns=#{Enum.join(Map.get(result, :turn_ids, []), ",")} workflow=#{result.workflow_contract} expertise=#{result.expertise_mode} route=#{result.model} provider_requests=#{result.provider_requests} attempt_ids=#{Enum.join(Enum.map(result.attempt_ids, &to_string/1), ",")} duration_ms=#{result.duration_ms} input_tokens=#{usage.input_tokens} output_tokens=#{usage.output_tokens} failures=#{Enum.join(Map.get(result, :failure_labels, []), ",")} identifier_leakage=#{get_in(result, [:scoring, :dimensions, "identifier_leakage"]) || "n/a"} price_comparison=#{get_in(result, [:scoring, :dimensions, "price_comparison_correctness"]) || "n/a"}"
        )

      Map.get(result, :evaluation_kind) in [
        "single_session_compaction",
        "single_session_context_smoke",
        "single_session_tool_smoke"
      ] ->
        tool_usage = Map.get(result, :tool_usage, %{})

        Mix.shell().info(
          "case=#{result.case_id} status=#{result.status} budget=#{result.prompt_budget_mode} session=#{result.session_id || "n/a"} workflow=#{result.workflow_contract} route=#{result.model} seed_messages=#{result.seed_message_count} seed_tokens=#{result.seed_token_estimate} turns=#{result.prompt_count || 1} provider_requests=#{result.provider_requests} attempt_ids=#{Enum.join(Enum.map(result.attempt_ids, &to_string/1), ",")} duration_ms=#{result.duration_ms} input_tokens=#{usage.input_tokens} output_tokens=#{usage.output_tokens} summary_id=#{summary_id(result.current_summary)} active_context_tokens=#{active_context_tokens(result.context_budget)} server_tool_turns=#{Map.get(tool_usage, :server_tool_turns, "n/a")} server_tool_names=#{Enum.join(Map.get(tool_usage, :server_tool_names, []), ",")} live_facts=#{Enum.join(Map.get(tool_usage, :live_facts_statuses, []), ",")} plain_text=#{result.rubric_flags["plain_text_compliance"] || "n/a"}"
        )

      true ->
        Mix.shell().info(
          "case=#{result.case_id} status=#{result.status} workflow=#{result.workflow_contract} route=#{result.model} turns=#{result.prompt_count || 1} provider_requests=#{result.provider_requests} attempt_ids=#{Enum.join(Enum.map(result.attempt_ids, &to_string/1), ",")} duration_ms=#{result.duration_ms} input_tokens=#{usage.input_tokens} output_tokens=#{usage.output_tokens} plain_text=#{result.rubric_flags["plain_text_compliance"] || "n/a"}"
        )
    end

    print_route_diagnostics(result)
  end

  defp evaluation_opts(opts) do
    []
    |> maybe_put(:models, parse_models(Keyword.get(opts, :models)))
    |> maybe_put(:daily_attempt_limit, Keyword.get(opts, :daily_attempt_limit))
    |> maybe_put(:token_budget, Keyword.get(opts, :token_budget))
    |> maybe_put(:rpm_limit, Keyword.get(opts, :rpm_limit))
    |> maybe_put(:prompt_budget_mode, Keyword.get(opts, :prompt_budget_mode))
    |> maybe_put(
      :prompt_budget_modes,
      parse_prompt_budget_modes(Keyword.get(opts, :prompt_budget_modes))
    )
    |> maybe_put(
      :workflow_contracts,
      parse_workflow_contracts(Keyword.get(opts, :workflow_contracts))
    )
    |> maybe_put(:corpus, Keyword.get_values(opts, :corpus))
    |> maybe_put(:corpus_dir, Keyword.get(opts, :corpus_dir))
    |> maybe_put(:latest_session_limit, Keyword.get(opts, :latest_session_limit))
    |> maybe_put(:report_dir, Keyword.get(opts, :report_dir))
    |> maybe_put(:tenant_routes, Keyword.get(opts, :tenant_routes))
    |> maybe_put(:tenant_route_limit, Keyword.get(opts, :tenant_route_limit))
  end

  defp parse_models(nil), do: nil

  defp parse_models(models) when is_binary(models) do
    models
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
  end

  defp parse_prompt_budget_modes(nil), do: nil

  defp parse_prompt_budget_modes(prompt_budget_modes) when is_binary(prompt_budget_modes) do
    prompt_budget_modes
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
  end

  defp parse_workflow_contracts(nil), do: nil

  defp parse_workflow_contracts(workflow_contracts) when is_binary(workflow_contracts) do
    workflow_contracts
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&(&1 == "planned_tool_answer"))
  end

  defp print_case_plan(%{evaluation_kind: "single_session_context_smoke"}, plan) do
    Mix.shell().info(
      "context_smoke_case=#{plan.case_id} budget=#{plan.prompt_budget_mode} sessions=#{plan.planned_chat_sessions} live_turns=#{plan.live_turns} max_provider_requests=#{plan.max_provider_requests} seed_messages=#{plan.seed_message_count} seed_tokens=#{plan.seed_token_estimate} compacts_at=#{plan.session_compaction_min_tokens} recall_enabled=#{plan.context_recall[:enabled]}"
    )
  end

  defp print_case_plan(%{evaluation_kind: "single_session_tool_smoke"}, plan) do
    Mix.shell().info(
      "tool_smoke_case=#{plan.case_id} budget=#{plan.prompt_budget_mode} sessions=#{plan.planned_chat_sessions} live_turns=#{plan.live_turns} max_provider_requests=#{plan.max_provider_requests} seed_messages=#{plan.seed_message_count} seed_tokens=#{plan.seed_token_estimate} compacts_at=#{plan.session_compaction_min_tokens}"
    )
  end

  defp print_case_plan(%{evaluation_kind: "corpus"}, plan) do
    price_required = get_in(plan, [:expectations, "price_comparison", "required"]) == true

    Mix.shell().info(
      "corpus_case=#{plan.case_id} track=#{plan.corpus_track} scenario=#{plan.scenario_id} budget=#{plan.prompt_budget_mode} workflow=#{plan.workflow_contract} expertise=#{plan.expertise_mode} sessions=#{plan.planned_chat_sessions} live_turns=#{plan.live_turns} max_provider_requests=#{plan.max_provider_requests} force_compaction=#{Map.get(plan, :force_compaction, false)} catalog_fit=#{plan.expectations["catalog_fit"]} price_required=#{price_required}"
    )

    if Map.get(plan, :seed_message_count, 0) > 0 do
      Mix.shell().info(
        "corpus_seed case=#{plan.case_id} seed_messages=#{plan.seed_message_count} seed_tokens=#{plan.seed_token_estimate}"
      )
    end
  end

  defp print_case_plan(_summary, plan) do
    Mix.shell().info(
      "compaction_case=#{plan.case_id} budget=#{plan.prompt_budget_mode} sessions=#{plan.planned_chat_sessions} live_turns=#{plan.live_turns} max_provider_requests=#{plan.max_provider_requests} seed_messages=#{plan.seed_message_count} seed_tokens=#{plan.seed_token_estimate} compacts_at=#{plan.session_compaction_min_tokens} forces_at=#{plan.session_compaction_max_tokens} hard_cap=#{plan.hard_input_cap_tokens}"
    )
  end

  defp summary_id(%{id: id}) when not is_nil(id), do: id
  defp summary_id(_summary), do: "none"

  defp active_context_tokens(%{total_input_tokens_estimate: tokens}), do: tokens
  defp active_context_tokens(_context_budget), do: "n/a"

  defp evaluation_kind(opts) do
    cond do
      Keyword.get(opts, :tool_smoke, false) -> :tool_smoke
      Keyword.get(opts, :context_smoke, false) -> :context_smoke
      Keyword.get(opts, :compaction, false) -> :compaction
      Keyword.get_values(opts, :corpus) != [] -> :corpus
      true -> :standard
    end
  end

  defp print_staging_baseline(nil), do: :ok

  defp print_staging_baseline(%{} = baseline) do
    catalog = baseline.catalog || %{}
    runtime = baseline.widget_runtime || %{}
    profile = baseline.assistant_profile || %{}

    Mix.shell().info(
      "staging_baseline tenant=#{baseline.tenant_public_id} workflow=#{runtime[:workflow_contract]} routes=#{Enum.join(runtime[:route_order] || [], ",")} profile=#{profile[:label] || "none"} profile_hash=#{profile[:profile_hash] || "none"} active_products=#{catalog[:active_product_count] || 0}"
    )

    latest_sessions = baseline.latest_sessions || []

    case latest_sessions do
      [] ->
        Mix.shell().info("latest_staging_sessions=none")

      sessions ->
        session_ids = sessions |> Enum.map(& &1.session_id) |> Enum.join(",")
        Mix.shell().info("latest_staging_sessions=#{session_ids}")
    end
  end

  defp print_route_ids([]), do: :ok

  defp print_route_ids(route_ids) when is_list(route_ids) do
    Mix.shell().info("route_ids=#{Enum.join(route_ids, ",")}")
  end

  defp print_tenant_route_limit(nil), do: :ok

  defp print_tenant_route_limit(limit) do
    Mix.shell().info("tenant_route_limit=#{limit}")
  end

  defp print_route_diagnostics(%{route_diagnostics: %{routes: routes}} = result)
       when is_list(routes) do
    result
    |> route_diagnostic_lines()
    |> Enum.each(&Mix.shell().info/1)
  end

  defp print_route_diagnostics(_result), do: :ok

  defp route_position(%{route_index: index, route_count: count})
       when is_integer(index) and is_integer(count),
       do: "#{index}/#{count}"

  defp route_position(%{route_index: index}) when is_integer(index), do: to_string(index)
  defp route_position(_route), do: "n/a"

  defp route_label(%{route_id: route_id}) when is_binary(route_id) and route_id != "",
    do: route_id

  defp route_label(%{models: [model | _rest]}) when is_binary(model), do: model
  defp route_label(_route), do: "unknown"

  defp maybe_write_report(report, eval_opts) do
    report_dir = Keyword.get(eval_opts, :report_dir, "tmp/assistant_evaluation")

    {:ok, path} =
      ChatbotHubVe.Operations.AssistantEvaluation.Report.write(report, report_dir: report_dir)

    Mix.shell().info("report=#{path}")
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  @spec raise_for(term()) :: no_return()
  defp raise_for(:assistant_profile_not_ready) do
    Mix.raise("assistant expertise profile must be enabled before evaluation")
  end

  defp raise_for(:semantic_rag_not_ready) do
    Mix.raise("semantic RAG gate failed; fix embeddings before assistant evaluation")
  end

  defp raise_for(:unknown_route) do
    Mix.raise("assistant evaluation requires known explicit route ids")
  end

  defp raise_for(:tenant_routes_not_configured) do
    Mix.raise("tenant route-order evaluation requires configured widget live_llm_routes")
  end

  defp raise_for(:corpus_required) do
    Mix.raise("pass --corpus with a corpus id")
  end

  defp raise_for({:corpus_not_found, id}) do
    Mix.raise("assistant evaluation corpus not found: #{id}")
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
