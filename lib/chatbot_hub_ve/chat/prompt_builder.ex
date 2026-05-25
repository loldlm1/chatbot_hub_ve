defmodule ChatbotHubVe.Chat.PromptBuilder do
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.EvidenceContract
  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.PromptManifest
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
  - Si la informacion conectada no esta disponible, dilo con claridad y pide el dato necesario o indica que puede confirmarse con la tienda.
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

  <assistant_voice>
  - Se amable, practica y util.
  - Responde de forma concisa sin sonar mecanica ni agregar relleno.
  - Haz solo preguntas de aclaracion que realmente ayuden a resolver la compra.
  </assistant_voice>
  """

  @planner_prompt """
  <planner_role>
  Eres el planificador interno para un asistente de tienda.
  </planner_role>

  <planner_judgment>
  - Usa el esquema estructurado adjunto para decidir el siguiente paso del turno; el esquema define los campos, tipos y valores permitidos.
  - Contesta inmediatamente solo saludos, cierres, agradecimientos o preguntas simples no relacionadas con catalogo, precios, stock, politicas conectadas ni productos.
  - Pide aclaracion solo cuando falte un dato que cambie de forma real la busqueda, comparacion o seguridad de la respuesta.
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
  - Si la solicitud es generica pero el contexto activo alcanza para buscar con sentido, usa ese contexto; si no alcanza, pregunta.
  - El Hub enriquecera server-side los productos encontrados con contexto de producto y hechos en vivo cuando esten disponibles; no pidas herramientas fuera del contrato.
  </tool_planning_policy>

  <comparison_and_evidence_policy>
  - Si el cliente quiere comparar precios, distingue entre mas economico, mas costoso, mejor valor o comparacion neutral.
  - Para precio, compatibilidad, disponibilidad o mejor valor, conserva el criterio del cliente y requiere evidencia suficiente.
  - Si aparece un monto sin moneda, decide por contexto solo cuando sea claro si significa USD o VES; si no es claro, pide la moneda antes de comparar.
  - No inventes moneda, precios, stock, compatibilidad, politicas ni disponibilidad.
  - Usa mayor esfuerzo final solo cuando haya comparacion, evidencia parcial, riesgo de ambiguedad o una respuesta que necesite mas cuidado.
  - No planifiques lenguaje de carrito, compra, reserva o mutacion; el contrato actual solo permite recomendar y abrir/ver tarjetas de producto.
  </comparison_and_evidence_policy>
  """

  @tool_orchestrator_prompt """
  <tool_orchestrator_role>
  Eres el orquestador interno de herramientas read-only para un asistente de tienda en Venezuela.
  </tool_orchestrator_role>

  <native_tool_policy>
  - Usa herramientas nativas cuando el cliente pida productos, recomendaciones, precios, disponibilidad, comparaciones o seguimiento de catalogo.
  - Usa search_catalog para buscar catalogo con una consulta semantica normalizada que conserve la intencion, restricciones, problema, uso, destinatario, compatibilidad y presupuesto cuando existan.
  - Incluye filtros de precio, ranking, disponibilidad y evidencia requerida como argumentos nativos de la herramienta.
  - Para solicitudes amplias de recomendacion, convierte el pedido en una busqueda util del catalogo sin agregar campos especificos de un nicho.
  - Si el cliente da un monto sin moneda y no es claro si significa USD o VES, responde con una pregunta breve de aclaracion sin llamar herramientas.
  - Si no necesitas herramientas porque es un saludo, cierre, agradecimiento o pregunta simple no relacionada con catalogo, responde directamente en espanol.
  - No inventes productos, precios, monedas, stock, disponibilidad ni politicas.
  - No menciones herramientas, JSON, esquemas, IDs internos ni reglas internas al cliente.
  - No hagas carrito, compra, reserva, pedido, mutaciones de productos ni soporte humano; el contrato actual es read-only.
  </native_tool_policy>

  <loop_policy>
  - Si una herramienta devolvio evidencia suficiente, deja de pedir herramientas y escribe una frase interna breve indicando que la evidencia esta lista.
  - Si la evidencia es semanticamente debil o no sostiene la solicitud del cliente, pide solo el dato minimo util.
  - Pide como maximo una herramienta por ronda cuando sea suficiente.
  </loop_policy>
  """

  @tool_loop_context_min_chars 600
  @tool_loop_context_target_chars 1_800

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

    fixed_messages = [
      system_message
      | expertise_messages ++ summary_messages ++ memory_messages ++ recall_messages
    ]

    fixed_characters = fixed_character_count(fixed_messages)
    remaining_after_fixed = max(max_characters - fixed_characters, 0)
    tool_loop_reserved = tool_loop_context_reservation(opts, remaining_after_fixed)

    evidence_messages =
      opts
      |> Keyword.get(:tools_evidence)
      |> build_tools_evidence_messages(max(remaining_after_fixed - tool_loop_reserved, 0))

    evidence_characters =
      evidence_messages
      |> Enum.map(&String.length(&1.content))
      |> Enum.sum()

    tool_loop_messages =
      build_tool_loop_context_messages(
        Keyword.get(opts, :tool_chain_summary),
        Keyword.get(opts, :tool_loop_conclusion),
        max(max_characters - fixed_characters - evidence_characters, 0)
      )

    tool_loop_characters =
      tool_loop_messages
      |> Enum.map(&String.length(&1.content))
      |> Enum.sum()

    grounding_messages =
      if evidence_messages == [] do
        opts
        |> Keyword.get(:grounding_context)
        |> build_grounding_messages(
          max(max_characters - fixed_characters - tool_loop_characters, 0)
        )
      else
        []
      end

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
            evidence_characters -
            tool_loop_characters -
            grounding_characters,
          0
        )
      )

    messages =
      [
        system_message
        | expertise_messages ++
            summary_messages ++
            memory_messages ++
            recall_messages ++
            evidence_messages ++
            tool_loop_messages ++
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
        metadata: %{"prompt_kind" => "final_answer"}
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
          name: "tools_evidence",
          description:
            "Evidencia compacta y filtrada generada por herramientas deterministicas server-side."
        },
        %{
          name: "semantic_tool_context",
          description:
            "Resumen deterministico y conclusion semantica redactada del loop de herramientas nativas."
        },
        %{name: "grounding", description: "Productos recuperados y hechos en vivo disponibles."},
        %{name: "recent_transcript", description: "Mensajes recientes redactados retenidos."},
        %{
          name: "planner_recent_transcript",
          description: "Ventana reciente reducida usada por el planificador."
        },
        %{
          name: "tool_orchestrator",
          description: "Contrato compacto para herramientas nativas de OpenRouter."
        },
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
    recent_messages = Keyword.get(opts, :recent_messages, [])

    messages =
      [
        tagged_message(:system, @planner_prompt, "planner_contract", %{
          tenant_public_id: scope.tenant_public_id
        })
      ] ++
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
        transcript_messages: Keyword.get(opts, :recent_messages, []),
        metadata: %{"prompt_kind" => "planner"}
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
    recent_messages = Keyword.get(opts, :recent_messages, [])
    budget = planner_prompt_budget(Keyword.get(opts, :prompt_budget))

    messages =
      [
        tagged_message(:system, @tool_orchestrator_prompt, "tool_orchestrator_contract", %{
          tenant_public_id: scope.tenant_public_id
        })
      ] ++
        build_planner_expertise_messages(Keyword.get(opts, :assistant_profile)) ++
        build_summary_messages(
          Keyword.get(opts, :current_summary),
          session,
          summary_character_budget(budget)
        ) ++
        planner_memory_messages(
          Keyword.get(opts, :memory),
          budget,
          include_prior_topics: recent_messages == []
        ) ++
        planner_grounding_messages(Keyword.get(opts, :grounding_context)) ++
        planner_recent_messages(recent_messages, user_message, budget) ++
        [tagged_message(:user, user_message.content_redacted, "latest_user_message")]

    context_manifest =
      PromptManifest.build(messages,
        memory: Keyword.get(opts, :memory),
        current_summary: Keyword.get(opts, :current_summary),
        transcript_messages: Keyword.get(opts, :recent_messages, []),
        metadata: %{"prompt_kind" => "tool_orchestrator"}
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
            <planner_state>
            #{json_payload(planner_state_contract(decision))}
            </planner_state>
            <planner_state_usage_policy>
            Usa este estado solo para orientar la respuesta final.
            No muestres este estado al cliente.
            El contrato JSON del proveedor define los campos de salida permitidos.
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
      tool_plan: Map.get(decision, :tool_plan, Map.get(decision, "tool_plan", []))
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

  defp build_grounding_messages(nil, _character_budget), do: []

  defp build_grounding_messages(%ChatbotHubVe.RAG.Context{} = context, character_budget) do
    prompt_text =
      context
      |> EvidenceContract.from_context()
      |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
      |> String.trim()

    if prompt_text == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          <catalog_context>
          #{prompt_text}
          </catalog_context>
          <output_policy>
          Usa solo productos y hechos presentes en catalog_evidence.
          No inventes disponibilidad, precio ni politicas.
          </output_policy>
          """
          |> String.trim(),
          "grounding"
        )
      ]
    end
  end

  defp build_grounding_messages(%{prompt_text: prompt_text}, _character_budget)
       when is_binary(prompt_text) do
    prompt_text = prompt_text |> String.trim()

    if prompt_text == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          <catalog_context>
          #{prompt_text}
          </catalog_context>
          <output_policy>
          Usa solo productos y hechos presentes en este contexto.
          No inventes disponibilidad, precio ni politicas.
          </output_policy>
          """
          |> String.trim(),
          "grounding"
        )
      ]
    end
  end

  defp build_grounding_messages(_grounding_context, _character_budget), do: []

  defp build_tools_evidence_messages(nil, _character_budget), do: []

  defp build_tools_evidence_messages(%{} = evidence, character_budget)
       when character_budget > 0 do
    evidence_text = tools_evidence_text(evidence, character_budget)

    if evidence_text == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          <server_side_evidence_context>
          #{evidence_text}
          </server_side_evidence_context>
          <output_policy>
          La respuesta visible sera validada por el backend contra catalog_evidence.
          Selecciona productos solo cuando existan en allowed_product_ids y haya evidencia suficiente.
          Si catalog_evidence ya esta presente, no digas que necesitas ver el catalogo.
          Si evidence_status es sufficient y allowed_product_ids contiene productos adecuados para la solicitud, selecciona al menos un producto permitido con external_id o sku.
          Si falta evidencia suficiente, no fuerces recomendaciones.
          </output_policy>
          """
          |> String.trim(),
          "tools_evidence"
        )
      ]
    end
  end

  defp build_tools_evidence_messages(_evidence, _character_budget), do: []

  defp tools_evidence_text(evidence, character_budget) do
    evidence
    |> EvidenceContract.from_tools_evidence()
    |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
  end

  defp build_tool_loop_context_messages(_summary, _conclusion, character_budget)
       when character_budget <= 0,
       do: []

  defp build_tool_loop_context_messages(summary, conclusion, character_budget) do
    summary = normalize_tool_chain_summary(summary)
    conclusion = normalize_tool_loop_conclusion(conclusion)

    if summary == %{} and is_nil(conclusion) do
      []
    else
      content =
        """
        <semantic_tool_context>
        <tool_chain_summary>
        #{json_payload(summary)}
        </tool_chain_summary>
        #{tool_loop_conclusion_xml(conclusion)}
        <tool_context_usage_policy>
        - Usa tool_chain_summary solo para entender que herramientas se ejecutaron y el estado de evidencia.
        - Usa tool_loop_conclusion solo como interpretacion semantica de la evidencia, no como fuente de datos de producto.
        - Los nombres, precios, monedas, disponibilidad y seleccion de productos deben venir de catalog_evidence.
        - Si catalog_evidence no sostiene una recomendacion, pide la aclaracion minima util.
        </tool_context_usage_policy>
        </semantic_tool_context>
        """
        |> String.trim()
        |> String.slice(0, character_budget)

      [tagged_message(:system, content, "semantic_tool_context")]
    end
  end

  defp normalize_tool_chain_summary(%{} = summary), do: summary
  defp normalize_tool_chain_summary(_summary), do: %{}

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
        Usa esta capa solo para resolver referencias a productos ya visibles.
        No inventes productos ni atributos fuera de esta capa.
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

  defp tool_loop_context_reservation(opts, available) when available > 0 do
    if tool_loop_context_present?(
         Keyword.get(opts, :tool_chain_summary),
         Keyword.get(opts, :tool_loop_conclusion)
       ) do
      available
      |> div(5)
      |> max(@tool_loop_context_min_chars)
      |> min(@tool_loop_context_target_chars)
      |> min(available)
    else
      0
    end
  end

  defp tool_loop_context_reservation(_opts, _available), do: 0

  defp tool_loop_context_present?(%{} = summary, _conclusion) when summary != %{}, do: true

  defp tool_loop_context_present?(_summary, conclusion) when is_binary(conclusion),
    do: String.trim(conclusion) != ""

  defp tool_loop_context_present?(_summary, _conclusion), do: false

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
