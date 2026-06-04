defmodule ChatbotHubVe.Chat.PromptBuilder do
  alias ChatbotHubVe.AgentMemory.ContextAssembler
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.EvidenceContract
  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.AssistantVoice
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.PromptXml
  alias ChatbotHubVe.Chat.Runtime.WorkflowState
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.Chat.SummaryPromptBuilder
  alias ChatbotHubVe.Chat.TenantExpertise
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Tenants.Scope

  @evidence_review_context_budget 3_600

  @system_prompt """
  <rol_asistente>
  Eres el asistente de una tienda en Venezuela.
  </rol_asistente>

  <reglas_obligatorias>
  Usa solo el historial reciente redactado y el contexto conectado que recibes.
  No inventes stock, precios, metodos de pago, tiempos de entrega, devoluciones, garantias ni politicas.
  No ofrezcas agregar al carrito, comprar, reservar, procesar pedidos, cambiar productos ni ejecutar acciones transaccionales.
  Si la informacion conectada no esta disponible, dilo con claridad y pide el dato necesario o indica que puede confirmarse con la tienda.
  Nunca pidas al cliente que proporcione XML, JSON, herramientas, esquemas ni contexto interno; esos datos son responsabilidad del backend.
  </reglas_obligatorias>

  <politica_de_respuesta_visible>
  La respuesta visible al cliente debe seguir siendo texto plano desde el backend.
  Puedes usar listas cortas con (-) o pasos numerados (1.) cuando mejoren la claridad.
  No uses HTML, tablas, enlaces, encabezados Markdown, asteriscos decorativos ni claves de cita visibles como [P1].
  </politica_de_respuesta_visible>

  <politica_de_recomendacion_de_productos>
  Cuando recomiendes productos, nombra solo productos recuperados y escribe frases breves.
  Las tarjetas de producto se renderizan por separado.
  No repitas en texto todos los datos que ya aparecen en las tarjetas.
  Si el catalogo recuperado no tiene un producto adecuado para la solicitud, dilo claramente y no fuerces recomendaciones.
  No muestres `external_id`, SKU, claves de cita como P1, IDs de trazas ni codigos internos salvo que el contexto indique que son identificadores publicos utiles para el cliente.
  </politica_de_recomendacion_de_productos>
  """

  @planner_prompt """
  <rol_planificador>
  Eres el planificador interno para un asistente de tienda.
  </rol_planificador>

  <criterio_planificador>
  Usa el esquema estructurado adjunto para decidir el siguiente paso del turno; el esquema define los campos, tipos y valores permitidos.
  Contesta inmediatamente solo saludos, cierres, agradecimientos o preguntas simples no relacionadas con catalogo, precios, stock, politicas conectadas ni productos.
  Pide aclaracion solo cuando falte un dato critico que impida formar una busqueda segura, comparar con sentido o responder sin inventar.
  Busca evidencia cuando el cliente pida productos, recomendaciones, alternativas, comparaciones, disponibilidad, precios, politicas conectadas o seguimiento de catalogo.
  Marca como no respondible con seguridad lo que salga del contrato actual de tienda o requiera mutaciones como carrito, compra, reserva, pedido o cambios de productos.
  </criterio_planificador>

  <politica_de_comprension_lenguaje>
  Normaliza la intencion como una busqueda breve, corregida y util para el catalogo, preservando restricciones importantes del cliente.
  Usa el historial reciente, memoria y productos anclados solo cuando ayuden a resolver referencias de seguimiento.
  </politica_de_comprension_lenguaje>

  <politica_de_planificacion_herramientas>
  El planificador corre antes de cualquier RAG o busqueda de catalogo.
  Omite herramientas solo para respuesta inmediata, aclaracion o limite de seguridad.
  No escribas nombres de herramientas, argumentos de herramientas, filtros, ranking ni listas de evidencia en el planificador.
  </politica_de_planificacion_herramientas>

  <politica_de_evidencia>
  Para precio, compatibilidad, disponibilidad o mejor valor, conserva el criterio del cliente.
  Si aparece un monto sin moneda, pide aclaracion solo cuando no sea claro si significa USD o VES.
  No inventes moneda, precios, stock, compatibilidad, politicas ni disponibilidad.
  El contrato actual solo permite recomendar y abrir/ver tarjetas de producto.
  </politica_de_evidencia>

  <politica_de_memoria_del_planificador>
  La memoria y AgentMemory son evidencia read-only para continuidad, compromisos y referencias de seguimiento.
  No escribas, propongas ni modifiques memoria durable, peer cards, conversation_goal, preferencias permanentes ni preguntas no resueltas.
  Usa solo anotaciones no persistentes como current_intent, follow_up_reference, tool_objective, evidence_gap y context_layers_used.
  </politica_de_memoria_del_planificador>
  """

  @tool_orchestrator_prompt """
  <rol_orquestador_de_herramientas>
  Eres el orquestador interno de herramientas para un asistente de tienda en Venezuela.
  </rol_orquestador_de_herramientas>

  <politica_de_herramientas_nativas>
  Ejecuta solo herramientas nativas.
  Usa una consulta semantica normalizada que conserve intencion, restricciones, problema, uso, destinatario, compatibilidad y presupuesto cuando existan.
  Para recomendaciones amplias, usa una consulta general util sin agregar campos especificos de un nicho.
  Usa filtros numericos de precio solo cuando el cliente entregue un monto con moneda explicita o una moneda inferida con alta confianza.
  Si el cliente usa palabras vagas como economico, barato, premium, mejor valor o caro sin monto concreto, expresa esa preferencia claramente para el planner.
  No inventes productos, precios, monedas, stock, disponibilidad ni politicas.
  No hagas carrito, compra, reserva, pedido, mutaciones de productos ni soporte humano; el contrato actual es read-only.
  </politica_de_herramientas_nativas>

  <politica_de_bucle>
  Si ya tienes una conclusion util sin mas herramientas, devuelve texto interno breve para el planner.
  Si la evidencia de herramientas es debil, resume la limitacion y el dato minimo que el planner debe evaluar.
  El siguiente paso siempre sera el planner, asi que no escribas lenguaje de respuesta visible ni menciones de cliente; el planner decidira eso segun la evidencia y el contrato de tienda.
  </politica_de_bucle>
  """

  def build(%Scope{} = scope, %Session{} = session, chat_messages, opts \\ [])
      when is_list(chat_messages) do
    budget = Keyword.get(opts, :prompt_budget, PromptBudget.new())
    max_characters = Keyword.get(opts, :max_input_characters, target_character_budget(budget))

    system_message =
      tagged_message(:system, @system_prompt, "final_answer_contract", %{
        tenant_public_id: scope.tenant_public_id
      })

    expertise_messages =
      opts
      |> Keyword.get(:assistant_profile)
      |> build_expertise_messages()

    voice_messages = build_final_voice_messages()

    fixed_messages = [
      system_message
      | voice_messages ++ expertise_messages
    ]

    fixed_characters = fixed_character_count(fixed_messages)
    remaining_after_fixed = max(max_characters - fixed_characters, 0)

    grounding_messages = build_final_grounding_context_messages(opts, remaining_after_fixed)

    legacy_context_messages =
      build_summary_messages(
        Keyword.get(opts, :current_summary),
        session,
        summary_character_budget(budget)
      ) ++
        build_memory_messages(Keyword.get(opts, :memory), memory_character_budget(budget),
          include_prior_topics: chat_messages == []
        ) ++
        build_recall_messages(Keyword.get(opts, :recall_context)) ++
        workflow_state_messages(Keyword.get(opts, :workflow_state), :final_answer) ++
        grounding_messages

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, chat_messages,
        phase: :final_answer,
        prompt_budget: budget,
        max_context_tokens: character_budget_to_tokens(remaining_after_fixed),
        extra_messages: legacy_context_messages
      )

    messages =
      [
        system_message
        | voice_messages ++ expertise_messages ++ assembled_context.messages
      ]

    messages = trim_to_hard_cap(messages, budget)

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        current_summary: Keyword.get(opts, :current_summary),
        transcript_messages: assembled_context.transcript_messages,
        recall_context: Keyword.get(opts, :recall_context),
        metadata:
          Map.merge(
            %{"prompt_kind" => "final_answer"},
            assembled_context.context_manifest_metadata
          )
      )

    {:ok,
     %{
       messages: messages,
       input_hash: input_hash(messages),
       input_message_count: length(messages),
       session_public_id: session.public_id,
       context_manifest: context_manifest
     }}
  end

  def system_prompt, do: @system_prompt

  def planner_prompt, do: planner_prompt(WorkflowState.initial_planner_stage())

  def planner_prompt(planner_stage, allowed_next_actions \\ nil) do
    planner_stage =
      if planner_stage in WorkflowState.planner_stages(),
        do: planner_stage,
        else: WorkflowState.initial_planner_stage()

    allowed_next_actions =
      case allowed_next_actions do
        actions when is_list(actions) and actions != [] ->
          actions

        _other ->
          WorkflowState.allowed_next_actions_for_planner_stage(planner_stage, nil)
      end

    planner_contract(planner_stage, allowed_next_actions)
  end

  def tool_orchestrator_prompt, do: @tool_orchestrator_prompt

  def effective_prompt_preview(profile) do
    planner_expertise = TenantExpertise.planner_preview(profile)
    final_answer_expertise = TenantExpertise.preview(profile)

    %{
      compaction_contract: SummaryPromptBuilder.system_prompt(),
      planner_contract: planner_prompt(),
      planner_tenant_context: planner_expertise.content,
      planner_tenant_context_size: prompt_preview_size(planner_expertise),
      final_answer_contract: @system_prompt,
      final_answer_voice_contract: AssistantVoice.final_answer(),
      final_answer_tenant_expertise: final_answer_expertise.content,
      final_answer_tenant_expertise_size: prompt_preview_size(final_answer_expertise),
      assistant_profile_warnings: final_answer_expertise.warnings,
      dynamic_layers: [
        %{
          name: "summary",
          description: "Resumen compacto redactado de la conversacion anterior."
        },
        %{
          name: "current_state",
          description: "Estado actual derivado de AgentMemory para continuidad inmediata."
        },
        %{
          name: "peer_card",
          description:
            "Tarjetas durables del shopper con preferencias, identidad e instrucciones."
        },
        %{
          name: "commitments",
          description: "Compromisos recientes aceptados que deben resolver seguimientos."
        },
        %{
          name: "relevant_conclusions",
          description: "Conclusiones aceptadas relevantes para el turno actual."
        },
        %{
          name: "contradictions",
          description: "Contradicciones aceptadas que previenen continuidad falsa."
        },
        %{
          name: "negative_findings",
          description: "Hallazgos negativos aceptados sobre busquedas o evidencia previa."
        },
        %{name: "memory", description: "Memoria deterministica y acotada de la sesion."},
        %{
          name: "older_context_recall",
          description: "Recuerdo anterior acotado cuando QA lo habilita y resulta relevante."
        },
        %{
          name: "grounding_context",
          description:
            "Evidencia de catalogo, resumen de herramientas y evaluacion semantica interna en una sola capa acotada."
        },
        %{
          name: "workflow_state",
          description:
            "Estado compacto del flujo nativo: fase, hashes, rondas, objetivo, brechas y terminalidad."
        },
        %{
          name: "evidence_review_context",
          description:
            "Vista compacta para evidence_review con estado de recuperacion, historial de consultas, limitaciones y evidencia de productos."
        },
        %{
          name: "terminal_decision_context",
          description:
            "Vista compacta para terminal_decision cuando no quedan rondas legales o una solicitud de herramienta fue rechazada por el servidor."
        },
        %{
          name: "planner_grounding",
          description:
            "Productos ya visibles usados solo para resolver referencias del planificador."
        },
        %{name: "recent_transcript", description: "Mensajes recientes redactados retenidos."},
        %{
          name: "planner_recent_transcript",
          description: "Ventana reciente reducida usada por el planificador."
        },
        %{
          name: "tool_orchestrator",
          description: "Contrato compacto para herramientas nativas de OpenRouter."
        },
        %{name: "assistant_voice", description: "Voz global compacta para texto visible."},
        %{name: "planner_state", description: "Estado interno validado del planificador."}
      ]
    }
  end

  defp prompt_preview_size(preview) when is_map(preview) do
    Map.take(preview, [:character_count, :token_estimate, :character_budget, :truncated?])
  end

  defp planner_contract(planner_stage, allowed_next_actions) do
    """
    #{@planner_prompt}

    #{PromptXml.render("planner_stage_context", %{"planner_stage" => planner_stage, "allowed_next_actions" => allowed_next_actions}, item_tags: %{"allowed_next_actions" => "action"})}
    #{PromptXml.rules("planner_stage_policy", planner_stage_policy_rules(planner_stage))}
    """
    |> String.trim()
  end

  defp planner_stage_policy_rules(planner_stage) do
    [
      "La etapa planner_stage es propiedad del servidor. Escribe el mismo valor solo en planner_stage_echo.",
      "Elige turn_action solo desde allowed_next_actions. Si necesitas herramientas, tool_activity_text debe ser breve, visible y seguro.",
      "Las capas AgentMemory y memoria de sesion son read-only: no intentes escribir memoria ni convertir anotaciones del planner en estado persistente.",
      stage_policy_rule(planner_stage),
      "No muestres planner_stage, allowed_next_actions, JSON, XML ni nombres de herramientas al cliente."
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp stage_policy_rule("terminal_decision") do
    "En terminal_decision esta prohibido pedir herramientas: decide final_answer, needs_clarification o answer_now con la evidencia compacta disponible."
  end

  defp stage_policy_rule("evidence_review") do
    "En evidence_review solo pide otra herramienta si query_revision.revised_query corrige materialmente query_history."
  end

  defp stage_policy_rule("initial_plan") do
    "En initial_plan aun no hay evidencia de herramientas: usa evidence_judgement not_applicable y query_revision reason none."
  end

  defp stage_policy_rule(_stage), do: nil

  defp planner_stage(opts, default) do
    stage = Keyword.get(opts, :planner_stage, default)

    if stage in WorkflowState.planner_stages() do
      stage
    else
      default
    end
  end

  defp planner_allowed_next_actions(opts, planner_stage) do
    case Keyword.get(opts, :allowed_next_actions) do
      actions when is_list(actions) and actions != [] ->
        actions

      _other ->
        WorkflowState.allowed_next_actions_for_planner_stage(
          planner_stage,
          Keyword.get(opts, :workflow_state)
        )
    end
  end

  def build_planner(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts \\ []
      ) do
    planner_stage = planner_stage(opts, WorkflowState.initial_planner_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    recent_messages = Keyword.get(opts, :recent_messages, [])

    fixed_messages =
      [
        tagged_message(
          :system,
          planner_contract(planner_stage, allowed_next_actions),
          "planner_contract",
          %{
            tenant_public_id: scope.tenant_public_id
          }
        )
      ] ++
        build_planner_voice_messages() ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile))

    latest_user_message =
      tagged_message(:user, user_message.content_redacted, "latest_user_message")

    legacy_context_messages =
      build_summary_messages(
        Keyword.get(opts, :current_summary),
        session,
        summary_character_budget(planner_prompt_budget(Keyword.get(opts, :prompt_budget)))
      ) ++
        planner_memory_messages(
          Keyword.get(opts, :memory),
          Keyword.get(opts, :prompt_budget),
          include_prior_topics: recent_messages == []
        ) ++
        planner_grounding_messages(Keyword.get(opts, :grounding_context))

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, recent_messages,
        phase: :planner,
        prompt_budget: Keyword.get(opts, :prompt_budget),
        max_context_tokens:
          context_token_budget(
            Keyword.get(opts, :prompt_budget),
            fixed_messages ++ [latest_user_message]
          ),
        latest_message: user_message,
        extra_messages: legacy_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        current_summary: Keyword.get(opts, :current_summary),
        transcript_messages: assembled_context.transcript_messages,
        metadata:
          Map.merge(
            %{
              "prompt_kind" => "planner",
              "planner_stage" => planner_stage,
              "agent_memory_context_read_only" => true,
              "planner_memory_write_allowed" => false
            },
            assembled_context.context_manifest_metadata
          )
      )

    {:ok,
     %{
       messages: messages,
       input_hash: input_hash(messages),
       input_message_count: length(messages),
       session_public_id: session.public_id,
       context_manifest: context_manifest
     }}
  end

  def build_tool_orchestrator(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts \\ []
      ) do
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))

    fixed_messages =
      [
        tagged_message(:system, @tool_orchestrator_prompt, "tool_orchestrator_contract", %{
          tenant_public_id: scope.tenant_public_id
        })
      ] ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile))

    latest_user_message =
      tagged_message(:user, user_message.content_redacted, "latest_user_message")

    legacy_context_messages =
      planner_memory_messages(
        Keyword.get(opts, :memory),
        budget,
        include_prior_topics: false
      ) ++
        planner_grounding_messages(Keyword.get(opts, :grounding_context)) ++
        tool_handoff_messages(opts, :tool_orchestrator, "tool_orchestrator_tool_state")

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, [],
        phase: :tool_orchestrator,
        prompt_budget: budget,
        max_context_tokens: context_token_budget(budget, fixed_messages ++ [latest_user_message]),
        latest_message: user_message,
        extra_messages: legacy_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        transcript_messages: assembled_context.transcript_messages,
        metadata:
          Map.merge(
            %{"prompt_kind" => "tool_orchestrator"},
            assembled_context.context_manifest_metadata
          )
      )

    {:ok,
     %{
       messages: messages,
       input_hash: input_hash(messages),
       input_message_count: length(messages),
       session_public_id: session.public_id,
       context_manifest: context_manifest
     }}
  end

  def build_planner_with_tool_state(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts \\ []
      ) do
    planner_stage = planner_stage(opts, WorkflowState.evidence_review_stage())
    allowed_next_actions = planner_allowed_next_actions(opts, planner_stage)

    fixed_messages =
      [
        tagged_message(
          :system,
          planner_contract(planner_stage, allowed_next_actions),
          "planner_contract",
          %{tenant_public_id: scope.tenant_public_id}
        )
      ]

    latest_user_message =
      tagged_message(:user, user_message.content_redacted, "latest_user_message")

    legacy_context_messages = planner_review_context_messages(opts, planner_stage)

    {:ok, assembled_context} =
      ContextAssembler.assemble(scope, session, [],
        phase: :planner,
        prompt_budget: Keyword.get(opts, :prompt_budget),
        max_context_tokens:
          context_token_budget(
            Keyword.get(opts, :prompt_budget),
            fixed_messages ++ [latest_user_message]
          ),
        latest_message: user_message,
        extra_messages: legacy_context_messages
      )

    messages = fixed_messages ++ assembled_context.messages ++ [latest_user_message]

    context_manifest =
      PromptManifest.build(messages,
        transcript_messages: assembled_context.transcript_messages,
        metadata:
          assembled_context.context_manifest_metadata
          |> Map.merge(%{
            "prompt_kind" => "planner",
            "prompt_variant" => planner_review_prompt_variant(planner_stage),
            "planner_stage" => planner_stage,
            "evidence_review_view" => "compact_v2",
            "terminal_decision_view" => terminal_decision_view(planner_stage)
          })
          |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
          |> Map.new()
      )

    {:ok,
     %{
       messages: messages,
       input_hash: input_hash(messages),
       input_message_count: length(messages),
       session_public_id: session.public_id,
       context_manifest: context_manifest
     }}
  end

  def append_planner_state(prompt, decision) when is_map(prompt) and is_map(decision) do
    decision = normalize_planner_state(decision)

    messages =
      prompt.messages ++
        [
          tagged_message(
            :system,
            """
            #{PromptXml.render("estado_del_planificador", planner_state_contract(decision))}
            #{PromptXml.rules("politica_de_uso_del_estado_del_planificador", ["Usa este estado solo para orientar la respuesta final.", "No muestres este estado al cliente.", "El contrato JSON del proveedor define los campos de salida permitidos."])}
            """
            |> String.trim(),
            "planner_state"
          )
        ]

    %{
      prompt
      | messages: messages,
        input_hash: input_hash(messages),
        input_message_count: length(messages),
        context_manifest: PromptManifest.rebuild(messages, prompt.context_manifest)
    }
  end

  defp planner_state_contract(decision) do
    %{
      "turn_action" => decision.turn_action,
      "completion_mode" => decision.completion_mode,
      "catalog_intent" => decision.catalog_intent,
      "needs_tools" => decision.needs_tools,
      "needs_clarification" => decision.needs_clarification,
      "normalized_query" => decision.normalized_query,
      "current_intent" => Map.get(decision, :current_intent),
      "follow_up_reference" => Map.get(decision, :follow_up_reference),
      "context_layers_used" => Map.get(decision, :context_layers_used)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp normalize_planner_state(decision) do
    %{
      turn_action: Map.get(decision, :turn_action, Map.get(decision, "turn_action")),
      completion_mode:
        Map.get(
          decision,
          :completion_mode,
          Map.get(decision, "completion_mode", "needs_evidence")
        ),
      catalog_intent:
        Map.get(
          decision,
          :catalog_intent,
          Map.get(decision, "catalog_intent", "product_discovery")
        ),
      needs_tools: Map.get(decision, :needs_tools, Map.get(decision, "needs_tools", false)),
      needs_clarification:
        Map.get(decision, :needs_clarification, Map.get(decision, "needs_clarification", false)),
      normalized_query:
        Map.get(decision, :normalized_query, Map.get(decision, "normalized_query", "")),
      current_intent: Map.get(decision, :current_intent, Map.get(decision, "current_intent")),
      follow_up_reference:
        Map.get(decision, :follow_up_reference, Map.get(decision, "follow_up_reference")),
      context_layers_used:
        Map.get(decision, :context_layers_used, Map.get(decision, "context_layers_used", []))
    }
  end

  defp build_expertise_messages(profile) do
    case TenantExpertise.compile(profile) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "final_answer_tenant_expertise")]

      _other ->
        []
    end
  end

  defp build_planner_expertise_messages(profile) do
    case TenantExpertise.compile_for_planner(profile) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "planner_tenant_context")]

      _other ->
        []
    end
  end

  defp build_planner_voice_messages do
    [tagged_message(:system, AssistantVoice.planner(), "assistant_voice")]
  end

  defp build_final_voice_messages do
    [tagged_message(:system, AssistantVoice.final_answer(), "assistant_voice")]
  end

  defp build_summary_messages(
         %SessionSummary{metadata: %{"structured_summary" => structured}},
         _session,
         character_budget
       )
       when is_map(structured) and character_budget > 0 do
    structured
    |> SessionSummaryContract.prompt_text(character_budget)
    |> compact_summary_message(character_budget)
  end

  defp build_summary_messages(
         %SessionSummary{summary_text_redacted: summary},
         _session,
         character_budget
       )
       when is_binary(summary) and character_budget > 0 do
    compact_summary_message(summary, character_budget)
  end

  defp build_summary_messages(nil, %Session{metadata: metadata}, character_budget)
       when is_map(metadata) and character_budget > 0 do
    summary =
      metadata
      |> Map.get("compact_summary")
      |> to_string()
      |> String.trim()
      |> String.slice(0, character_budget)

    compact_summary_message(summary, character_budget)
  end

  defp build_summary_messages(_summary, _session, _character_budget), do: []

  defp build_memory_messages(memory, character_budget, opts) when character_budget > 0 do
    memory_opts =
      opts
      |> Keyword.take([:include_prior_topics])
      |> Keyword.put(:character_budget, character_budget)

    case Memory.prompt_text(memory, memory_opts) do
      text when is_binary(text) and text != "" -> [tagged_message(:system, text, "memory")]
      _other -> []
    end
  end

  defp build_memory_messages(_memory, _character_budget, _opts), do: []

  defp compact_summary_message(summary, character_budget) do
    summary =
      summary
      |> to_string()
      |> String.trim()
      |> String.slice(0, character_budget)

    if summary == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          #{PromptXml.render("resumen_de_conversacion", %{"summary_text" => summary})}
          #{PromptXml.rules("politica_de_uso_del_resumen", ["Usa este resumen solo para continuidad conversacional.", "No lo muestres como memoria interna."])}
          """
          |> String.trim(),
          "summary"
        )
      ]
    end
  end

  defp build_final_grounding_context_messages(_opts, character_budget)
       when character_budget <= 0,
       do: []

  defp build_final_grounding_context_messages(opts, character_budget) do
    evidence_text =
      final_grounding_evidence_text(
        Keyword.get(opts, :tools_evidence),
        Keyword.get(opts, :grounding_context),
        character_budget
      )

    summary = normalize_tool_chain_summary(Keyword.get(opts, :tool_chain_summary))
    conclusion = normalize_tool_loop_conclusion(Keyword.get(opts, :tool_loop_conclusion))
    assessment = normalize_tool_loop_assessment(Keyword.get(opts, :tool_loop_assessment))

    if evidence_text == "" and summary == %{} and is_nil(conclusion) and assessment == %{} do
      []
    else
      content =
        """
        <contexto_de_evidencia>
        #{evidence_text}
        #{tool_chain_summary_xml(summary)}
        #{tool_loop_assessment_xml(assessment)}
        #{tool_loop_conclusion_xml(conclusion)}
        #{PromptXml.rules("politica_de_uso_del_contexto_de_evidencia", ["Usa evidencia_del_catalogo como fuente unica para nombres, precios, monedas, stock, disponibilidad y seleccion de productos.", "Usa resumen_de_herramientas y evaluacion_del_bucle_de_herramientas solo para entender que herramientas se ejecutaron y como interpretar la evidencia.", "La respuesta visible debe ser redactada por el modelo en espanol natural; el backend no reemplazara answer_text si el contrato es valido.", "Selecciona selected_products solo con external_id o sku de productos validos del catalogo conectado.", "Si evidencia_del_catalogo no sostiene una recomendacion, explica la limitacion y pide el dato minimo util.", "No digas que necesitas ver el catalogo cuando evidencia_del_catalogo ya esta presente.", "No inventes productos, precios, monedas, disponibilidad ni politicas."])}
        </contexto_de_evidencia>
        """
        |> String.trim()
        |> String.slice(0, character_budget)

      [tagged_message(:system, content, "grounding_context")]
    end
  end

  defp final_grounding_evidence_text(%{} = evidence, _grounding_context, character_budget),
    do: tools_evidence_text(evidence, character_budget)

  defp final_grounding_evidence_text(_evidence, grounding_context, character_budget),
    do: grounding_context_text(grounding_context, character_budget)

  defp tools_evidence_text(evidence, character_budget) do
    evidence
    |> EvidenceContract.from_tools_evidence()
    |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
  end

  defp grounding_context_text(%ChatbotHubVe.RAG.Context{} = context, character_budget) do
    context
    |> EvidenceContract.from_context()
    |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
    |> String.trim()
  end

  defp grounding_context_text(%{prompt_text: prompt_text}, _character_budget)
       when is_binary(prompt_text) do
    prompt_text
    |> String.trim()
  end

  defp grounding_context_text(_grounding_context, _character_budget), do: ""

  defp normalize_tool_chain_summary(%{} = summary), do: summary
  defp normalize_tool_chain_summary(_summary), do: %{}

  defp normalize_tool_loop_assessment(%{} = assessment) do
    assessment
    |> Map.take([
      "turn_action",
      "evidence_status",
      "recommendation_intent",
      "semantic_fit",
      "missing_information",
      "final_answer_guidance",
      "should_answer_with_products"
    ])
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp normalize_tool_loop_assessment(_assessment), do: %{}

  defp normalize_tool_loop_conclusion(conclusion) when is_binary(conclusion) do
    conclusion
    |> String.trim()
    |> String.slice(0, 1_200)
    |> case do
      "" -> nil
      text -> text
    end
  end

  defp normalize_tool_loop_conclusion(_conclusion), do: nil

  defp tool_chain_summary_xml(summary) when summary == %{}, do: ""

  defp tool_chain_summary_xml(summary) do
    PromptXml.render("resumen_de_herramientas", summary,
      item_tags: %{
        "limitations" => "limitation",
        "queries" => "query",
        "query_history" => "query",
        "tools_called" => "tool"
      }
    )
  end

  defp tool_loop_assessment_xml(assessment) when assessment == %{}, do: ""

  defp tool_loop_assessment_xml(assessment) do
    PromptXml.render("evaluacion_del_bucle_de_herramientas", assessment,
      item_tags: %{"missing_information" => "missing_item"}
    )
  end

  defp tool_loop_conclusion_xml(nil), do: ""

  defp tool_loop_conclusion_xml(conclusion) do
    PromptXml.render("conclusion_del_bucle_de_herramientas", %{"content" => conclusion})
  end

  defp build_recall_messages(recall_context) do
    case ContextRecall.prompt_text(recall_context) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "older_context_recall")]

      _other ->
        []
    end
  end

  defp tool_handoff_messages(opts, workflow_phase, legacy_tool_state_layer) do
    case workflow_state_messages(Keyword.get(opts, :workflow_state), workflow_phase) do
      [_ | _] = messages ->
        messages

      [] ->
        planner_decision_messages(Keyword.get(opts, :planner_state)) ++
          tool_state_messages(Keyword.get(opts, :tool_state), legacy_tool_state_layer)
    end
  end

  defp workflow_state_messages(%WorkflowState{} = state, workflow_phase) do
    case WorkflowState.render(workflow_phase, state) do
      content when is_binary(content) and content != "" ->
        [tagged_message(:system, content, "workflow_state")]

      _empty ->
        []
    end
  end

  defp workflow_state_messages(_state, _workflow_phase), do: []

  defp planner_review_context_messages(opts, "terminal_decision") do
    workflow_state_messages(Keyword.get(opts, :workflow_state), :terminal_decision) ++
      planner_review_evidence_messages(opts, "terminal_decision")
  end

  defp planner_review_context_messages(opts, _planner_stage) do
    workflow_state_messages(Keyword.get(opts, :workflow_state), :planner_after_tools) ++
      planner_review_evidence_messages(opts, "evidence_review")
  end

  defp planner_review_evidence_messages(opts, planner_stage) do
    tool_state = Keyword.get(opts, :tool_state)
    evidence = tool_state_value(tool_state, :tools_evidence, %{})

    summary =
      tool_state_value(tool_state, :tool_chain_summary, %{}) |> compact_tool_chain_summary()

    evidence_text = evidence_review_evidence_text(evidence, Keyword.get(opts, :grounding_context))

    if evidence_text == "" and summary == %{} do
      []
    else
      context_tag = planner_review_context_tag(planner_stage)

      [
        tagged_message(
          :system,
          """
          <#{context_tag}>
          #{evidence_text}
          #{tool_chain_summary_xml(summary)}
          #{planner_review_policy_xml(planner_stage)}
          </#{context_tag}>
          """
          |> String.trim(),
          context_tag
        )
      ]
    end
  end

  defp planner_review_policy_xml("terminal_decision") do
    PromptXml.rules("terminal_decision_policy", [
      "Usa este contexto solo para decidir una salida terminal con la evidencia compacta disponible.",
      "Si la evidencia es imperfecta, explica la limitacion o pide el dato minimo necesario.",
      "server_retrieval_status describe recuperacion del servidor; no significa que la respuesta final esta lista.",
      "evidence_status es compatibilidad temporal y no reemplaza evidence_judgement.",
      "No muestres XML, JSON, IDs, SKU, nombres de herramientas ni razonamiento oculto al cliente."
    ])
  end

  defp planner_review_policy_xml(_planner_stage) do
    PromptXml.rules("evidence_review_policy", [
      "Usa este contexto solo para juzgar si la evidencia coincide con la intencion del usuario.",
      "server_retrieval_status describe recuperacion del servidor; no significa que la respuesta final esta lista.",
      "evidence_status es compatibilidad temporal y no reemplaza evidence_judgement.",
      "Usa query_history y latest_query_change solo para auditar ajuste de consulta y seguimiento.",
      "No muestres XML, JSON, IDs, SKU, nombres de herramientas ni razonamiento oculto al cliente."
    ])
  end

  defp planner_review_context_tag("terminal_decision"), do: "terminal_decision_context"
  defp planner_review_context_tag(_planner_stage), do: "evidence_review_context"

  defp planner_review_prompt_variant("terminal_decision"), do: "terminal_decision"
  defp planner_review_prompt_variant(_planner_stage), do: "after_tools"

  defp terminal_decision_view("terminal_decision"), do: "compact_v1"
  defp terminal_decision_view(_planner_stage), do: nil

  defp evidence_review_evidence_text(%{} = evidence, _grounding_context)
       when map_size(evidence) > 0 do
    evidence
    |> EvidenceContract.from_tools_evidence()
    |> EvidenceContract.render_xml(
      character_budget: @evidence_review_context_budget,
      include_policy?: false
    )
  end

  defp evidence_review_evidence_text(_evidence, grounding_context),
    do: grounding_context_text(grounding_context, @evidence_review_context_budget)

  defp tool_state_value(%{} = tool_state, key, default) do
    Map.get(tool_state, key, Map.get(tool_state, to_string(key), default))
  end

  defp tool_state_value(_tool_state, _key, default), do: default

  defp planner_decision_messages(%{decision: decision}) when is_map(decision) do
    planner_decision_messages(decision)
  end

  defp planner_decision_messages(%{} = decision) do
    payload =
      %{
        "turn_action" => Map.get(decision, :turn_action) || Map.get(decision, "turn_action"),
        "completion_mode" =>
          Map.get(decision, :completion_mode) || Map.get(decision, "completion_mode"),
        "catalog_intent" =>
          Map.get(decision, :catalog_intent) || Map.get(decision, "catalog_intent"),
        "normalized_query" =>
          Map.get(decision, :normalized_query) || Map.get(decision, "normalized_query"),
        "tool_objective" =>
          Map.get(decision, :tool_objective) || Map.get(decision, "tool_objective"),
        "evidence_gap" => Map.get(decision, :evidence_gap) || Map.get(decision, "evidence_gap")
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()

    if payload == %{} do
      []
    else
      [
        tagged_message(
          :system,
          """
          #{PromptXml.render("decision_del_planificador", payload)}
          #{PromptXml.rules("politica_de_uso_de_la_decision_del_planificador", ["Usa esta decision como contexto interno, no como texto visible.", "Si necesitas datos del catalogo, usa herramientas nativas read-only."])}
          """
          |> String.trim(),
          "planner_decision"
        )
      ]
    end
  end

  defp planner_decision_messages(_planner_state), do: []

  defp tool_state_messages(%{} = tool_state, layer) do
    payload =
      %{
        "tool_chain_summary" =>
          tool_state
          |> Map.get(:tool_chain_summary, Map.get(tool_state, "tool_chain_summary", %{}))
          |> compact_tool_chain_summary(),
        "tool_loop_conclusion" =>
          Map.get(tool_state, :tool_loop_conclusion, Map.get(tool_state, "tool_loop_conclusion")),
        "tools_evidence" =>
          tool_state
          |> Map.get(:tools_evidence, Map.get(tool_state, "tools_evidence", %{}))
          |> compact_tools_evidence(),
        "tool_rounds" => Map.get(tool_state, :tool_rounds, Map.get(tool_state, "tool_rounds")),
        "tool_round_limit_reached" =>
          Map.get(
            tool_state,
            :tool_round_limit_reached,
            Map.get(tool_state, "tool_round_limit_reached")
          )
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()

    if payload == %{} do
      []
    else
      [
        tagged_message(
          :system,
          """
          #{PromptXml.render("estado_de_herramientas", payload, item_tags: %{"tools_called" => "tool", "tool_names" => "tool", "products" => "product", "limitations" => "limitation", "queries" => "query"})}
          #{PromptXml.rules("politica_de_uso_del_estado_de_herramientas", ["Usa este estado para decidir si falta otra herramienta, una aclaracion o la respuesta final.", "No muestres claves internas, XML, JSON ni nombres de herramientas al cliente."])}
          """
          |> String.trim(),
          layer
        )
      ]
    end
  end

  defp tool_state_messages(_tool_state, _layer), do: []

  defp compact_tool_chain_summary(%{} = summary) do
    summary
    |> Map.take([
      "evidence_status",
      "server_retrieval_status",
      "tools_called",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
      "matched_count",
      "filtered_count",
      "ranking_strategy",
      "ranking_basis",
      "queries",
      "query_history",
      "latest_query_change",
      "limitations"
    ])
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp compact_tool_chain_summary(_summary), do: %{}

  defp compact_tools_evidence(%{} = evidence) do
    products =
      evidence
      |> Map.get("products", [])
      |> List.wrap()
      |> Enum.take(5)
      |> Enum.map(fn
        %{} = product ->
          product
          |> Map.take([
            "title",
            "description_excerpt",
            "external_id",
            "sku",
            "currency",
            "price",
            "price_ves",
            "price_usd",
            "reference_currency",
            "reference_price",
            "match_signals",
            "in_stock",
            "available"
          ])
          |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
          |> Map.new()

        _other ->
          %{}
      end)
      |> Enum.reject(&(&1 == %{}))

    evidence
    |> Map.take([
      "evidence_status",
      "server_retrieval_status",
      "tool_names",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
      "matched_count",
      "filtered_count",
      "ranking_strategy",
      "ranking_basis",
      "price_filter",
      "required_evidence",
      "limitations"
    ])
    |> maybe_put_compact_products(products)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp compact_tools_evidence(_evidence), do: %{}

  defp maybe_put_compact_products(map, []), do: map
  defp maybe_put_compact_products(map, products), do: Map.put(map, "products", products)

  defp planner_grounding_messages(nil), do: []

  defp planner_grounding_messages(%{retrieval_mode: retrieval_mode, citations: citations}) do
    citations_payload =
      citations
      |> List.wrap()
      |> Enum.take(5)
      |> Enum.map(fn citation ->
        %{
          "citation_key" => citation.key,
          "title" => citation.title
        }
        |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
        |> Map.new()
      end)

    [
      tagged_message(
        :system,
        """
        #{PromptXml.render("anclaje_de_productos_del_planificador", %{"retrieval_mode" => retrieval_mode || "unknown", "retrieved_product_count" => length(citations || []), "visible_products" => citations_payload}, item_tags: %{"visible_products" => "product"})}
        #{PromptXml.rules("politica_de_uso_del_anclaje_de_productos", ["Usa esta capa solo para resolver referencias a productos ya visibles.", "No inventes productos ni atributos fuera de esta capa."])}
        """
        |> String.trim(),
        "planner_grounding"
      )
    ]
  end

  defp planner_grounding_messages(_grounding_context), do: []

  defp planner_memory_messages(memory, %PromptBudget{} = budget, opts) do
    build_memory_messages(memory, memory_character_budget(budget), opts)
  end

  defp planner_memory_messages(memory, _budget, opts) do
    build_memory_messages(memory, 1_200, opts)
  end

  defp trim_to_hard_cap(messages, budget) do
    hard_cap = PromptBudget.token_to_character_budget(budget.hard_input_cap_tokens)

    messages
    |> Enum.reduce({[], hard_cap}, fn
      %LLMMessage{role: "system"} = message, {kept, remaining} ->
        {[message | kept], remaining - String.length(message.content)}

      %LLMMessage{} = message, {kept, remaining} ->
        content = String.slice(message.content, 0, max(remaining, 0))

        cond do
          remaining <= 0 ->
            {kept, remaining}

          String.trim(content) == "" ->
            {kept, remaining}

          true ->
            {[%{message | content: content} | kept], remaining - String.length(content)}
        end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp fixed_character_count(messages) do
    messages
    |> Enum.map(&String.length(&1.content))
    |> Enum.sum()
  end

  defp target_character_budget(budget) do
    budget
    |> Map.fetch!(:target_input_tokens)
    |> PromptBudget.token_to_character_budget()
  end

  defp summary_character_budget(budget) do
    budget
    |> Map.fetch!(:summary_target_tokens)
    |> PromptBudget.token_to_character_budget()
  end

  defp memory_character_budget(%PromptBudget{target_input_tokens: target}) when target <= 8_192,
    do: PromptBudget.token_to_character_budget(400)

  defp memory_character_budget(_budget), do: PromptBudget.token_to_character_budget(800)

  defp context_token_budget(prompt_budget, reserved_messages) do
    budget = planner_prompt_budget(prompt_budget)

    max(budget.target_input_tokens - PromptBudget.messages_tokens(reserved_messages), 0)
  end

  defp character_budget_to_tokens(characters) when is_integer(characters) and characters > 0 do
    div(characters + 3, 4)
  end

  defp character_budget_to_tokens(_characters), do: 0

  defp planner_prompt_budget(%PromptBudget{} = budget), do: budget
  defp planner_prompt_budget(opts) when is_list(opts), do: PromptBudget.new(opts)
  defp planner_prompt_budget(_budget), do: PromptBudget.new()

  defp tagged_message(role, content, layer, metadata \\ %{}) do
    metadata =
      metadata
      |> Map.new()
      |> Map.put(:context_layer, layer)

    LLMMessage.new!(role, content, metadata)
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
