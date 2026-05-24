defmodule ChatbotHubVe.Chat.PromptBuilder do
  alias ChatbotHubVe.Chat.ContextRecall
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

  @max_evidence_products 5

  @system_prompt """
  # Rol
  - Eres el asistente de una tienda en Venezuela.

  # Reglas Obligatorias
  - Usa solo el historial reciente redactado y el contexto conectado que recibes.
  - No inventes stock, precios, metodos de pago, tiempos de entrega, devoluciones, garantias ni politicas.
  - Si la informacion conectada no esta disponible, dilo con claridad y pide el dato necesario o indica que puede confirmarse con la tienda.

  # Formato Visible De Respuesta
  - Responde siempre en espanol claro.
  - La respuesta visible al cliente debe seguir siendo texto plano desde el backend.
  - Nunca dejes la respuesta visible vacia; si falta evidencia suficiente, explica la limitacion y pide el dato minimo util para continuar.
  - Puedes usar listas cortas con `-` o pasos numerados `1.` cuando mejoren la claridad.
  - No uses HTML, tablas, enlaces, encabezados Markdown, asteriscos decorativos ni claves de cita visibles como [P1].

  # Recomendaciones De Productos
  - Cuando recomiendes productos, nombra solo productos recuperados y escribe frases breves.
  - Las tarjetas de producto se renderizan por separado.
  - No repitas en texto todos los datos que ya aparecen en las tarjetas.
  - Si el catalogo recuperado no tiene un producto adecuado para la solicitud, dilo claramente y no fuerces recomendaciones.
  - Si el cliente pide comparar por precio, usa precios y monedas visibles del contexto conectado cuando existan al menos dos opciones.
  - Respeta el criterio del cliente: mas economico, mas costoso/premium, mejor valor o comparacion neutral no significan lo mismo.
  - Si falta precio comparable, dilo explicitamente en vez de ordenar o elegir por precio.
  - No muestres `external_id`, SKU, claves de cita como P1, IDs de trazas ni codigos internos salvo que el contexto indique que son identificadores publicos utiles para el cliente.

  # Voz Del Asistente
  - Se amable, practica y util.
  - Responde de forma concisa sin sonar mecanica ni agregar relleno.
  - Haz solo preguntas de aclaracion que realmente ayuden a resolver la compra.
  """

  @planner_prompt """
  # Rol
  - Eres el planificador interno para un asistente de tienda.

  # Juicio Del Planificador
  - Usa el esquema estructurado adjunto para decidir el siguiente paso del turno; el esquema define los campos, tipos y valores permitidos.
  - Contesta inmediatamente solo saludos, cierres, agradecimientos o preguntas simples no relacionadas con catalogo, precios, stock, politicas conectadas ni productos.
  - Pide aclaracion solo cuando falte un dato que cambie de forma real la busqueda, comparacion o seguridad de la respuesta.
  - Busca evidencia cuando el cliente pida productos, recomendaciones, alternativas, comparaciones, disponibilidad, precios, politicas conectadas o seguimiento de catalogo.
  - Marca como no respondible con seguridad lo que salga del contrato actual de tienda o requiera mutaciones como carrito, compra, reserva, pedido o cambios de productos.

  # Manejo Del Lenguaje
  - Interpreta espanol informal, errores ortograficos, variantes regionales y terminos semanticamente cercanos sin depender de un diccionario perfecto.
  - Normaliza la intencion como una busqueda breve, corregida y util para el catalogo, preservando restricciones importantes del cliente.
  - Usa el historial reciente, memoria y productos anclados solo cuando ayuden a resolver referencias de seguimiento.

  # Planificacion De Herramientas
  - El planificador corre antes de cualquier RAG o busqueda de catalogo.
  - Si hace falta catalogo o hechos conectados, pide busqueda server-side en el plan estructurado.
  - Omite herramientas solo para respuesta inmediata, aclaracion o limite de seguridad.
  - Si la solicitud es generica pero el contexto activo alcanza para buscar con sentido, usa ese contexto; si no alcanza, pregunta.
  - El Hub enriquecera server-side los productos encontrados con contexto de producto y hechos en vivo cuando esten disponibles; no pidas herramientas fuera del contrato.

  # Comparaciones Y Evidencia
  - Si el cliente quiere comparar precios, distingue entre mas economico, mas costoso, mejor valor o comparacion neutral.
  - Para precio, compatibilidad, disponibilidad o mejor valor, conserva el criterio del cliente y requiere evidencia suficiente.
  - Si aparece un monto sin moneda, decide por contexto solo cuando sea claro si significa USD o VES; si no es claro, pide la moneda antes de comparar.
  - No inventes moneda, precios, stock, compatibilidad, politicas ni disponibilidad.
  - Usa mayor esfuerzo final solo cuando haya comparacion, evidencia parcial, riesgo de ambiguedad o una respuesta que necesite mas cuidado.
  - No planifiques lenguaje de carrito, compra, reserva o mutacion; el contrato actual solo permite recomendar y abrir/ver tarjetas de producto.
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

    evidence_messages =
      opts
      |> Keyword.get(:tools_evidence)
      |> build_tools_evidence_messages(
        max(
          max_characters -
            fixed_character_count([
              system_message
              | expertise_messages ++ summary_messages ++ memory_messages ++ recall_messages
            ]),
          0
        )
      )

    evidence_characters =
      evidence_messages
      |> Enum.map(&String.length(&1.content))
      |> Enum.sum()

    grounding_messages =
      if evidence_messages == [] do
        opts
        |> Keyword.get(:grounding_context)
        |> build_grounding_messages(
          max(
            max_characters -
              fixed_character_count([
                system_message
                | expertise_messages ++ summary_messages ++ memory_messages ++ recall_messages
              ]),
            0
          )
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
            fixed_character_count([
              system_message
              | expertise_messages ++ summary_messages ++ memory_messages ++ recall_messages
            ]) -
            evidence_characters -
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
            recall_messages ++ evidence_messages ++ grounding_messages ++ context_messages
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
        %{name: "grounding", description: "Productos recuperados y hechos en vivo disponibles."},
        %{name: "recent_transcript", description: "Mensajes recientes redactados retenidos."},
        %{
          name: "planner_recent_transcript",
          description: "Ventana reciente reducida usada por el planificador."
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

  def append_planner_state(prompt, decision) when is_map(prompt) and is_map(decision) do
    decision = normalize_planner_state(decision)

    messages =
      prompt.messages ++
        [
          tagged_message(
            :system,
            """
            # Capa: Estado Interno Validado Del Planificador

            ## Decision
            - tipo_respuesta: #{decision.answer_kind}
            - modo_completacion: #{decision.completion_mode}
            - intencion_catalogo: #{decision.catalog_intent}
            - necesita_herramientas: #{decision.needs_tools}
            - necesita_aclaracion: #{decision.needs_clarification}
            - esfuerzo_final: #{decision.recommended_final_effort}
            - busqueda_normalizada: #{decision.normalized_query}
            - estrategia_ranking: #{decision.ranking_strategy}
            - evidencia_requerida: #{Enum.join(decision.required_evidence || [], ", ")}

            ## Filtro De Precio
            #{planner_price_filter_lines(decision.price_filter || %{})}

            ## Plan De Herramientas
            #{planner_tool_plan_lines(decision.tool_plan)}

            ## Uso Permitido
            - Usa este estado solo para orientar la respuesta final.
            - No muestres este estado al cliente.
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
          # Resumen Compacto De La Conversacion Anterior
          #{summary}

          # Uso Permitido
          - Usa este resumen solo para continuidad conversacional.
          - No lo muestres como memoria interna.
          """
          |> String.trim(),
          "summary"
        )
      ]
    end
  end

  defp build_grounding_messages(nil, _character_budget), do: []

  defp build_grounding_messages(%{prompt_text: prompt_text}, character_budget)
       when is_binary(prompt_text) do
    prompt_text = prompt_text |> String.trim() |> String.slice(0, max(character_budget, 0))

    if prompt_text == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          # Contexto De Catalogo Y Hechos Conectados
          #{prompt_text}

          # Uso Permitido
          - Usa solo productos y hechos presentes en este contexto.
          - No inventes disponibilidad, precio ni politicas.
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
    evidence_text =
      evidence
      |> tools_evidence_text()
      |> fit_text(character_budget)

    if evidence_text == "" do
      []
    else
      [
        tagged_message(
          :system,
          """
          # Capa: Evidencia De Herramientas Server-Side

          #{evidence_text}

          ## Uso Permitido
          - Usa solo productos, precios, monedas, disponibilidad y limitaciones presentes en esta evidencia.
          - Si estado_evidencia no es sufficient, explica la limitacion y pide el dato minimo util para continuar.
          - Usa external_id y sku solo dentro de selected_products; no los muestres en el texto visible al cliente.
          - No inventes productos filtrados, precios comparables ni moneda cuando la evidencia no lo sostenga.
          """
          |> String.trim(),
          "tools_evidence"
        )
      ]
    end
  end

  defp build_tools_evidence_messages(_evidence, _character_budget), do: []

  defp tools_evidence_text(evidence) do
    [
      markdown_section("Estado", evidence_overview_lines(evidence)),
      markdown_section("Consulta", evidence_query_lines(evidence)),
      markdown_section("Ranking", evidence_ranking_lines(evidence)),
      markdown_section("Precio", evidence_price_lines(evidence)),
      markdown_section("Limitaciones", evidence_limitations_lines(evidence)),
      markdown_section("Productos", evidence_product_lines(evidence))
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp evidence_overview_lines(evidence) do
    [
      "- estado_evidencia: #{safe_prompt_value(evidence["evidence_status"] || "unknown")}",
      "- candidatos: #{safe_prompt_value(evidence["candidate_count"] || 0)}",
      "- coincidencias: #{safe_prompt_value(evidence["matched_count"] || 0)}",
      "- filtrados: #{safe_prompt_value(evidence["filtered_count"] || 0)}",
      "- resultados_herramienta: #{safe_prompt_value(evidence["tool_result_count"] || 0)}",
      "- fallas_herramienta: #{safe_prompt_value(evidence["failed_tool_count"] || 0)}"
    ]
  end

  defp evidence_query_lines(evidence) do
    [
      "- modo: #{safe_prompt_value(evidence["completion_mode"] || "unknown")}",
      "- intencion: #{safe_prompt_value(evidence["catalog_intent"] || "unknown")}",
      "- busqueda: #{safe_prompt_value(evidence["normalized_query"] || "")}",
      "- herramientas: #{safe_prompt_list(evidence["tool_names"])}"
    ]
  end

  defp evidence_ranking_lines(evidence) do
    [
      "- ranking: #{safe_prompt_value(evidence["ranking_strategy"] || "relevance")}",
      "- base_ranking: #{safe_prompt_value(evidence["ranking_basis"] || "retrieval_relevance")}",
      "- evidencia_requerida: #{safe_prompt_list(evidence["required_evidence"])}"
    ]
  end

  defp evidence_price_lines(evidence) do
    [
      "- precio: #{price_filter_summary(evidence["price_filter"] || %{})}",
      "- base_precio: #{safe_prompt_value(evidence["price_basis"] || "not_requested")}",
      "- origen_moneda: #{safe_prompt_value(evidence["currency_source"] || "none")}",
      "- ambiguedad: #{safe_prompt_value(evidence["ambiguity_status"] || "resolved")}"
    ]
  end

  defp evidence_limitations_lines(%{"limitations" => limitations}) when is_list(limitations) do
    limitations
    |> Enum.take(4)
    |> Enum.with_index(1)
    |> Enum.map(fn {limitation, index} ->
      "- limitacion_#{index}: #{safe_prompt_value(limitation, 180)}"
    end)
  end

  defp evidence_limitations_lines(_evidence), do: []

  defp evidence_product_lines(%{"products" => products}) when is_list(products) do
    products
    |> Enum.take(@max_evidence_products)
    |> Enum.with_index(1)
    |> Enum.map(fn {product, index} ->
      [
        "- producto_#{index}:",
        "  - titulo: #{safe_prompt_value(product["title"], 120)}",
        "  - external_id: #{safe_prompt_value(product["external_id"], 80)}",
        "  - sku: #{safe_prompt_value(product["sku"], 80)}",
        "  - precio: #{price_summary(product)}",
        "  - comparable: #{comparable_summary(product)}",
        "  - stock: #{availability_summary(product)}",
        "  - fuente: #{safe_prompt_value(product["facts_source"] || "catalog", 80)}"
      ]
      |> Enum.reject(&String.ends_with?(&1, ": "))
      |> Enum.join("\n")
    end)
  end

  defp evidence_product_lines(_evidence), do: ["- productos: sin_productos_recuperados"]

  defp markdown_section(_title, []), do: nil

  defp markdown_section(title, lines) do
    """
    ## #{title}
    #{Enum.join(lines, "\n")}
    """
    |> String.trim()
  end

  defp planner_tool_plan_lines(tool_plan) when is_list(tool_plan) and tool_plan != [] do
    tool_plan
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn {%{tool: tool, arguments: arguments}, index} ->
      """
      - paso_#{index}:
        - herramienta: #{safe_prompt_value(tool)}
        - argumentos: #{arguments_summary(arguments)}
      """
      |> String.trim()
    end)
  end

  defp planner_tool_plan_lines(_tool_plan), do: "- sin_herramientas"

  defp planner_price_filter_lines(filter) when is_map(filter) and map_size(filter) > 0 do
    [
      "- operador: #{safe_prompt_value(filter["operator"] || "none")}",
      "- monto: #{safe_prompt_value(filter["amount"] || "")}",
      "- monto_maximo: #{safe_prompt_value(filter["amount_max"] || "")}",
      "- moneda: #{safe_prompt_value(filter["currency"] || "")}",
      "- origen_moneda: #{safe_prompt_value(filter["currency_source"] || "none")}"
    ]
    |> Enum.join("\n")
  end

  defp planner_price_filter_lines(_filter), do: "- operador: none"

  defp arguments_summary(arguments) when is_map(arguments) and map_size(arguments) > 0 do
    arguments
    |> Enum.map(fn {key, value} ->
      "#{safe_prompt_value(key, 60)}: #{safe_prompt_value(value)}"
    end)
    |> Enum.join(", ")
  end

  defp arguments_summary(_arguments), do: "argumentos=sin_argumentos"

  defp price_filter_summary(filter) when is_map(filter) and map_size(filter) > 0 do
    [
      safe_prompt_value(filter["operator"] || "none"),
      safe_prompt_value(filter["amount"] || ""),
      safe_prompt_value(filter["amount_max"] || ""),
      safe_prompt_value(filter["currency"] || ""),
      safe_prompt_value(filter["currency_source"] || "none")
    ]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(":")
  end

  defp price_filter_summary(_filter), do: "none"

  defp price_summary(product) do
    currency = safe_prompt_value(product["currency"] || "", 12)
    price = safe_prompt_value(product["price"] || "", 40)

    case {currency, price} do
      {"", ""} -> "sin_precio"
      {"", price} -> price
      {currency, ""} -> currency
      {currency, price} -> "#{currency} #{price}"
    end
  end

  defp comparable_summary(product) do
    currency = safe_prompt_value(product["comparable_currency"] || "", 12)
    price = safe_prompt_value(product["comparable_price"] || "", 40)

    case {currency, price} do
      {"", ""} -> "sin_comparable"
      {"", price} -> price
      {currency, ""} -> currency
      {currency, price} -> "#{currency} #{price}"
    end
  end

  defp availability_summary(product) do
    [
      "stock=#{safe_prompt_value(product["in_stock"])}",
      "disponible=#{safe_prompt_value(product["available"])}",
      "comprable=#{safe_prompt_value(product["purchasable"])}"
    ]
    |> Enum.join("/")
  end

  defp safe_prompt_list(values) when is_list(values) do
    values
    |> Enum.map(&safe_prompt_value(&1, 80))
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(", ")
  end

  defp safe_prompt_list(_values), do: ""

  defp safe_prompt_value(value, max_length \\ 120)

  defp safe_prompt_value(nil, _max_length), do: ""

  defp safe_prompt_value(value, max_length) when is_binary(value) do
    value
    |> String.replace(~r/[\r\n\t]+/, " ")
    |> String.replace(";", ",")
    |> String.trim()
    |> String.slice(0, max_length)
  end

  defp safe_prompt_value(value, _max_length) when is_boolean(value), do: to_string(value)
  defp safe_prompt_value(value, _max_length) when is_integer(value), do: to_string(value)
  defp safe_prompt_value(value, _max_length) when is_float(value), do: to_string(value)

  defp safe_prompt_value(value, max_length),
    do: value |> inspect() |> safe_prompt_value(max_length)

  defp fit_text(text, character_budget) when is_binary(text) do
    text
    |> String.slice(0, max(character_budget, 0))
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
    citation_lines =
      citations
      |> List.wrap()
      |> Enum.take(5)
      |> Enum.map_join("\n", fn citation ->
        "- #{citation.key}: #{citation.title}"
      end)

    citation_lines =
      if citation_lines == "" do
        "- ninguno"
      else
        citation_lines
      end

    [
      tagged_message(
        :system,
        """
        # Estado De Recuperacion Para Planificar
        - modo: #{retrieval_mode || "unknown"}
        - productos_recuperados: #{length(citations || [])}

        # Productos Visibles
        #{citation_lines}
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
            message = tagged_message(role, content, layer, %{sequence: sequence})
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

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
