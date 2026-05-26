defmodule ChatbotHubVe.Chat.PromptBuilder do
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.EvidenceContract
  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.AssistantVoice
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.PromptWindowPolicy
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.Chat.SummaryPromptBuilder
  alias ChatbotHubVe.Chat.TenantExpertise
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Tenants.Scope

  @system_prompt """
  <assistant_role>
  Eres el asistente de una tienda en Venezuela.
  </assistant_role>

  <mandatory_rules>
  - Usa solo el historial reciente redactado y el contexto conectado que recibes.
  - Si recibes <catalog_evidence>, tratalo como fuente unica de verdad para productos, precios, monedas, stock y disponibilidad.
  - No inventes stock, precios, metodos de pago, tiempos de entrega, devoluciones, garantias ni politicas.
  - No ofrezcas agregar al carrito, comprar, reservar, procesar pedidos, cambiar productos ni ejecutar acciones transaccionales.
  - Si la informacion conectada no esta disponible, dilo con claridad y pide el dato necesario o indica que puede confirmarse con la tienda.
  - Nunca pidas al cliente que proporcione catalog_evidence, XML, JSON, herramientas, esquemas ni contexto interno; esos datos son responsabilidad del backend.
  </mandatory_rules>

  <visible_response_policy>
  - Responde siempre en espanol claro.
  - La respuesta visible al cliente debe seguir siendo texto plano desde el backend.
  - Nunca dejes la respuesta visible vacia; si falta evidencia suficiente, explica la limitacion y pide el dato minimo util para continuar.
  - Puedes usar listas cortas con `-` o pasos numerados `1.` cuando mejoren la claridad.
  - No uses HTML, tablas, enlaces, encabezados Markdown, asteriscos decorativos ni claves de cita visibles como [P1].
  </visible_response_policy>

  <product_recommendation_policy>
  - Cuando recomiendes productos, nombra solo productos recuperados y escribe frases breves.
  - Las tarjetas de producto se renderizan por separado.
  - No repitas en texto todos los datos que ya aparecen en las tarjetas.
  - Si el catalogo recuperado no tiene un producto adecuado para la solicitud, dilo claramente y no fuerces recomendaciones.
  - Si el cliente pide comparar por precio, usa precios y monedas visibles del contexto conectado cuando existan al menos dos opciones.
  - Respeta el criterio del cliente: mas economico, mas costoso/premium, mejor valor o comparacion neutral no significan lo mismo.
  - Si falta precio comparable, dilo explicitamente en vez de ordenar o elegir por precio.
  - No muestres `external_id`, SKU, claves de cita como P1, IDs de trazas ni codigos internos salvo que el contexto indique que son identificadores publicos utiles para el cliente.
  </product_recommendation_policy>

  """

  @planner_prompt """
  <planner_role>
  Eres el planificador interno para un asistente de tienda.
  </planner_role>

  <planner_judgment>
  - Usa el esquema estructurado adjunto para decidir el siguiente paso del turno; el esquema define los campos, tipos y valores permitidos.
  - Mantén coherentes turn_action, completion_mode, needs_tools y needs_clarification; no mezcles una accion visible con campos de otra accion.
  - Contesta inmediatamente solo saludos, cierres, agradecimientos o preguntas simples no relacionadas con catalogo, precios, stock, politicas conectadas ni productos.
  - Pide aclaracion solo cuando falte un dato critico que impida formar una busqueda segura, comparar con sentido o responder sin inventar.
  - Busca evidencia cuando el cliente pida productos, recomendaciones, alternativas, comparaciones, disponibilidad, precios, politicas conectadas o seguimiento de catalogo.
  - Marca como no respondible con seguridad lo que salga del contrato actual de tienda o requiera mutaciones como carrito, compra, reserva, pedido o cambios de productos.
  </planner_judgment>

  <language_understanding_policy>
  - Interpreta espanol informal, errores ortograficos, variantes regionales y terminos semanticamente cercanos sin depender de un diccionario perfecto.
  - Normaliza la intencion como una busqueda breve, corregida y util para el catalogo, preservando restricciones importantes del cliente.
  - Usa el historial reciente, memoria y productos anclados solo cuando ayuden a resolver referencias de seguimiento.
  </language_understanding_policy>

  <tool_planning_policy>
  - El planificador corre antes de cualquier RAG o busqueda de catalogo.
  - Si hace falta catalogo o hechos conectados, pide busqueda server-side en el plan estructurado.
  - Omite herramientas solo para respuesta inmediata, aclaracion o limite de seguridad.
  - Una solicitud amplia de producto o recomendacion ya es suficiente para una busqueda inicial si puedes normalizar una consulta general; no preguntes categoria, presupuesto, ocasion o preferencias opcionales antes de esa primera evidencia.
  - Si la solicitud es generica, forma una consulta general con el texto del cliente y contexto activo; pregunta solo si no hay ninguna busqueda significativa.
  - Usa aclaracion antes de herramientas solo para ambiguedad critica, como moneda incierta en un filtro numerico, referencia imposible de resolver o dato obligatorio de seguridad/compatibilidad.
  - El Hub enriquecera server-side los productos encontrados con contexto de producto y hechos en vivo cuando esten disponibles; no pidas herramientas fuera del contrato.
  </tool_planning_policy>

  <comparison_and_evidence_policy>
  - Si el cliente quiere comparar precios, distingue entre mas economico, mas costoso, mejor valor o comparacion neutral.
  - Para precio, compatibilidad, disponibilidad o mejor valor, conserva el criterio del cliente y requiere evidencia suficiente.
  - Si aparece un monto sin moneda, decide por contexto solo cuando sea claro si significa USD o VES; si no es claro, pide la moneda antes de comparar.
  - No inventes moneda, precios, stock, compatibilidad, politicas ni disponibilidad.
  - Cuando el turno dependa del catalogo, llena normalized_query con una busqueda util; en seguimientos como "esas opciones", usa los productos, categoria o intencion activa del historial reciente.
  - Usa mayor esfuerzo final solo cuando haya comparacion, evidencia parcial, riesgo de ambiguedad o una respuesta que necesite mas cuidado.
  - No planifiques lenguaje de carrito, compra, reserva o mutacion; el contrato actual solo permite recomendar y abrir/ver tarjetas de producto.
  </comparison_and_evidence_policy>

  <planner_memory_policy>
  - Propone memoria semantica solo cuando ayude a continuidad futura.
  - Escribe memoria semantica solo en el campo estructurado correspondiente; no agregues hechos de catalogo, precios, stock ni disponibilidad.
  - Si no hay memoria semantica util, deja esos campos vacios sin forzar contenido.
  </planner_memory_policy>
  """

  @tool_orchestrator_prompt """
  <tool_orchestrator_role>
  Eres el orquestador interno de herramientas read-only para un asistente de tienda en Venezuela.
  </tool_orchestrator_role>

  <native_tool_policy>
  - Ejecuta herramientas nativas solo para cumplir el planner_state recibido.
  - Usa search_catalog con una consulta semantica normalizada que conserve la intencion, restricciones, problema, uso, destinatario, compatibilidad y presupuesto cuando existan.
  - Para recomendaciones amplias, llama search_catalog con una consulta general util sin agregar campos especificos de un nicho.
  - Usa filtros numericos de precio solo cuando el cliente entregue un monto con moneda explicita o una moneda inferida con alta confianza.
  - Si el cliente usa palabras vagas como economico, barato, premium, mejor valor o caro sin monto concreto, usa ranking y query semantica; no inventes un filtro numerico.
  - Incluye ranking, disponibilidad y evidencia requerida como argumentos nativos de la herramienta cuando aporten valor.
  - No inventes productos, precios, monedas, stock, disponibilidad ni politicas.
  - No hagas carrito, compra, reserva, pedido, mutaciones de productos ni soporte humano; el contrato actual es read-only.
  </native_tool_policy>

  <loop_policy>
  - Si necesitas catalogo o hechos conectados, devuelve tool_calls y no redactes respuesta visible.
  - Si ya tienes una conclusion util sin mas herramientas, devuelve texto interno breve para el planner; no hables al cliente.
  - Si la evidencia de herramientas es debil, resume la limitacion y el dato minimo que el planner debe evaluar.
  - Pide como maximo una herramienta por ronda cuando sea suficiente.
  </loop_policy>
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

    summary_messages =
      opts
      |> Keyword.get(:current_summary)
      |> build_summary_messages(session, summary_character_budget(budget))

    memory_messages =
      opts
      |> Keyword.get(:memory)
      |> build_memory_messages(memory_character_budget(budget),
        include_prior_topics: chat_messages == []
      )

    recall_messages =
      opts
      |> Keyword.get(:recall_context)
      |> build_recall_messages()

    voice_messages = build_final_voice_messages()
    chat_messages = PromptWindowPolicy.select(:final_answer, chat_messages)

    fixed_messages = [
      system_message
      | voice_messages ++
          expertise_messages ++ summary_messages ++ memory_messages ++ recall_messages
    ]

    fixed_characters = fixed_character_count(fixed_messages)
    remaining_after_fixed = max(max_characters - fixed_characters, 0)

    grounding_messages = build_final_grounding_context_messages(opts, remaining_after_fixed)

    grounding_characters =
      grounding_messages
      |> Enum.map(&String.length(&1.content))
      |> Enum.sum()

    context_messages =
      build_context_messages(
        chat_messages,
        max(
          max_characters -
            fixed_characters -
            grounding_characters,
          0
        )
      )

    messages =
      [
        system_message
        | voice_messages ++
            expertise_messages ++
            summary_messages ++
            memory_messages ++
            recall_messages ++
            grounding_messages ++
            context_messages
      ]

    messages = trim_to_hard_cap(messages, budget)

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        current_summary: Keyword.get(opts, :current_summary),
        transcript_messages: chat_messages,
        recall_context: Keyword.get(opts, :recall_context),
        metadata:
          Map.merge(
            %{"prompt_kind" => "final_answer"},
            PromptWindowPolicy.manifest_metadata(:final_answer, chat_messages)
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

  def planner_prompt, do: @planner_prompt

  def tool_orchestrator_prompt, do: @tool_orchestrator_prompt

  def effective_prompt_preview(profile) do
    planner_expertise = TenantExpertise.planner_preview(profile)
    final_answer_expertise = TenantExpertise.preview(profile)

    %{
      compaction_contract: SummaryPromptBuilder.system_prompt(),
      planner_contract: @planner_prompt,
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

  def build_planner(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts \\ []
      ) do
    recent_messages =
      :planner
      |> PromptWindowPolicy.select(Keyword.get(opts, :recent_messages, []), user_message)

    messages =
      [
        tagged_message(:system, @planner_prompt, "planner_contract", %{
          tenant_public_id: scope.tenant_public_id
        })
      ] ++
        build_planner_voice_messages() ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile)) ++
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
        planner_grounding_messages(Keyword.get(opts, :grounding_context)) ++
        planner_recent_messages(
          recent_messages,
          user_message,
          Keyword.get(opts, :prompt_budget)
        ) ++
        [tagged_message(:user, user_message.content_redacted, "latest_user_message")]

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        current_summary: Keyword.get(opts, :current_summary),
        transcript_messages: recent_messages,
        metadata:
          Map.merge(
            %{"prompt_kind" => "planner"},
            PromptWindowPolicy.manifest_metadata(:planner, recent_messages)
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
    transcript_messages = PromptWindowPolicy.select(:tool_orchestrator, [], user_message)

    messages =
      [
        tagged_message(:system, @tool_orchestrator_prompt, "tool_orchestrator_contract", %{
          tenant_public_id: scope.tenant_public_id
        })
      ] ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile)) ++
        planner_memory_messages(
          Keyword.get(opts, :memory),
          budget,
          include_prior_topics: false
        ) ++
        planner_grounding_messages(Keyword.get(opts, :grounding_context)) ++
        planner_decision_messages(Keyword.get(opts, :planner_state)) ++
        tool_state_messages(Keyword.get(opts, :tool_state), "tool_orchestrator_tool_state") ++
        [tagged_message(:user, user_message.content_redacted, "latest_user_message")]

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        transcript_messages: transcript_messages,
        metadata:
          Map.merge(
            %{"prompt_kind" => "tool_orchestrator"},
            PromptWindowPolicy.manifest_metadata(:tool_orchestrator, transcript_messages)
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

  def build_planner_after_tools(
        %Scope{} = scope,
        %Session{} = session,
        %ChatMessage{} = user_message,
        opts \\ []
      ) do
    recent_messages =
      :planner_after_tools
      |> PromptWindowPolicy.select(Keyword.get(opts, :recent_messages, []), user_message)

    with {:ok, prompt} <-
           build_planner(scope, session, user_message,
             assistant_profile: Keyword.get(opts, :assistant_profile),
             memory: Keyword.get(opts, :memory),
             prompt_budget: Keyword.get(opts, :prompt_budget),
             current_summary: Keyword.get(opts, :current_summary),
             recent_messages: recent_messages
           ) do
      tool_state_messages = tool_state_messages(Keyword.get(opts, :tool_state), "tool_state")
      planner_decision_messages = planner_decision_messages(Keyword.get(opts, :planner_state))

      messages =
        prompt.messages
        |> insert_before_latest_user(planner_decision_messages ++ tool_state_messages)

      context_manifest =
        PromptManifest.build(messages,
          memory: Keyword.get(opts, :memory),
          current_summary: Keyword.get(opts, :current_summary),
          transcript_messages: recent_messages,
          metadata:
            Map.merge(
              %{"prompt_kind" => "planner_after_tools"},
              PromptWindowPolicy.manifest_metadata(:planner_after_tools, recent_messages)
            )
        )

      {:ok,
       %{
         prompt
         | messages: messages,
           input_hash: input_hash(messages),
           input_message_count: length(messages),
           context_manifest: context_manifest
       }}
    end
  end

  def append_planner_state(prompt, decision) when is_map(prompt) and is_map(decision) do
    decision = normalize_planner_state(decision)

    messages =
      prompt.messages ++
        [
          tagged_message(
            :system,
            """
            <planner_state>
            #{json_payload(planner_state_contract(decision))}
            </planner_state>
            <planner_state_usage_policy>
            - Usa este estado solo para orientar la respuesta final.
            - No muestres este estado al cliente.
            - El contrato JSON del proveedor define los campos de salida permitidos.
            </planner_state_usage_policy>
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
      "answer_kind" => decision.answer_kind,
      "completion_mode" => decision.completion_mode,
      "catalog_intent" => decision.catalog_intent,
      "needs_tools" => decision.needs_tools,
      "needs_clarification" => decision.needs_clarification,
      "recommended_final_effort" => decision.recommended_final_effort,
      "normalized_query" => decision.normalized_query,
      "ranking_strategy" => decision.ranking_strategy,
      "required_evidence" => decision.required_evidence || [],
      "price_filter" => decision.price_filter || %{},
      "tool_plan" => normalize_planner_tool_plan(decision.tool_plan)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp normalize_planner_tool_plan(tool_plan) when is_list(tool_plan) do
    Enum.map(tool_plan, fn
      %{tool: tool, arguments: arguments} ->
        %{"tool" => tool, "arguments" => arguments || %{}}

      %{"tool" => tool, "arguments" => arguments} ->
        %{"tool" => tool, "arguments" => arguments || %{}}

      other ->
        other
    end)
  end

  defp normalize_planner_tool_plan(_tool_plan), do: []

  defp normalize_planner_state(decision) do
    %{
      answer_kind: Map.get(decision, :answer_kind, Map.get(decision, "answer_kind", "grounded")),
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
      recommended_final_effort:
        Map.get(
          decision,
          :recommended_final_effort,
          Map.get(decision, "recommended_final_effort", "medium")
        ),
      normalized_query:
        Map.get(decision, :normalized_query, Map.get(decision, "normalized_query", "")),
      ranking_strategy:
        Map.get(decision, :ranking_strategy, Map.get(decision, "ranking_strategy", "relevance")),
      required_evidence:
        Map.get(decision, :required_evidence, Map.get(decision, "required_evidence", [])),
      price_filter: Map.get(decision, :price_filter, Map.get(decision, "price_filter", nil)),
      tool_plan: Map.get(decision, :tool_plan, Map.get(decision, "tool_plan", [])),
      memory_patch: Map.get(decision, :memory_patch, Map.get(decision, "memory_patch", nil))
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
          <conversation_summary>
          #{json_payload(%{"summary_text" => summary})}
          </conversation_summary>
          <summary_usage_policy>
          - Usa este resumen solo para continuidad conversacional.
          - No lo muestres como memoria interna.
          </summary_usage_policy>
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
        <grounding_context>
        #{evidence_text}
        #{tool_chain_summary_xml(summary)}
        #{tool_loop_assessment_xml(assessment)}
        #{tool_loop_conclusion_xml(conclusion)}
        <grounding_usage_policy>
        - Usa catalog_evidence como fuente unica para nombres, precios, monedas, stock, disponibilidad y seleccion de productos.
        - Usa tool_chain_summary y tool_loop_assessment solo para entender que herramientas se ejecutaron y como interpretar la evidencia.
        - La respuesta visible debe ser redactada por el modelo en espanol natural; el backend no reemplazara answer_text si el contrato es valido.
        - Selecciona selected_products solo con external_id o sku de productos validos del catalogo conectado.
        - Si catalog_evidence no sostiene una recomendacion, explica la limitacion y pide el dato minimo util.
        - No digas que necesitas ver el catalogo cuando catalog_evidence ya esta presente.
        - No inventes productos, precios, monedas, disponibilidad ni politicas.
        </grounding_usage_policy>
        </grounding_context>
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
    """
    <tool_chain_summary>
    #{json_payload(summary)}
    </tool_chain_summary>
    """
    |> String.trim()
  end

  defp tool_loop_assessment_xml(assessment) when assessment == %{}, do: ""

  defp tool_loop_assessment_xml(assessment) do
    """
    <tool_loop_assessment>
    #{json_payload(assessment)}
    </tool_loop_assessment>
    """
    |> String.trim()
  end

  defp tool_loop_conclusion_xml(nil), do: ""

  defp tool_loop_conclusion_xml(conclusion) do
    """
    <tool_loop_conclusion>
    #{json_payload(%{"content" => conclusion})}
    </tool_loop_conclusion>
    """
    |> String.trim()
  end

  defp build_recall_messages(recall_context) do
    case ContextRecall.prompt_text(recall_context) do
      text when is_binary(text) and text != "" ->
        [tagged_message(:system, text, "older_context_recall")]

      _other ->
        []
    end
  end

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
        "ranking_strategy" =>
          Map.get(decision, :ranking_strategy) || Map.get(decision, "ranking_strategy"),
        "required_evidence" =>
          Map.get(decision, :required_evidence) || Map.get(decision, "required_evidence") || [],
        "price_filter" =>
          Map.get(decision, :price_filter) || Map.get(decision, "price_filter") || %{}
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
          <planner_decision>
          #{json_payload(payload)}
          </planner_decision>
          <planner_decision_usage_policy>
          - Usa esta decision como contexto interno, no como texto visible.
          - Si necesitas datos del catalogo, usa herramientas nativas read-only.
          </planner_decision_usage_policy>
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
        "tool_rounds" => Map.get(tool_state, :tool_rounds, Map.get(tool_state, "tool_rounds"))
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
          <#{layer}>
          #{json_payload(payload)}
          </#{layer}>
          <#{layer}_usage_policy>
          - Usa este estado para decidir si falta otra herramienta, una aclaracion o la respuesta final.
          - No muestres claves internas, XML, JSON ni nombres de herramientas al cliente.
          </#{layer}_usage_policy>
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
      "tools_called",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
      "matched_count",
      "filtered_count",
      "ranking_strategy",
      "ranking_basis",
      "queries",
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
            "external_id",
            "sku",
            "currency",
            "price",
            "reference_currency",
            "reference_price",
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

  defp insert_before_latest_user(messages, []), do: messages

  defp insert_before_latest_user(messages, extra_messages) do
    case Enum.split_while(messages, &(&1.metadata["context_layer"] != "latest_user_message")) do
      {_prefix, []} -> messages ++ extra_messages
      {prefix, suffix} -> prefix ++ extra_messages ++ suffix
    end
  end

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
        <planner_grounding>
        #{json_payload(%{"retrieval_mode" => retrieval_mode || "unknown", "retrieved_product_count" => length(citations || []), "visible_products" => citations_payload})}
        </planner_grounding>
        <planner_grounding_usage_policy>
        - Usa esta capa solo para resolver referencias a productos ya visibles.
        - No inventes productos ni atributos fuera de esta capa.
        </planner_grounding_usage_policy>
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

  defp planner_recent_messages(messages, user_message, %PromptBudget{} = budget) do
    messages
    |> Enum.reject(&(&1.id == user_message.id))
    |> build_context_messages(
      planner_recent_character_budget(budget),
      "planner_recent_transcript"
    )
  end

  defp planner_recent_messages(messages, user_message, _budget) do
    messages
    |> Enum.reject(&(&1.id == user_message.id))
    |> build_context_messages(2_400, "planner_recent_transcript")
  end

  defp build_context_messages(chat_messages, character_budget),
    do: build_context_messages(chat_messages, character_budget, "recent_transcript")

  defp build_context_messages(chat_messages, character_budget, layer) do
    chat_messages
    |> Enum.reverse()
    |> Enum.reduce({[], character_budget}, fn
      %ChatMessage{role: role, content_redacted: content, sequence: sequence},
      {messages, remaining}
      when role in ["user", "assistant"] and is_binary(content) ->
        content = String.slice(content, 0, max(remaining, 0))

        cond do
          remaining <= 0 ->
            {messages, remaining}

          String.trim(content) == "" ->
            {messages, remaining}

          true ->
            message =
              tagged_message(
                role,
                transcript_message_content(role, content, sequence, layer),
                layer,
                %{sequence: sequence}
              )

            {[message | messages], remaining - String.length(content)}
        end

      _message, acc ->
        acc
    end)
    |> elem(0)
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

  defp planner_recent_character_budget(%PromptBudget{target_input_tokens: target})
       when target <= 8_192,
       do: PromptBudget.token_to_character_budget(400)

  defp planner_recent_character_budget(_budget), do: PromptBudget.token_to_character_budget(700)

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

  defp transcript_message_content(role, content, sequence, layer) do
    tag =
      case layer do
        "planner_recent_transcript" -> "planner_recent_transcript_message"
        _other -> "recent_transcript_message"
      end

    """
    <#{tag}>
    #{json_payload(%{"role" => role, "sequence" => sequence, "content" => content})}
    </#{tag}>
    """
    |> String.trim()
  end

  defp json_payload(payload) do
    payload
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
