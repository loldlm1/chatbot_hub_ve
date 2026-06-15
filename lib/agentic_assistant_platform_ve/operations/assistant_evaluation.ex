defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation do
  alias AgenticAssistantPlatformVe.AdminOperations
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.AttemptRuntimeDiagnostics
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Cases
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Corpus
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Report
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.RouteDiagnostics
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Rubric
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Scoring
  alias AgenticAssistantPlatformVe.Operations.AssistantEvaluation.StagingAudit
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings

  def default_models, do: Cases.default_models()
  def compaction_budget_modes, do: Cases.compaction_budget_modes()
  def prompt_families, do: Cases.prompt_families()
  def behavior_modes, do: Cases.behavior_modes()
  def rubric_dimensions, do: Rubric.dimensions()
  def corpus_rubric_dimensions, do: Scoring.dimensions()

  def matrix(opts \\ []), do: Cases.matrix(opts)

  def max_provider_requests(cases \\ matrix()), do: Cases.max_provider_requests(cases)

  def compaction_cases(opts \\ []), do: Cases.compaction_cases(opts)

  def context_smoke_cases(opts \\ []), do: Cases.context_smoke_cases(opts)

  def tool_smoke_cases(opts \\ []), do: Cases.tool_smoke_cases(opts)

  def dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare(tenant_public_id, origin, opts) do
      {:ok, public_summary(prepared)}
    end
  end

  def compaction_dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_compaction(tenant_public_id, origin, opts) do
      {:ok, public_compaction_summary(prepared)}
    end
  end

  def context_smoke_dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_context_smoke(tenant_public_id, origin, opts) do
      {:ok, public_context_smoke_summary(prepared)}
    end
  end

  def tool_smoke_dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_tool_smoke(tenant_public_id, origin, opts) do
      {:ok, public_context_smoke_summary(prepared)}
    end
  end

  def corpus_dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_corpus(tenant_public_id, origin, opts) do
      {:ok, public_corpus_summary(prepared)}
    end
  end

  def run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare(tenant_public_id, origin, opts) do
      prepared.cases
      |> Enum.reduce_while({:ok, []}, fn evaluation_case, {:ok, results} ->
        case run_case(prepared, evaluation_case) do
          {:ok, result} ->
            {:cont, {:ok, results ++ [result]}}

          {:error, result} ->
            {:halt, {:error, %{results: results ++ [result], summary: public_summary(prepared)}}}
        end
      end)
    end
  end

  def run_compaction(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_compaction(tenant_public_id, origin, opts) do
      prepared.cases
      |> Enum.with_index(1)
      |> Enum.reduce_while({:ok, []}, fn {evaluation_case, case_index}, {:ok, results} ->
        case run_compaction_case(prepared, evaluation_case, case_index) do
          {:ok, result} ->
            {:cont, {:ok, results ++ [result]}}

          {:error, result} ->
            {:halt,
             {:error,
              %{results: results ++ [result], summary: public_compaction_summary(prepared)}}}
        end
      end)
    end
  end

  def run_context_smoke(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_context_smoke(tenant_public_id, origin, opts) do
      prepared.cases
      |> Enum.with_index(1)
      |> Enum.reduce_while({:ok, []}, fn {evaluation_case, case_index}, {:ok, results} ->
        case run_context_smoke_case(prepared, evaluation_case, case_index) do
          {:ok, result} ->
            {:cont, {:ok, results ++ [result]}}

          {:error, result} ->
            {:halt,
             {:error,
              %{results: results ++ [result], summary: public_context_smoke_summary(prepared)}}}
        end
      end)
    end
  end

  def run_tool_smoke(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_tool_smoke(tenant_public_id, origin, opts) do
      prepared.cases
      |> Enum.with_index(1)
      |> Enum.reduce_while({:ok, []}, fn {evaluation_case, case_index}, {:ok, results} ->
        case run_tool_smoke_case(prepared, evaluation_case, case_index) do
          {:ok, result} ->
            {:cont, {:ok, results ++ [result]}}

          {:error, result} ->
            {:halt,
             {:error,
              %{results: results ++ [result], summary: public_context_smoke_summary(prepared)}}}
        end
      end)
    end
  end

  def run_corpus(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare_corpus(tenant_public_id, origin, opts) do
      prepared.cases
      |> Enum.with_index(1)
      |> Enum.reduce_while({:ok, []}, fn {evaluation_case, case_index}, {:ok, results} ->
        case run_corpus_case(prepared, evaluation_case, case_index) do
          {:ok, result} ->
            {:cont, {:ok, results ++ [result]}}

          {:error, result} ->
            {:halt,
             {:error,
              %{
                results: results ++ [result],
                summary: public_corpus_summary(prepared),
                report: Report.build(prepared, results ++ [result])
              }}}
        end
      end)
      |> case do
        {:ok, results} -> {:ok, %{results: results, report: Report.build(prepared, results)}}
        other -> other
      end
    end
  end

  def rubric_flags(prompt_family, content), do: Rubric.flags(prompt_family, content)

  defp prepare(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         runtime <- runtime_evaluation_metadata(settings, opts),
         :ok <- check_runtime_routes(runtime),
         cases <- matrix(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit, runtime),
         token_budget <- Keyword.get(opts, :token_budget, 420_000),
         rpm_limit <- Keyword.get(opts, :rpm_limit, 5) do
      {:ok,
       %{
         scope: scope,
         tenant_public_id: tenant_public_id,
         origin: origin,
         assistant_profile: assistant_profile,
         cases: cases,
         daily_attempt_limit: daily_attempt_limit,
         current_daily_openrouter_attempts: BudgetPolicy.daily_openrouter_attempts(scope),
         token_budget: token_budget,
         rpm_limit: rpm_limit,
         runtime: runtime,
         runner: :widget_turn,
         opts: opts
       }}
    end
  end

  defp prepare_compaction(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         runtime <- runtime_evaluation_metadata(settings, opts),
         :ok <- check_runtime_routes(runtime),
         cases <- compaction_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit, runtime),
         token_budget <- Keyword.get(opts, :token_budget, 420_000),
         rpm_limit <- Keyword.get(opts, :rpm_limit, 5) do
      {:ok,
       %{
         scope: scope,
         tenant_public_id: tenant_public_id,
         origin: origin,
         assistant_profile: assistant_profile,
         cases: cases,
         daily_attempt_limit: daily_attempt_limit,
         current_daily_openrouter_attempts: BudgetPolicy.daily_openrouter_attempts(scope),
         token_budget: token_budget,
         rpm_limit: rpm_limit,
         runtime: runtime,
         runner: :widget_turn,
         opts: opts
       }}
    end
  end

  defp prepare_context_smoke(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         runtime <- runtime_evaluation_metadata(settings, opts),
         :ok <- check_runtime_routes(runtime),
         cases <- context_smoke_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit, runtime),
         token_budget <- Keyword.get(opts, :token_budget, 420_000),
         rpm_limit <- Keyword.get(opts, :rpm_limit, 5) do
      {:ok,
       %{
         scope: scope,
         tenant_public_id: tenant_public_id,
         origin: origin,
         assistant_profile: assistant_profile,
         cases: cases,
         daily_attempt_limit: daily_attempt_limit,
         current_daily_openrouter_attempts: BudgetPolicy.daily_openrouter_attempts(scope),
         token_budget: token_budget,
         rpm_limit: rpm_limit,
         runtime: runtime,
         runner: :widget_turn,
         opts: opts
       }}
    end
  end

  defp prepare_tool_smoke(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         runtime <- runtime_evaluation_metadata(settings, opts),
         :ok <- check_runtime_routes(runtime),
         cases <- tool_smoke_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit, runtime),
         token_budget <- Keyword.get(opts, :token_budget, 420_000),
         rpm_limit <- Keyword.get(opts, :rpm_limit, 5) do
      {:ok,
       %{
         scope: scope,
         tenant_public_id: tenant_public_id,
         origin: origin,
         assistant_profile: assistant_profile,
         cases: cases,
         daily_attempt_limit: daily_attempt_limit,
         current_daily_openrouter_attempts: BudgetPolicy.daily_openrouter_attempts(scope),
         token_budget: token_budget,
         rpm_limit: rpm_limit,
         runtime: runtime,
         runner: :widget_turn,
         opts: opts
       }}
    end
  end

  defp prepare_corpus(tenant_public_id, origin, opts) do
    corpus_ids = List.wrap(Keyword.get(opts, :corpus))

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         runtime <- runtime_evaluation_metadata(settings, opts),
         :ok <- check_runtime_routes(runtime),
         {:ok, corpora} <- load_corpora(corpus_ids, opts),
         cases <- corpus_cases(corpora, opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit, runtime),
         token_budget <- Keyword.get(opts, :token_budget, 420_000),
         rpm_limit <- Keyword.get(opts, :rpm_limit, 5) do
      {:ok,
       %{
         evaluation_kind: "corpus",
         scope: scope,
         tenant_public_id: tenant_public_id,
         origin: origin,
         assistant_profile: assistant_profile,
         corpora: Enum.map(corpora, &Corpus.safe_summary/1),
         cases: cases,
         daily_attempt_limit: daily_attempt_limit,
         current_daily_openrouter_attempts: BudgetPolicy.daily_openrouter_attempts(scope),
         max_provider_requests:
           max_provider_requests(cases) * provider_request_route_multiplier(runtime),
         token_budget: token_budget,
         rpm_limit: rpm_limit,
         runtime: runtime,
         staging_baseline:
           StagingAudit.baseline(scope, settings,
             origin: origin,
             latest_session_limit: Keyword.get(opts, :latest_session_limit, 5)
           ),
         runner: :widget_turn,
         opts: opts
       }}
    end
  end

  defp load_corpora([], _opts), do: {:error, :corpus_required}

  defp load_corpora(corpus_ids, opts) do
    loaded =
      corpus_ids
      |> Enum.map(&Corpus.load(&1, opts))

    case Enum.find(loaded, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(loaded, fn {:ok, corpus} -> corpus end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp corpus_cases(corpora, opts) do
    Enum.flat_map(corpora, &Corpus.to_cases(&1, opts))
  end

  defp run_case(prepared, evaluation_case) do
    started_at = System.monotonic_time(:millisecond)

    with {:ok, session} <-
           Chat.start_session(prepared.scope,
             origin: prepared.origin,
             metadata: %{
               "assistant_evaluation" => true,
               "evaluation_case_id" => evaluation_case.id,
               "evaluation_runner" => runner_label(prepared.runner),
               "daily_attempt_limit" => prepared.daily_attempt_limit,
               "prompt_budget_mode" => evaluation_case.prompt_budget_mode
             }
           ),
         attrs <- chat_attrs(prepared, evaluation_case),
         {:ok, turn_results} <-
           run_case_turns(prepared, session, evaluation_case, attrs) do
      duration_ms = System.monotonic_time(:millisecond) - started_at
      {:ok, safe_success(evaluation_case, turn_results, duration_ms)}
    else
      {:error, %{attempts: attempts, reason: reason}} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_failure(evaluation_case, attempts, reason, duration_ms)}

      {:error, reason} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_failure(evaluation_case, [], reason, duration_ms)}
    end
  end

  defp run_compaction_case(prepared, evaluation_case, case_index) do
    started_at = System.monotonic_time(:millisecond)

    case start_compaction_session(prepared, evaluation_case) do
      {:ok, session} ->
        case run_seeded_compaction_case(prepared, session, evaluation_case, case_index) do
          {:ok, turn_results, audit} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:ok,
             safe_compaction_success(evaluation_case, session, turn_results, audit, duration_ms)}

          {:error, %{attempts: attempts, reason: reason}} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_compaction_failure(
               evaluation_case,
               attempts,
               reason,
               session.public_id,
               duration_ms
             )}

          {:error, reason} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_compaction_failure(evaluation_case, [], reason, session.public_id, duration_ms)}
        end

      {:error, reason} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_compaction_failure(evaluation_case, [], reason, nil, duration_ms)}
    end
  end

  defp run_context_smoke_case(prepared, evaluation_case, case_index) do
    started_at = System.monotonic_time(:millisecond)

    case start_context_smoke_session(prepared, evaluation_case) do
      {:ok, session} ->
        case run_seeded_context_smoke_case(prepared, session, evaluation_case, case_index) do
          {:ok, turn_results, audit} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:ok,
             safe_context_smoke_success(
               evaluation_case,
               session,
               turn_results,
               audit,
               duration_ms
             )}

          {:error, %{attempts: attempts, reason: reason}} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_context_smoke_failure(
               evaluation_case,
               attempts,
               reason,
               session.public_id,
               duration_ms
             )}

          {:error, reason} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_context_smoke_failure(
               evaluation_case,
               [],
               reason,
               session.public_id,
               duration_ms
             )}
        end

      {:error, reason} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_context_smoke_failure(evaluation_case, [], reason, nil, duration_ms)}
    end
  end

  defp run_tool_smoke_case(prepared, evaluation_case, case_index) do
    started_at = System.monotonic_time(:millisecond)

    case start_context_smoke_session(prepared, evaluation_case) do
      {:ok, session} ->
        attrs = chat_attrs(prepared, evaluation_case)

        case run_compaction_turns(prepared, session, evaluation_case, attrs, case_index) do
          {:ok, turn_results} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at
            {:ok, audit} = AdminOperations.chat_session_audit(prepared.scope, session.public_id)

            case validate_tool_smoke_turns(turn_results) do
              :ok ->
                {:ok,
                 safe_context_smoke_success(
                   evaluation_case,
                   session,
                   turn_results,
                   audit,
                   duration_ms
                 )}

              {:error, reason} ->
                attempts = Enum.flat_map(turn_results, & &1.attempts)

                {:error,
                 safe_context_smoke_failure(
                   evaluation_case,
                   attempts,
                   reason,
                   session.public_id,
                   duration_ms
                 )}
            end

          {:error, %{attempts: attempts, reason: reason}} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_context_smoke_failure(
               evaluation_case,
               attempts,
               reason,
               session.public_id,
               duration_ms
             )}

          {:error, reason} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_context_smoke_failure(
               evaluation_case,
               [],
               reason,
               session.public_id,
               duration_ms
             )}
        end

      {:error, reason} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_context_smoke_failure(evaluation_case, [], reason, nil, duration_ms)}
    end
  end

  defp run_corpus_case(prepared, evaluation_case, case_index) do
    started_at = System.monotonic_time(:millisecond)

    case start_corpus_session(prepared, evaluation_case) do
      {:ok, session} ->
        case run_seeded_corpus_case(prepared, session, evaluation_case, case_index) do
          {:ok, turn_results} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at
            {:ok, audit} = AdminOperations.chat_session_audit(prepared.scope, session.public_id)

            {:ok,
             safe_corpus_success(
               evaluation_case,
               session,
               turn_results,
               audit,
               duration_ms
             )}

          {:error, %{attempts: attempts, reason: reason}} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_corpus_failure(
               evaluation_case,
               attempts,
               reason,
               session.public_id,
               duration_ms
             )}

          {:error, reason} ->
            duration_ms = System.monotonic_time(:millisecond) - started_at

            {:error,
             safe_corpus_failure(evaluation_case, [], reason, session.public_id, duration_ms)}
        end

      {:error, reason} ->
        duration_ms = System.monotonic_time(:millisecond) - started_at
        {:error, safe_corpus_failure(evaluation_case, [], reason, nil, duration_ms)}
    end
  end

  defp start_compaction_session(prepared, evaluation_case) do
    Chat.start_session(prepared.scope,
      origin: prepared.origin,
      metadata: %{
        "assistant_evaluation" => true,
        "evaluation_kind" => evaluation_case.evaluation_kind,
        "evaluation_case_id" => evaluation_case.id,
        "prompt_budget_mode" => evaluation_case.prompt_budget_mode
      }
    )
  end

  defp start_corpus_session(prepared, evaluation_case) do
    Chat.start_session(prepared.scope,
      origin: prepared.origin,
      metadata: %{
        "assistant_evaluation" => true,
        "evaluation_kind" => evaluation_case.evaluation_kind,
        "evaluation_case_id" => evaluation_case.id,
        "corpus_id" => evaluation_case.corpus_id,
        "corpus_track" => evaluation_case.corpus_track,
        "scenario_id" => evaluation_case.scenario_id,
        "workflow_contract" => evaluation_case.workflow_contract,
        "expertise_mode" => evaluation_case.expertise_mode,
        "prompt_budget_mode" => evaluation_case.prompt_budget_mode
      }
    )
  end

  defp start_context_smoke_session(prepared, evaluation_case) do
    Chat.start_session(prepared.scope,
      origin: prepared.origin,
      metadata: %{
        "assistant_evaluation" => true,
        "evaluation_kind" => evaluation_case.evaluation_kind,
        "evaluation_case_id" => evaluation_case.id,
        "prompt_budget_mode" => evaluation_case.prompt_budget_mode
      }
    )
  end

  defp run_seeded_compaction_case(prepared, session, evaluation_case, case_index) do
    with :ok <- seed_compaction_messages(prepared.scope, session, evaluation_case.seed_messages),
         attrs <- chat_attrs(prepared, evaluation_case),
         {:ok, turn_results} <-
           run_compaction_turns(prepared, session, evaluation_case, attrs, case_index),
         {:ok, audit} <- AdminOperations.chat_session_audit(prepared.scope, session.public_id) do
      {:ok, turn_results, audit}
    end
  end

  defp run_seeded_context_smoke_case(prepared, session, evaluation_case, case_index) do
    with :ok <- seed_compaction_messages(prepared.scope, session, evaluation_case.seed_messages),
         attrs <- context_smoke_attrs(prepared, evaluation_case),
         {:ok, turn_results} <-
           run_compaction_turns(prepared, session, evaluation_case, attrs, case_index),
         {:ok, audit} <- AdminOperations.chat_session_audit(prepared.scope, session.public_id) do
      {:ok, turn_results, audit}
    end
  end

  defp run_seeded_corpus_case(prepared, session, evaluation_case, case_index) do
    with :ok <- seed_compaction_messages(prepared.scope, session, evaluation_case.seed_messages),
         attrs <- corpus_attrs(prepared, evaluation_case) do
      run_corpus_turns(prepared, session, evaluation_case, attrs, case_index)
    end
  end

  defp public_summary(prepared) do
    max_requests = prepared_max_provider_requests(prepared)

    %{
      dry_run: true,
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      planned_cases: length(prepared.cases),
      runner: runner_label(prepared.runner),
      max_provider_requests: max_requests,
      daily_attempt_limit: prepared.daily_attempt_limit,
      current_daily_openrouter_attempts: prepared.current_daily_openrouter_attempts,
      remaining_daily_attempts_after_max:
        prepared.daily_attempt_limit - prepared.current_daily_openrouter_attempts - max_requests,
      models: prepared.cases |> Enum.map(& &1.model) |> Enum.uniq(),
      route_mode: prepared.runtime.route_mode,
      route_ids: summary_route_ids(prepared),
      tenant_route_limit: prepared.runtime.tenant_route_limit,
      provider_request_route_multiplier: provider_request_route_multiplier(prepared.runtime),
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_families: prepared.cases |> Enum.map(& &1.prompt_family) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit
    }
  end

  defp public_compaction_summary(prepared) do
    max_requests = prepared_max_provider_requests(prepared)

    %{
      dry_run: true,
      evaluation_kind: "single_session_compaction",
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      planned_chat_sessions: length(prepared.cases),
      planned_cases: length(prepared.cases),
      runner: runner_label(prepared.runner),
      max_provider_requests: max_requests,
      daily_attempt_limit: prepared.daily_attempt_limit,
      current_daily_openrouter_attempts: prepared.current_daily_openrouter_attempts,
      remaining_daily_attempts_after_max:
        prepared.daily_attempt_limit - prepared.current_daily_openrouter_attempts - max_requests,
      models: prepared.cases |> Enum.map(& &1.model) |> Enum.uniq(),
      route_mode: prepared.runtime.route_mode,
      route_ids: summary_route_ids(prepared),
      tenant_route_limit: prepared.runtime.tenant_route_limit,
      provider_request_route_multiplier: provider_request_route_multiplier(prepared.runtime),
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit,
      cases: Enum.map(prepared.cases, &Cases.safe_compaction_case_plan/1)
    }
  end

  defp public_context_smoke_summary(prepared) do
    max_requests = prepared_max_provider_requests(prepared)
    evaluation_kind = single_session_evaluation_kind(prepared.cases)

    %{
      dry_run: true,
      evaluation_kind: evaluation_kind,
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      planned_chat_sessions: length(prepared.cases),
      planned_cases: length(prepared.cases),
      runner: runner_label(prepared.runner),
      max_provider_requests: max_requests,
      daily_attempt_limit: prepared.daily_attempt_limit,
      current_daily_openrouter_attempts: prepared.current_daily_openrouter_attempts,
      remaining_daily_attempts_after_max:
        prepared.daily_attempt_limit - prepared.current_daily_openrouter_attempts - max_requests,
      models: prepared.cases |> Enum.map(& &1.model) |> Enum.uniq(),
      route_mode: prepared.runtime.route_mode,
      route_ids: summary_route_ids(prepared),
      tenant_route_limit: prepared.runtime.tenant_route_limit,
      provider_request_route_multiplier: provider_request_route_multiplier(prepared.runtime),
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit,
      cases: Enum.map(prepared.cases, &Cases.safe_context_smoke_case_plan/1)
    }
  end

  defp public_corpus_summary(prepared) do
    max_requests = prepared_max_provider_requests(prepared)

    %{
      dry_run: true,
      evaluation_kind: "corpus",
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      planned_chat_sessions: length(prepared.cases),
      planned_cases: length(prepared.cases),
      runner: runner_label(prepared.runner),
      corpora: prepared.corpora,
      corpus_tracks: prepared.cases |> Enum.map(& &1.corpus_track) |> Enum.uniq(),
      max_provider_requests: max_requests,
      daily_attempt_limit: prepared.daily_attempt_limit,
      current_daily_openrouter_attempts: prepared.current_daily_openrouter_attempts,
      remaining_daily_attempts_after_max:
        prepared.daily_attempt_limit - prepared.current_daily_openrouter_attempts - max_requests,
      models: prepared.cases |> Enum.map(& &1.model) |> Enum.uniq(),
      route_mode: prepared.runtime.route_mode,
      route_ids: summary_route_ids(prepared),
      tenant_route_limit: prepared.runtime.tenant_route_limit,
      provider_request_route_multiplier: provider_request_route_multiplier(prepared.runtime),
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit,
      staging_baseline: prepared.staging_baseline,
      cases: Enum.map(prepared.cases, &Cases.safe_corpus_case_plan/1)
    }
  end

  defp runtime_evaluation_metadata(settings, opts) do
    tenant_route_limit = tenant_route_limit(opts)
    tenant_route_ids = tenant_route_ids(settings, tenant_route_limit)

    %{
      route_mode: route_mode(opts),
      tenant_route_ids: tenant_route_ids,
      tenant_route_limit: tenant_route_limit,
      llm_response_retry_budget: settings.llm_response_retry_budget || 0,
      openrouter_provider_strategy: settings.openrouter_provider_strategy
    }
  end

  defp route_mode(opts) do
    if Keyword.get(opts, :tenant_routes, false) do
      "tenant_live_llm_routes"
    else
      "single_model"
    end
  end

  defp tenant_route_ids(settings, tenant_route_limit) do
    settings.live_llm_routes
    |> RouteCatalog.normalize_route_ids()
    |> maybe_limit_routes(tenant_route_limit)
  end

  defp tenant_route_limit(opts) do
    case Keyword.get(opts, :tenant_route_limit) do
      value when is_integer(value) and value > 0 -> value
      _other -> nil
    end
  end

  defp maybe_limit_routes(route_ids, limit) when is_integer(limit) and limit > 0,
    do: Enum.take(route_ids, limit)

  defp maybe_limit_routes(route_ids, _limit), do: route_ids

  defp evaluation_route_ids(
         %{runtime: %{route_mode: "tenant_live_llm_routes", tenant_route_ids: route_ids}},
         _case
       )
       when route_ids != [],
       do: route_ids

  defp evaluation_route_ids(_prepared, evaluation_case), do: [evaluation_case.model]

  defp summary_route_ids(%{
         runtime: %{route_mode: "tenant_live_llm_routes", tenant_route_ids: route_ids}
       }),
       do: route_ids

  defp summary_route_ids(_prepared), do: []

  defp prepared_max_provider_requests(prepared),
    do:
      max_provider_requests(prepared.cases) * provider_request_route_multiplier(prepared.runtime)

  defp provider_request_route_multiplier(%{route_mode: "tenant_live_llm_routes"} = runtime) do
    route_count = max(length(runtime.tenant_route_ids), 1)
    retry_multiplier = max(runtime.llm_response_retry_budget + 1, 1)
    route_count * retry_multiplier
  end

  defp provider_request_route_multiplier(_runtime), do: 1

  defp check_runtime_routes(%{route_mode: "tenant_live_llm_routes", tenant_route_ids: []}),
    do: {:error, :tenant_routes_not_configured}

  defp check_runtime_routes(_runtime), do: :ok

  defp chat_attrs(prepared, evaluation_case) do
    route_ids = evaluation_route_ids(prepared, evaluation_case)

    runtime_attrs =
      Workflow.chat_response_attrs(
        "live",
        evaluation_case.workflow_contract,
        route_ids,
        daily_attempt_limit: prepared.daily_attempt_limit,
        llm_response_retry_budget: prepared.runtime.llm_response_retry_budget,
        max_native_tool_rounds: Settings.fixed_native_tool_rounds(),
        openrouter_provider_strategy: prepared.runtime.openrouter_provider_strategy
      )

    assistant_profile =
      case evaluation_case.assistant_profile do
        :tenant -> prepared.assistant_profile
        :general_store -> general_store_profile(prepared.assistant_profile)
        :hardware_store_niche -> hardware_store_niche_profile(prepared.assistant_profile)
        :none -> nil
      end

    runtime_attrs
    |> Keyword.put(:assistant_profile, assistant_profile)
    |> Keyword.put(:prompt_budget_mode, evaluation_case.prompt_budget_mode)
    |> maybe_merge_llm_opts(prepared.opts)
    |> maybe_put_forced_compaction_budget(evaluation_case)
    |> maybe_put_rag_opts(prepared.opts)
  end

  defp corpus_attrs(prepared, evaluation_case) do
    prepared
    |> chat_attrs(evaluation_case)
    |> Keyword.update(:metadata, %{}, fn metadata ->
      metadata
      |> Map.new()
      |> Map.merge(%{
        "corpus_id" => evaluation_case.corpus_id,
        "corpus_track" => evaluation_case.corpus_track,
        "scenario_id" => evaluation_case.scenario_id,
        "expertise_mode" => evaluation_case.expertise_mode,
        "corpus_labels" => evaluation_case.labels
      })
    end)
  end

  defp context_smoke_attrs(prepared, evaluation_case) do
    prepared
    |> chat_attrs(evaluation_case)
    |> Keyword.put(:context_recall, evaluation_case.context_recall)
  end

  defp maybe_put_rag_opts(attrs, opts) do
    case Keyword.fetch(opts, :rag_opts) do
      {:ok, rag_opts} -> Keyword.put(attrs, :rag_opts, rag_opts)
      :error -> attrs
    end
  end

  defp maybe_merge_llm_opts(attrs, opts) do
    case Keyword.fetch(opts, :llm_opts) do
      {:ok, llm_opts} when is_list(llm_opts) ->
        Keyword.update(attrs, :llm_opts, llm_opts, &Keyword.merge(&1, llm_opts))

      _other ->
        attrs
    end
  end

  defp maybe_put_forced_compaction_budget(attrs, %{force_compaction: true} = evaluation_case)
       when evaluation_case.seed_token_estimate > 0 do
    budget = PromptBudget.new(mode: evaluation_case.prompt_budget_mode)
    min_tokens = max(evaluation_case.seed_token_estimate - 64, 1)

    forced_budget = %{
      budget
      | session_compaction_min_tokens: min_tokens,
        session_compaction_max_tokens: min_tokens,
        hard_input_cap_tokens:
          max(budget.hard_input_cap_tokens, evaluation_case.seed_token_estimate + 1_024)
    }

    Keyword.put(attrs, :prompt_budget, forced_budget)
  end

  defp maybe_put_forced_compaction_budget(attrs, _evaluation_case), do: attrs

  defp runner_label(:widget_turn), do: "widget_turn"

  defp run_case_turns(prepared, session, evaluation_case, attrs) do
    evaluation_case.turns
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {prompt, index}, {:ok, results} ->
      maybe_throttle(prepared, index)

      case run_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, index) do
        {:ok, result} -> {:cont, {:ok, results ++ [result]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_compaction_turns(prepared, session, evaluation_case, attrs, case_index) do
    evaluation_case.turns
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {prompt, turn_index}, {:ok, results} ->
      maybe_throttle_compaction(prepared, evaluation_case, case_index, turn_index)

      case run_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index) do
        {:ok, result} -> {:cont, {:ok, results ++ [result]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_corpus_turns(prepared, session, evaluation_case, attrs, case_index) do
    evaluation_case.turns
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {prompt, turn_index}, {:ok, results} ->
      maybe_throttle_compaction(prepared, evaluation_case, case_index, turn_index)

      case run_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index) do
        {:ok, result} -> {:cont, {:ok, results ++ [result]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp run_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index) do
    run_widget_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index)
  end

  defp run_widget_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index) do
    metadata =
      attrs
      |> Keyword.get(:metadata, %{})
      |> Map.new()
      |> Map.merge(%{
        "assistant_evaluation" => true,
        "evaluation_case_id" => evaluation_case.id,
        "evaluation_kind" => evaluation_case[:evaluation_kind] || "matrix",
        "evaluation_runner" => "widget_turn",
        "daily_attempt_limit" => prepared.daily_attempt_limit,
        "prompt_budget_mode" => evaluation_case.prompt_budget_mode
      })

    turn_attrs =
      attrs
      |> Keyword.put(:client_turn_id, evaluation_client_turn_id(evaluation_case, turn_index))
      |> Keyword.put(:enqueue?, false)
      |> Keyword.put(:metadata, metadata)

    with {:ok, %{turn: turn}} <-
           Chat.start_widget_turn(prepared.scope, session.public_id, prompt, turn_attrs),
         {:ok, completed_turn} <- Chat.run_widget_turn(prepared.scope, turn, attrs) do
      completed_turn = Chat.get_turn(prepared.scope, completed_turn.id) || completed_turn
      attempts = attempts_for_widget_turn(prepared, session, completed_turn)

      {:ok,
       %{
         turn: completed_turn,
         session: completed_turn.session,
         user_message: completed_turn.user_message,
         assistant_message: completed_turn.assistant_message,
         attempts: attempts,
         grounding_context: grounding_context_from_attempts(attempts)
       }}
    else
      {:error, %{turn: turn, reason: reason}} ->
        attempts = attempts_for_widget_turn(prepared, session, turn)
        {:error, %{attempts: attempts, reason: reason}}

      {:error, reason} ->
        {:error, %{attempts: [], reason: reason}}
    end
  end

  defp evaluation_client_turn_id(evaluation_case, turn_index) do
    suffix = System.unique_integer([:positive])
    "eval_#{safe_client_id(evaluation_case.id)}_#{turn_index}_#{suffix}"
  end

  defp safe_client_id(value) do
    value
    |> to_string()
    |> String.replace(~r/[^A-Za-z0-9_-]/, "_")
    |> String.slice(0, 120)
  end

  defp attempts_for_widget_turn(prepared, session, turn) do
    user_message_id =
      cond do
        is_integer(turn.user_message_id) -> turn.user_message_id
        match?(%{user_message: %{id: id}} when is_integer(id), turn) -> turn.user_message.id
        true -> nil
      end

    if is_integer(user_message_id) do
      prepared.scope
      |> Attempts.list_for_session(session)
      |> Enum.filter(&(&1.user_message_id == user_message_id))
    else
      []
    end
  end

  defp grounding_context_from_attempts(attempts) do
    metadata =
      attempts
      |> Enum.reverse()
      |> Enum.find_value(%{}, fn
        %Attempt{metadata: metadata} when is_map(metadata) ->
          tool_names = metadata["server_tool_names"] || []

          if tool_names != [] or metadata["server_tool_result_count"] do
            metadata
          else
            nil
          end

        _attempt ->
          nil
      end)

    %{
      metadata:
        Map.take(metadata, [
          "server_tool_names",
          "server_tool_result_count",
          "server_tool_failed_count"
        ]),
      live_facts_status: metadata["live_facts_status"]
    }
  end

  defp seed_compaction_messages(scope, session, seed_messages) do
    Enum.reduce_while(seed_messages, :ok, fn seed_message, :ok ->
      result =
        case seed_message.role do
          "user" -> Chat.append_user_message(scope, session, seed_message.content)
          "assistant" -> Chat.append_assistant_message(scope, session, seed_message.content)
        end

      case result do
        {:ok, _message_result} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp safe_success(evaluation_case, turn_results, duration_ms) do
    attempts = Enum.flat_map(turn_results, & &1.attempts)
    final_answer = turn_results |> List.last() |> Map.fetch!(:assistant_message)

    %{
      case_id: evaluation_case.id,
      prompt_family: evaluation_case.prompt_family,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "succeeded",
      duration_ms: duration_ms,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, & &1.id),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      rubric_flags: rubric_flags(evaluation_case.prompt_family, final_answer.content_redacted)
    }
  end

  defp safe_compaction_success(evaluation_case, session, turn_results, audit, duration_ms) do
    attempts = Enum.flat_map(turn_results, & &1.attempts)
    final_answer = turn_results |> List.last() |> Map.fetch!(:assistant_message)

    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session.public_id,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "succeeded",
      duration_ms: duration_ms,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      prompt_count: evaluation_case.prompt_count,
      total_messages: audit.analytics.total_messages,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, & &1.id),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      current_summary: safe_compaction_summary(audit.current_summary),
      summary_history_count: length(audit.summaries),
      context_budget: safe_context_budget(audit.context_budget),
      failure_summary: audit.failure_summary,
      rubric_flags: rubric_flags("compaction", final_answer.content_redacted)
    }
  end

  defp safe_context_smoke_success(evaluation_case, session, turn_results, audit, duration_ms) do
    attempts = Enum.flat_map(turn_results, & &1.attempts)
    final_answer = turn_results |> List.last() |> Map.fetch!(:assistant_message)

    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session.public_id,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "succeeded",
      duration_ms: duration_ms,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      prompt_count: evaluation_case.prompt_count,
      total_messages: audit.analytics.total_messages,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, & &1.id),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      current_summary: safe_compaction_summary(audit.current_summary),
      summary_history_count: length(audit.summaries),
      context_budget: safe_context_budget(audit.context_budget),
      failure_summary: audit.failure_summary,
      tool_usage: safe_tool_usage(turn_results),
      rubric_flags:
        rubric_flags(rubric_prompt_family(evaluation_case), final_answer.content_redacted)
    }
  end

  defp safe_corpus_success(evaluation_case, session, turn_results, audit, duration_ms) do
    attempts = Enum.flat_map(turn_results, & &1.attempts)
    final_answer = turn_results |> List.last() |> Map.fetch!(:assistant_message)

    scoring =
      Scoring.score_case(evaluation_case, final_answer.content_redacted, turn_results, audit)

    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      corpus_id: evaluation_case.corpus_id,
      corpus_track: evaluation_case.corpus_track,
      scenario_id: evaluation_case.scenario_id,
      labels: evaluation_case.labels,
      provenance: evaluation_case.provenance,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session.public_id,
      turn_ids: turn_ids(turn_results),
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      expertise_mode: evaluation_case.expertise_mode,
      model: evaluation_case.model,
      status: "succeeded",
      duration_ms: duration_ms,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, & &1.id),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      scoring: scoring,
      failure_labels: scoring.failure_labels,
      rubric_flags: Map.take(scoring.dimensions, Rubric.dimensions())
    }
  end

  defp safe_failure(evaluation_case, attempts, reason, duration_ms) do
    %{
      case_id: evaluation_case.id,
      prompt_family: evaluation_case.prompt_family,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "failed",
      duration_ms: duration_ms,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, &safe_attempt_id/1) |> Enum.reject(&is_nil/1),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      error_type: safe_error_type(reason),
      rubric_flags: %{}
    }
  end

  defp safe_compaction_failure(evaluation_case, attempts, reason, session_id, duration_ms) do
    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session_id,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "failed",
      duration_ms: duration_ms,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, &safe_attempt_id/1) |> Enum.reject(&is_nil/1),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      current_summary: nil,
      context_budget: nil,
      error_type: safe_error_type(reason),
      rubric_flags: %{}
    }
  end

  defp safe_context_smoke_failure(evaluation_case, attempts, reason, session_id, duration_ms) do
    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session_id,
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      model: evaluation_case.model,
      status: "failed",
      duration_ms: duration_ms,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, &safe_attempt_id/1) |> Enum.reject(&is_nil/1),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      current_summary: nil,
      context_budget: nil,
      error_type: safe_error_type(reason),
      rubric_flags: %{}
    }
  end

  defp safe_corpus_failure(evaluation_case, attempts, reason, session_id, duration_ms) do
    failure_label = runtime_failure_label(reason)

    %{
      case_id: evaluation_case.id,
      evaluation_kind: evaluation_case.evaluation_kind,
      corpus_id: evaluation_case.corpus_id,
      corpus_track: evaluation_case.corpus_track,
      scenario_id: evaluation_case.scenario_id,
      labels: evaluation_case.labels,
      provenance: evaluation_case.provenance,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      session_id: session_id,
      turn_ids: [],
      behavior_mode: evaluation_case.behavior_mode,
      workflow_contract: evaluation_case.workflow_contract,
      expertise_mode: evaluation_case.expertise_mode,
      model: evaluation_case.model,
      status: "failed",
      duration_ms: duration_ms,
      prompt_count: evaluation_case.prompt_count,
      provider_requests: length(attempts),
      attempt_ids: Enum.map(attempts, &safe_attempt_id/1) |> Enum.reject(&is_nil/1),
      usage: aggregate_usage(attempts),
      route_diagnostics: RouteDiagnostics.build(attempts),
      attempt_runtime_diagnostics: AttemptRuntimeDiagnostics.build(attempts),
      error_type: safe_error_type(reason),
      scoring: %{dimensions: %{}, failure_labels: [failure_label], evidence: %{}},
      failure_labels: [failure_label],
      rubric_flags: %{}
    }
  end

  defp aggregate_usage(attempts) do
    Enum.reduce(attempts, %{input_tokens: 0, output_tokens: 0}, fn
      %Attempt{} = attempt, usage ->
        %{
          input_tokens: usage.input_tokens + (attempt.input_tokens || 0),
          output_tokens: usage.output_tokens + (attempt.output_tokens || 0)
        }

      _attempt, usage ->
        usage
    end)
  end

  defp validate_tool_smoke_turns(turn_results) do
    tool_usage = safe_tool_usage(turn_results)

    if tool_usage.server_tool_turns > 0 do
      :ok
    else
      {:error, :tool_smoke_no_server_tools}
    end
  end

  defp safe_tool_usage(turn_results) do
    contexts =
      turn_results
      |> List.wrap()
      |> Enum.map(&Map.get(&1, :grounding_context))
      |> Enum.filter(&match?(%{metadata: metadata} when is_map(metadata), &1))

    server_tool_turns =
      Enum.count(contexts, fn context ->
        context.metadata
        |> Map.get("server_tool_names", [])
        |> List.wrap()
        |> Enum.any?()
      end)

    server_tool_names =
      contexts
      |> Enum.flat_map(fn context ->
        context.metadata
        |> Map.get("server_tool_names", [])
        |> List.wrap()
      end)
      |> Enum.uniq()

    %{
      server_tool_turns: server_tool_turns,
      server_tool_names: server_tool_names,
      server_tool_result_count:
        Enum.sum(Enum.map(contexts, &safe_integer(&1.metadata["server_tool_result_count"]))),
      server_tool_failed_count:
        Enum.sum(Enum.map(contexts, &safe_integer(&1.metadata["server_tool_failed_count"]))),
      live_facts_statuses:
        contexts
        |> Enum.map(& &1.live_facts_status)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp assistant_profile(scope, cases) do
    if Enum.any?(cases, &assistant_profile_required?/1) do
      case Tenants.get_assistant_profile(scope) do
        %AssistantProfile{enabled: true} = profile -> {:ok, profile}
        _profile -> {:error, :assistant_profile_not_ready}
      end
    else
      {:ok, nil}
    end
  end

  defp assistant_profile_required?(%{assistant_profile: :tenant}), do: true
  defp assistant_profile_required?(%{assistant_profile: :general_store}), do: true
  defp assistant_profile_required?(%{assistant_profile: :hardware_store_niche}), do: true
  defp assistant_profile_required?(_case), do: false

  defp general_store_profile(%AssistantProfile{} = profile) do
    %{
      profile
      | enabled: true,
        store_domain: "Tienda general",
        customer_segments: [
          "Compradores que exploran varias categorias en una tienda mixta",
          "Clientes que comparan opciones por precio, uso y disponibilidad"
        ],
        jobs_to_be_done: [
          "Ayudar a descubrir productos reales del catalogo general",
          "Comparar alternativas disponibles sin forzar una categoria especifica"
        ],
        language_guidance: [
          "Interpretar preguntas generales de compra, regalos, reposicion y comparacion",
          "Tolerar errores de escritura y pedir aclaracion solo cuando cambie la recomendacion"
        ],
        selection_dimensions: [
          "Categoria solicitada",
          "Precio y moneda disponible",
          "Uso previsto y compatibilidad basica",
          "Disponibilidad y evidencia del catalogo antes de recomendar"
        ],
        disambiguation_policy: [
          "Si la solicitud es muy amplia, ofrecer una opcion inicial y una pregunta breve",
          "Si la categoria no coincide con evidencia del catalogo, decirlo temprano"
        ],
        niche_boundaries: [
          "No inventar productos solo porque la tienda tenga muchas categorias",
          "No mostrar codigos internos, claves de cita ni datos tecnicos que no ayuden al cliente"
        ]
    }
  end

  defp general_store_profile(_profile), do: nil

  defp hardware_store_niche_profile(%AssistantProfile{} = profile) do
    %{
      profile
      | enabled: true,
        store_domain: "Ferreteria y herramientas",
        customer_segments: [
          "Personas reparando el hogar",
          "Compradores que describen problemas sin conocer el nombre tecnico"
        ],
        jobs_to_be_done: [
          "Reparar filtraciones, banos, paredes, fijaciones y mantenimiento domestico",
          "Elegir materiales, herramientas y accesorios compatibles con el uso descrito"
        ],
        language_guidance: [
          "Interpretar terminos venezolanos e imprecisos como poceta, bano, filtracion, pega, taco, bloque y pintura",
          "Tolerar errores de escritura y pedir aclaracion solo cuando cambie la compatibilidad"
        ],
        selection_dimensions: [
          "Uso interior o exterior",
          "Material de la superficie",
          "Compatibilidad y seguridad antes de precio",
          "Disponibilidad y precio solo desde catalogo o hechos en vivo"
        ],
        disambiguation_policy: [
          "Preguntar superficie, medida, material o uso cuando falte para recomendar con seguridad",
          "Si el catalogo no contiene una opcion del nicho, decirlo temprano y ofrecer busqueda relacionada"
        ],
        niche_boundaries: [
          "No inventar productos de ferreteria si el catalogo activo no los contiene",
          "No afirmar compatibilidad tecnica sin evidencia del catalogo"
        ]
    }
  end

  defp hardware_store_niche_profile(_profile), do: nil

  defp check_models(cases) do
    if Enum.all?(cases, fn evaluation_case ->
         match?({:ok, _route}, RouteCatalog.fetch(evaluation_case.model))
       end) do
      :ok
    else
      {:error, :unknown_route}
    end
  end

  defp check_semantic_gate(scope) do
    if Health.semantic_ready?(scope), do: :ok, else: {:error, :semantic_rag_not_ready}
  end

  defp check_daily_budget(scope, cases, daily_attempt_limit, runtime) do
    current_attempts = BudgetPolicy.daily_openrouter_attempts(scope)
    required_attempts = max_provider_requests(cases) * provider_request_route_multiplier(runtime)

    if current_attempts + required_attempts <= daily_attempt_limit do
      :ok
    else
      {:error,
       {:daily_attempt_budget_not_ready,
        %{
          current_daily_openrouter_attempts: current_attempts,
          required_provider_requests: required_attempts,
          daily_attempt_limit: daily_attempt_limit
        }}}
    end
  end

  defp daily_attempt_limit(settings, opts) do
    Keyword.get(opts, :daily_attempt_limit, settings.live_llm_daily_attempt_limit)
  end

  defp maybe_throttle(%{rpm_limit: rpm_limit}, turn_index)
       when is_integer(rpm_limit) and rpm_limit > 0 do
    if turn_index > 1 do
      Process.sleep(div(60_000, rpm_limit))
    end
  end

  defp maybe_throttle(_prepared, _turn_index), do: :ok

  defp maybe_throttle_compaction(%{rpm_limit: rpm_limit}, evaluation_case, case_index, turn_index)
       when is_integer(rpm_limit) and rpm_limit > 0 do
    if case_index > 1 or turn_index > 1 do
      provider_requests_per_turn = max(evaluation_case.max_provider_requests, 1)
      turns_per_minute = max(div(rpm_limit, provider_requests_per_turn), 1)
      Process.sleep(div(60_000, turns_per_minute) + 2_000)
    end
  end

  defp maybe_throttle_compaction(_prepared, _evaluation_case, _case_index, _turn_index),
    do: :ok

  defp single_session_evaluation_kind([%{evaluation_kind: evaluation_kind} | _rest]),
    do: evaluation_kind

  defp single_session_evaluation_kind(_cases), do: "single_session_context_smoke"

  defp rubric_prompt_family(%{evaluation_kind: "single_session_tool_smoke"}), do: "tool_smoke"

  defp rubric_prompt_family(%{evaluation_kind: "single_session_context_smoke"}),
    do: "context_smoke"

  defp rubric_prompt_family(_evaluation_case), do: "context_smoke"

  defp safe_compaction_summary(nil), do: nil

  defp safe_compaction_summary(summary) do
    Map.take(summary, [
      :id,
      :status,
      :summary_type,
      :privacy_class,
      :source_message_count,
      :source_event_count,
      :summary_token_estimate,
      :source_start_sequence,
      :source_end_sequence,
      :metadata
    ])
  end

  defp safe_context_budget(nil), do: nil

  defp safe_context_budget(context_budget) do
    Map.take(context_budget, [
      :total_input_tokens_estimate,
      :target_input_tokens,
      :normal_input_cap_tokens,
      :session_compaction_min_tokens,
      :session_compaction_max_tokens,
      :hard_input_cap_tokens,
      :summary_preserve_latest_messages,
      :budget_mode,
      :sources
    ])
  end

  defp safe_attempt_id(%Attempt{id: id}), do: id
  defp safe_attempt_id(_attempt), do: nil

  defp turn_ids(turn_results) do
    turn_results
    |> Enum.map(fn
      %{turn: %{public_id: public_id}} -> public_id
      _result -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp safe_integer(value) when is_integer(value), do: value
  defp safe_integer(_value), do: 0

  defp safe_error_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(_reason), do: "unknown"

  defp runtime_failure_label(%{type: :rate_limited}), do: "provider_runtime_issue"
  defp runtime_failure_label(%{type: :timeout}), do: "provider_runtime_issue"
  defp runtime_failure_label(%{type: :provider_unavailable}), do: "provider_runtime_issue"
  defp runtime_failure_label(:tool_smoke_no_server_tools), do: "tool_issue"
  defp runtime_failure_label(_reason), do: "runtime_issue"
end
