defmodule ChatbotHubVe.Operations.AssistantEvaluation do
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.RAG.Embeddings.Health
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.AssistantProfile
  alias ChatbotHubVe.Widget

  @default_models [
    "cerebras/gpt-oss-120b"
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
      id: "niche_planned",
      workflow_contract: "planned_answer",
      assistant_profile: :tenant
    },
    %{
      id: "niche_planned_tool",
      workflow_contract: "planned_tool_answer",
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

  def dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, prepared} <- prepare(tenant_public_id, origin, opts) do
      {:ok, public_summary(prepared)}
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
               "evaluation_case_id" => evaluation_case.id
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

  defp public_summary(prepared) do
    max_requests = max_provider_requests(prepared.cases)

    %{
      dry_run: true,
      tenant_public_id: prepared.tenant_public_id,
      origin: prepared.origin,
      planned_cases: length(prepared.cases),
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

  defp maybe_put_rag_opts(attrs, opts) do
    case Keyword.fetch(opts, :rag_opts) do
      {:ok, rag_opts} -> Keyword.put(attrs, :rag_opts, rag_opts)
      :error -> attrs
    end
  end

  defp run_case_turns(prepared, session, evaluation_case, attrs) do
    evaluation_case.turns
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {prompt, index}, {:ok, results} ->
      maybe_throttle(prepared, index)

      case Chat.respond_to_user_message(prepared.scope, session.public_id, prompt, attrs) do
        {:ok, result} -> {:cont, {:ok, results ++ [result]}}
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

  defp max_provider_requests_for_mode(%{workflow_contract: "planned_tool_answer"}), do: 3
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

  defp safe_attempt_id(%Attempt{id: id}), do: id
  defp safe_attempt_id(_attempt), do: nil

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
