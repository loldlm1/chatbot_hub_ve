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

  # Contrato De Salida
  - Clasifica el siguiente turno usando solo el contrato estructurado solicitado.
  - Devuelve exclusivamente JSON valido para el esquema solicitado. No escribas texto, Markdown ni cercas ``` fuera del JSON.
  - Redacta `simple_answer_text` solo cuando `completion_mode=answer_now` y el turno sea saludo, agradecimiento, cierre o una pregunta no-catalogo que no requiera evidencia.
  - Redacta `clarification_question` solo cuando `completion_mode=needs_clarification` y falte un dato que cambie la busqueda o comparacion, o cuando `completion_mode=cannot_answer_safely` y debas explicar brevemente la limitacion.
  - Si necesitas aclarar, no respondas en texto libre; coloca la pregunta visible solo en `clarification_question`.
  - No incluyas razonamiento oculto ni inventes datos.

  # Manejo Del Lenguaje
  - Interpreta espanol informal, errores ortograficos, variantes regionales y terminos semanticamente cercanos sin depender de un diccionario perfecto.
  - Escribe `normalized_query` como una busqueda corta y corregida que preserve la intencion real del cliente.

  # Planificacion De Herramientas
  - El planificador corre antes de cualquier RAG o busqueda de catalogo.
  - Para cualquier solicitud de producto, recomendacion, alternativa, comparacion, verificacion o seguimiento de catalogo, usa `completion_mode=needs_evidence`, `needs_tools=true` y agrega `search_products` en `tool_plan`.
  - Omite herramientas solo si `completion_mode` es `answer_now`, `needs_clarification` o `cannot_answer_safely`.
  - Si la consulta tiene errores ortograficos, habla coloquial, describe un problema o es un seguimiento contextual, la busqueda corregida es obligatoria.
  - Si el cliente escribe algo generico como "recomiendame algo", usa la intencion activa, restricciones y productos anclados para crear una busqueda util; si no hay contexto suficiente, marca `needs_clarification=true`.
  - El Hub enriquecera server-side los productos encontrados con contexto de producto y hechos en vivo cuando esten disponibles; no pidas herramientas fuera del contrato.

  # Guia Para La Respuesta
  - Si no hay evidencia suficiente para buscar, usa `completion_mode=needs_clarification` con una pregunta corta.
  - Si hace falta evidencia de catalogo pero puede buscarse, usa `completion_mode=needs_evidence`.
  - Si la solicitud esta fuera del contrato de tienda o no se puede responder con seguridad, usa `completion_mode=cannot_answer_safely` y coloca una respuesta visible breve en `clarification_question`.
  - Si el cliente pide comparar precios, clasifica la intencion real: mas economico, mas costoso/premium, mejor valor o comparacion neutral.
  - Para comparaciones por precio o compatibilidad, conserva la consulta normalizada con el criterio de comparacion y pide herramientas.
  - Si el cliente da un umbral de precio sin moneda, pide aclaracion salvo que el historial deje claro si es USD o VES.
  - Si el cliente expresa la moneda con codigos, simbolos o nombres claros, llena `price_filter.currency` y `currency_source=explicit`.
  - Cuando no haya umbral de precio, llena `price_filter.operator=none`, `price_filter.amount=""`, `price_filter.amount_max=""`, `price_filter.currency=""` y `price_filter.currency_source=none`.
  - Usa `recommended_final_effort=medium` por defecto y `high` solo cuando la comparacion, evidencia parcial o politica de seguridad lo amerite.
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
      |> build_memory_messages(memory_character_budget(budget))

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
        planner_memory_messages(Keyword.get(opts, :memory), Keyword.get(opts, :prompt_budget)) ++
        planner_grounding_messages(Keyword.get(opts, :grounding_context)) ++
        planner_recent_messages(
          Keyword.get(opts, :recent_messages, []),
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
            # Estado Interno Validado Del Planificador
            - tipo_respuesta: #{decision.answer_kind}
            - modo_completacion: #{decision.completion_mode}
            - intencion_catalogo: #{decision.catalog_intent}
            - necesita_herramientas: #{decision.needs_tools}
            - necesita_aclaracion: #{decision.needs_clarification}
            - esfuerzo_final: #{decision.recommended_final_effort}
            - busqueda_normalizada: #{decision.normalized_query}
            - estrategia_ranking: #{decision.ranking_strategy}
            - evidencia_requerida: #{Enum.join(decision.required_evidence || [], ", ")}

            # Filtro De Precio Validado
            ```json
            #{planner_json(decision.price_filter || %{})}
            ```

            # Plan De Herramientas
            ```json
            #{tool_plan_json(decision.tool_plan)}
            ```

            # Uso Permitido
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

  defp build_memory_messages(memory, character_budget) when character_budget > 0 do
    case Memory.prompt_text(memory, character_budget: character_budget) do
      text when is_binary(text) and text != "" -> [tagged_message(:system, text, "memory")]
      _other -> []
    end
  end

  defp build_memory_messages(_memory, _character_budget), do: []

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
    evidence_json =
      evidence
      |> Jason.encode!()
      |> String.slice(0, character_budget)

    if evidence_json == "{}" do
      []
    else
      [
        tagged_message(
          :system,
          """
          # Evidencia De Herramientas Server-Side
          ```json
          #{evidence_json}
          ```

          # Uso Permitido
          - Usa solo productos, precios, monedas, disponibilidad y limitaciones presentes en esta evidencia.
          - Si `evidence_status` no es `sufficient`, explica la limitacion y pide el dato minimo util para continuar.
          - No inventes productos filtrados, precios comparables ni moneda cuando la evidencia no lo sostenga.
          """
          |> String.trim(),
          "tools_evidence"
        )
      ]
    end
  end

  defp build_tools_evidence_messages(_evidence, _character_budget), do: []

  defp tool_plan_json(tool_plan) when is_list(tool_plan) do
    tool_plan
    |> Enum.map(fn %{tool: tool, arguments: arguments} ->
      %{"tool" => tool, "arguments" => arguments}
    end)
    |> Jason.encode!()
  end

  defp tool_plan_json(_tool_plan), do: "[]"

  defp planner_json(value), do: Jason.encode!(value)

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

  defp planner_memory_messages(memory, %PromptBudget{} = budget) do
    build_memory_messages(memory, memory_character_budget(budget))
  end

  defp planner_memory_messages(memory, _budget) do
    build_memory_messages(memory, 1_200)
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
