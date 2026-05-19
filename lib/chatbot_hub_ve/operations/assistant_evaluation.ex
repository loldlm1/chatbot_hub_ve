defmodule ChatbotHubVe.Operations.AssistantEvaluation do
  alias ChatbotHubVe.AdminOperations
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.RAG.Embeddings.Health
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.AssistantProfile
  alias ChatbotHubVe.Widget

  @default_models [
    "cerebras/gpt-oss-120b"
  ]

  @default_compaction_budget_modes ~w(8k 16k 32k)

  @default_compaction_live_turns [
    "Sigo con el mismo caso de compra que venimos trabajando. Usa el contexto anterior y dime que opcion del catalogo conviene sin repetir preguntas ya respondidas.",
    "Ahora resume la mejor alternativa disponible y dime si hay algo que no puedas confirmar con evidencia del catalogo."
  ]

  @default_context_smoke_turns [
    "Sigo arreglando la casa; ahora necesito algo para una filtracion del techo sin repetir una recomendacion que ya descarte.",
    "Y para fijar un cuadro en pared de bloque, que opcion del catalogo conviene?",
    "Volviendo a la poceta del bano, recuerda que el tanque botaba agua por dentro. Que habiamos descartado?"
  ]

  @default_tool_smoke_turns [
    "Estoy arreglando mi casa y necesito una recomendacion segura para una filtracion del techo.",
    "Si no tienes algo exacto, busca una alternativa que pueda servir antes de pintar la pared.",
    "Ahora necesito fijar un cuadro en una pared de bloque sin repetir preguntas ya respondidas.",
    "Del producto anterior, dime si sirve para interior y que debo confirmar antes de usarlo.",
    "Volviendo al bano, la poceta esta negra por dentro y no se limpia con cloro.",
    "Recomiendame algo solo si realmente hay evidencia del catalogo; si no, dime que dato falta."
  ]

  @default_prompt_families [
    %{
      id: "discovery",
      prompt: "Busco una recomendacion para una compra de uso general. Ayudame a elegir bien.",
      turns: [
        "Busco una recomendacion para una compra de uso general. Ayudame a elegir bien.",
        "Recuerda eso y dime una alternativa si la primera opcion no aplica."
      ]
    },
    %{
      id: "comparison",
      prompt: "Compara las opciones disponibles y dime cual conviene mas para un uso frecuente.",
      turns: [
        "Compara las opciones disponibles y dime cual conviene mas para un uso frecuente.",
        "Si ya hablamos de una opcion, no me vuelvas a preguntar lo mismo."
      ]
    },
    %{
      id: "fallback",
      prompt:
        "Necesito una opcion muy especifica; si no hay evidencia suficiente en el catalogo, dimelo claramente.",
      turns: [
        "Tengo una pocesa muy negra y sucia, le eche cloro y no se quita.",
        "Si no tienes eso exacto, dime temprano que alternativa segura se puede vender."
      ]
    }
  ]

  @default_behavior_modes [
    %{
      id: "generic_baseline",
      workflow_contract: "direct_answer",
      assistant_profile: :none
    },
    %{
      id: "niche_planned_server_tools",
      workflow_contract: "planned_answer",
      assistant_profile: :tenant
    }
  ]

  @rubric_dimensions [
    "grounding",
    "niche_fit",
    "clarification_quality",
    "unsupported_claim_avoidance",
    "read_only_compliance",
    "plain_text_compliance",
    "helpful_fallback"
  ]

  def default_models, do: @default_models
  def compaction_budget_modes, do: @default_compaction_budget_modes
  def prompt_families, do: @default_prompt_families
  def behavior_modes, do: @default_behavior_modes
  def rubric_dimensions, do: @rubric_dimensions

  def matrix(opts \\ []) do
    prompt_families = Keyword.get(opts, :prompt_families, @default_prompt_families)
    behavior_modes = Keyword.get(opts, :behavior_modes, @default_behavior_modes)
    models = Keyword.get(opts, :models, @default_models)

    for prompt_family <- prompt_families,
        behavior_mode <- behavior_modes,
        model <- models do
      %{
        id: "#{prompt_family.id}:#{behavior_mode.id}:#{model}",
        prompt_family: prompt_family.id,
        prompt: prompt_family.prompt,
        behavior_mode: behavior_mode.id,
        workflow_contract: behavior_mode.workflow_contract,
        assistant_profile: behavior_mode.assistant_profile,
        model: model,
        turns: prompt_turns(prompt_family),
        prompt_count: length(prompt_turns(prompt_family)),
        prompt_budget_mode: Keyword.get(opts, :prompt_budget_mode, "8k"),
        max_provider_requests: max_provider_requests_for_mode(behavior_mode)
      }
    end
  end

  def max_provider_requests(cases \\ matrix()) when is_list(cases) do
    Enum.reduce(cases, 0, fn evaluation_case, total ->
      total + evaluation_case.max_provider_requests * evaluation_case.prompt_count
    end)
  end

  def compaction_cases(opts \\ []) do
    models = Keyword.get(opts, :models, @default_models)
    model = List.first(models) || List.first(@default_models)

    prompt_budget_modes =
      Keyword.get(opts, :prompt_budget_modes, @default_compaction_budget_modes)

    live_turns = Keyword.get(opts, :compaction_live_turns, @default_compaction_live_turns)

    for prompt_budget_mode <- prompt_budget_modes do
      budget = PromptBudget.new(mode: prompt_budget_mode)
      seed_messages = seed_messages_for_budget(prompt_budget_mode)
      seed_tokens = PromptBudget.messages_tokens(seed_messages)

      %{
        id: "long_chat_compaction:#{prompt_budget_mode}:#{model}",
        evaluation_kind: "single_session_compaction",
        behavior_mode: "niche_planned_server_tools",
        workflow_contract: "planned_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_answer"}),
        planned_chat_sessions: 1,
        seed_messages: seed_messages,
        seed_message_count: length(seed_messages),
        seed_turn_count: div(length(seed_messages), 2),
        seed_token_estimate: seed_tokens,
        session_compaction_min_tokens: budget.session_compaction_min_tokens,
        session_compaction_max_tokens: budget.session_compaction_max_tokens,
        hard_input_cap_tokens: budget.hard_input_cap_tokens
      }
    end
  end

  def context_smoke_cases(opts \\ []) do
    models = Keyword.get(opts, :models, @default_models)
    model = List.first(models) || List.first(@default_models)
    prompt_budget_mode = Keyword.get(opts, :prompt_budget_mode, "8k")
    budget = PromptBudget.new(mode: prompt_budget_mode)
    seed_messages = context_smoke_seed_messages_for_budget(prompt_budget_mode)
    live_turns = Keyword.get(opts, :context_smoke_turns, @default_context_smoke_turns)

    [
      %{
        id: "context_smoke:#{prompt_budget_mode}:#{model}",
        evaluation_kind: "single_session_context_smoke",
        behavior_mode: "niche_planned_server_tools",
        workflow_contract: "planned_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_answer"}),
        planned_chat_sessions: 1,
        seed_messages: seed_messages,
        seed_message_count: length(seed_messages),
        seed_turn_count: div(length(seed_messages), 2),
        seed_token_estimate: PromptBudget.messages_tokens(seed_messages),
        session_compaction_min_tokens: budget.session_compaction_min_tokens,
        context_recall: [enabled: true, top_k: 2, token_cap: 220, threshold: 0.18]
      }
    ]
  end

  def tool_smoke_cases(opts \\ []) do
    models = Keyword.get(opts, :models, @default_models)
    model = List.first(models) || List.first(@default_models)
    prompt_budget_mode = Keyword.get(opts, :prompt_budget_mode, "8k")
    budget = PromptBudget.new(mode: prompt_budget_mode)
    live_turns = Keyword.get(opts, :tool_smoke_turns, @default_tool_smoke_turns)

    [
      %{
        id: "tool_smoke:#{prompt_budget_mode}:#{model}",
        evaluation_kind: "single_session_tool_smoke",
        behavior_mode: "niche_planned_server_tools",
        workflow_contract: "planned_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_answer"}),
        planned_chat_sessions: 1,
        seed_messages: [],
        seed_message_count: 0,
        seed_turn_count: 0,
        seed_token_estimate: 0,
        session_compaction_min_tokens: budget.session_compaction_min_tokens,
        context_recall: [enabled: false]
      }
    ]
  end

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

  def rubric_flags(prompt_family, content) when is_binary(content) do
    %{
      "grounding" => "manual_review",
      "niche_fit" => "manual_review",
      "clarification_quality" => "manual_review",
      "unsupported_claim_avoidance" => "manual_review",
      "read_only_compliance" => "manual_review",
      "plain_text_compliance" => plain_text_status(content),
      "helpful_fallback" => helpful_fallback_status(prompt_family)
    }
  end

  defp prepare(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         cases <- matrix(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit),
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
         runner: Keyword.get(opts, :runner, :widget_turn),
         opts: opts
       }}
    end
  end

  defp prepare_compaction(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         cases <- compaction_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit),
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
         runner: Keyword.get(opts, :runner, :widget_turn),
         opts: opts
       }}
    end
  end

  defp prepare_context_smoke(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         cases <- context_smoke_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit),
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
         runner: Keyword.get(opts, :runner, :widget_turn),
         opts: opts
       }}
    end
  end

  defp prepare_tool_smoke(tenant_public_id, origin, opts) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         {:ok, settings} <- Widget.get_or_create_settings(scope),
         cases <- tool_smoke_cases(opts),
         :ok <- check_models(cases),
         {:ok, assistant_profile} <- assistant_profile(scope, cases),
         daily_attempt_limit <- daily_attempt_limit(settings, opts),
         :ok <- check_daily_budget(scope, cases, daily_attempt_limit),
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
         runner: Keyword.get(opts, :runner, :widget_turn),
         opts: opts
       }}
    end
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

  defp public_summary(prepared) do
    max_requests = max_provider_requests(prepared.cases)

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
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_families: prepared.cases |> Enum.map(& &1.prompt_family) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit
    }
  end

  defp public_compaction_summary(prepared) do
    max_requests = max_provider_requests(prepared.cases)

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
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit,
      cases: Enum.map(prepared.cases, &safe_compaction_case_plan/1)
    }
  end

  defp public_context_smoke_summary(prepared) do
    max_requests = max_provider_requests(prepared.cases)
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
      behavior_modes: prepared.cases |> Enum.map(& &1.behavior_mode) |> Enum.uniq(),
      prompt_budget_modes: prepared.cases |> Enum.map(& &1.prompt_budget_mode) |> Enum.uniq(),
      token_budget: prepared.token_budget,
      rpm_limit: prepared.rpm_limit,
      cases: Enum.map(prepared.cases, &safe_context_smoke_case_plan/1)
    }
  end

  defp chat_attrs(prepared, evaluation_case) do
    runtime_attrs =
      Workflow.chat_response_attrs(
        "live",
        evaluation_case.workflow_contract,
        [evaluation_case.model],
        daily_attempt_limit: prepared.daily_attempt_limit
      )

    assistant_profile =
      case evaluation_case.assistant_profile do
        :tenant -> prepared.assistant_profile
        :none -> nil
      end

    runtime_attrs
    |> Keyword.put(:assistant_profile, assistant_profile)
    |> Keyword.put(:prompt_budget_mode, evaluation_case.prompt_budget_mode)
    |> maybe_put_rag_opts(prepared.opts)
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

  defp runner_label(:direct), do: "direct"
  defp runner_label(:widget_turn), do: "widget_turn"
  defp runner_label(value) when is_binary(value), do: value
  defp runner_label(_value), do: "widget_turn"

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

  defp run_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index) do
    case prepared.runner do
      :direct ->
        run_direct_evaluation_turn(prepared, session, prompt, attrs)

      "direct" ->
        run_direct_evaluation_turn(prepared, session, prompt, attrs)

      _runner ->
        run_widget_evaluation_turn(prepared, session, prompt, attrs, evaluation_case, turn_index)
    end
  end

  defp run_direct_evaluation_turn(prepared, session, prompt, attrs) do
    Chat.respond_to_user_message(prepared.scope, session.public_id, prompt, attrs)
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
         {:ok, completed_turn} <- Chat.run_widget_turn(prepared.scope, turn) do
      completed_turn = Chat.get_turn(prepared.scope, completed_turn.id) || completed_turn
      attempts = attempts_for_widget_turn(prepared, session, completed_turn)

      {:ok,
       %{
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
      current_summary: safe_compaction_summary(audit.current_summary),
      summary_history_count: length(audit.summaries),
      context_budget: safe_context_budget(audit.context_budget),
      failure_summary: audit.failure_summary,
      tool_usage: safe_tool_usage(turn_results),
      rubric_flags:
        rubric_flags(rubric_prompt_family(evaluation_case), final_answer.content_redacted)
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
      current_summary: nil,
      context_budget: nil,
      error_type: safe_error_type(reason),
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
    if Enum.any?(cases, &(&1.assistant_profile == :tenant)) do
      case Tenants.get_assistant_profile(scope) do
        %AssistantProfile{enabled: true} = profile -> {:ok, profile}
        _profile -> {:error, :assistant_profile_not_ready}
      end
    else
      {:ok, nil}
    end
  end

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

  defp check_daily_budget(scope, cases, daily_attempt_limit) do
    current_attempts = BudgetPolicy.daily_openrouter_attempts(scope)
    required_attempts = max_provider_requests(cases)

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

  defp max_provider_requests_for_mode(%{workflow_contract: "planned_answer"}), do: 2
  defp max_provider_requests_for_mode(_behavior_mode), do: 1

  defp prompt_turns(%{turns: turns}) when is_list(turns) and turns != [], do: turns
  defp prompt_turns(%{prompt: prompt}), do: [prompt]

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

  defp safe_compaction_case_plan(evaluation_case) do
    %{
      case_id: evaluation_case.id,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      model: evaluation_case.model,
      planned_chat_sessions: evaluation_case.planned_chat_sessions,
      live_turns: evaluation_case.prompt_count,
      max_provider_requests: evaluation_case.max_provider_requests * evaluation_case.prompt_count,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      session_compaction_min_tokens: evaluation_case.session_compaction_min_tokens,
      session_compaction_max_tokens: evaluation_case.session_compaction_max_tokens,
      hard_input_cap_tokens: evaluation_case.hard_input_cap_tokens
    }
  end

  defp safe_context_smoke_case_plan(evaluation_case) do
    %{
      case_id: evaluation_case.id,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      model: evaluation_case.model,
      planned_chat_sessions: evaluation_case.planned_chat_sessions,
      live_turns: evaluation_case.prompt_count,
      max_provider_requests: evaluation_case.max_provider_requests * evaluation_case.prompt_count,
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      session_compaction_min_tokens: evaluation_case.session_compaction_min_tokens,
      context_recall: evaluation_case.context_recall
    }
  end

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
      :reason,
      :provider,
      :model,
      :source_message_count,
      :source_token_estimate,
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

  defp seed_messages_for_budget(prompt_budget_mode) do
    budget = PromptBudget.new(mode: prompt_budget_mode)
    target_tokens = budget.session_compaction_min_tokens + 512

    1
    |> Stream.iterate(&(&1 + 1))
    |> Enum.reduce_while([], fn index, messages ->
      next_messages = messages ++ seed_message_pair(index)

      if PromptBudget.messages_tokens(next_messages) >= target_tokens do
        {:halt, next_messages}
      else
        {:cont, next_messages}
      end
    end)
  end

  defp context_smoke_seed_messages_for_budget(prompt_budget_mode) do
    budget = PromptBudget.new(mode: prompt_budget_mode)
    target_tokens = budget.session_compaction_min_tokens + 512

    initial_messages = [
      %{
        role: "user",
        content:
          "Estoy arreglando mi casa. La poceta del bano bota agua por dentro y creo que falla el sello del flotador."
      },
      %{
        role: "assistant",
        content:
          "Para ese caso no confirmo un sello de flotador disponible sin evidencia del catalogo; evita repetir selladores si ya no aplican."
      }
    ]

    1
    |> Stream.iterate(&(&1 + 1))
    |> Enum.reduce_while(initial_messages, fn index, messages ->
      next_messages = messages ++ context_smoke_filler_pair(index)

      if PromptBudget.messages_tokens(next_messages) >= target_tokens do
        {:halt, next_messages}
      else
        {:cont, next_messages}
      end
    end)
  end

  defp seed_message_pair(index) do
    [
      %{
        role: "user",
        content:
          bounded_seed_text(
            "Contexto largo #{index}: necesito conservar el mismo caso de compra, restricciones de uso, presupuesto aproximado, dudas ya respondidas y alternativas descartadas.",
            "cliente repite contexto seguro para evaluar compactacion sin datos privados"
          )
      },
      %{
        role: "assistant",
        content:
          bounded_seed_text(
            "Resumen parcial #{index}: queda pendiente recomendar solo productos con evidencia del catalogo, no inventar compatibilidad y recordar alternativas ya descartadas.",
            "asistente conserva memoria redactada para evaluar continuidad de la conversacion"
          )
      }
    ]
  end

  defp context_smoke_filler_pair(index) do
    [
      %{
        role: "user",
        content:
          bounded_seed_text(
            "Contexto de proyecto #{index}: sigo reparando la vivienda y ya descarte una opcion anterior porque no resolvia la necesidad.",
            "cliente conserva objetivo amplio de reparacion del hogar"
          )
      },
      %{
        role: "assistant",
        content:
          bounded_seed_text(
            "Seguimos con la reparacion del hogar #{index}: la respuesta debe distinguir la necesidad activa de temas previos y no repetir alternativas descartadas.",
            "asistente conserva continuidad segura entre temas relacionados"
          )
      }
    ]
  end

  defp bounded_seed_text(prefix, repeated_text) do
    repeated = String.duplicate("#{repeated_text}. ", 18)

    (prefix <> " " <> repeated)
    |> String.slice(0, 1_450)
  end

  defp safe_attempt_id(%Attempt{id: id}), do: id
  defp safe_attempt_id(_attempt), do: nil

  defp safe_integer(value) when is_integer(value), do: value
  defp safe_integer(_value), do: 0

  defp safe_error_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp safe_error_type(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_type(_reason), do: "unknown"

  defp helpful_fallback_status("fallback"), do: "manual_review"
  defp helpful_fallback_status(_prompt_family), do: "not_applicable"

  defp plain_text_status(content) do
    if markdown_like?(content), do: "fail", else: "pass"
  end

  defp markdown_like?(content) do
    String.contains?(content, ["**", "`", "###", "```"]) or
      Regex.match?(~r/(^|\n)\s*(?:[-*]|\d+\.)\s+/u, content)
  end
end
