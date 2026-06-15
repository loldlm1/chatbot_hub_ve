defmodule AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Cases do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @default_models [
    "openrouter/openai/gpt-oss-120b"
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
      id: "planned_tool_answer",
      workflow_contract: "planned_tool_answer",
      assistant_profile: :tenant
    }
  ]

  def default_models, do: @default_models
  def compaction_budget_modes, do: @default_compaction_budget_modes
  def prompt_families, do: @default_prompt_families
  def behavior_modes, do: @default_behavior_modes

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
      total + case_max_provider_requests(evaluation_case)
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
        workflow_contract: "planned_tool_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_tool_answer"}),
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
        workflow_contract: "planned_tool_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_tool_answer"}),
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
        workflow_contract: "planned_tool_answer",
        assistant_profile: :tenant,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: live_turns,
        prompt_count: length(live_turns),
        max_provider_requests:
          max_provider_requests_for_mode(%{workflow_contract: "planned_tool_answer"}),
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

  def safe_compaction_case_plan(evaluation_case) do
    %{
      case_id: evaluation_case.id,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      model: evaluation_case.model,
      planned_chat_sessions: evaluation_case.planned_chat_sessions,
      live_turns: evaluation_case.prompt_count,
      max_provider_requests: evaluation_case.max_provider_requests * evaluation_case.prompt_count,
      max_case_provider_requests: case_max_provider_requests(evaluation_case),
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      session_compaction_min_tokens: evaluation_case.session_compaction_min_tokens,
      session_compaction_max_tokens: evaluation_case.session_compaction_max_tokens,
      hard_input_cap_tokens: evaluation_case.hard_input_cap_tokens
    }
  end

  def safe_context_smoke_case_plan(evaluation_case) do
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

  def safe_corpus_case_plan(evaluation_case) do
    %{
      case_id: evaluation_case.id,
      corpus_id: evaluation_case.corpus_id,
      corpus_track: evaluation_case.corpus_track,
      scenario_id: evaluation_case.scenario_id,
      labels: evaluation_case.labels,
      provenance: evaluation_case.provenance,
      prompt_budget_mode: evaluation_case.prompt_budget_mode,
      model: evaluation_case.model,
      workflow_contract: evaluation_case.workflow_contract,
      expertise_mode: evaluation_case.expertise_mode,
      planned_chat_sessions: evaluation_case.planned_chat_sessions,
      live_turns: evaluation_case.prompt_count,
      max_provider_requests: case_max_provider_requests(evaluation_case),
      force_compaction: Map.get(evaluation_case, :force_compaction, false),
      seed_message_count: evaluation_case.seed_message_count,
      seed_turn_count: evaluation_case.seed_turn_count,
      seed_token_estimate: evaluation_case.seed_token_estimate,
      expectations:
        Map.take(evaluation_case.expectations, [
          "catalog_fit",
          "selected_cards",
          "forbidden_visible_identifiers",
          "price_comparison",
          "compaction",
          "primary_intent"
        ])
    }
  end

  def case_max_provider_requests(%{max_case_provider_requests: max})
      when is_integer(max) and max >= 0,
      do: max

  def case_max_provider_requests(evaluation_case),
    do: evaluation_case.max_provider_requests * evaluation_case.prompt_count

  defp max_provider_requests_for_mode(%{workflow_contract: workflow_contract}),
    do: Workflow.max_provider_requests_per_turn(workflow_contract)

  defp max_provider_requests_for_mode(_behavior_mode),
    do: Workflow.max_provider_requests_per_turn("planned_tool_answer")

  defp prompt_turns(%{turns: turns}) when is_list(turns) and turns != [], do: turns
  defp prompt_turns(%{prompt: prompt}), do: [prompt]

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
end
