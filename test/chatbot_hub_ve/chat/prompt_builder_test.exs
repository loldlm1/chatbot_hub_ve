defmodule ChatbotHubVe.Chat.PromptBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Tenants

  test "builds a Spanish Venezuela e-commerce prompt from redacted recent messages" do
    scope = scope_fixture()
    session = chat_session_fixture(scope, origin: "https://store.example.com")

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(
               scope,
               session,
               "Mi correo es ana@example.com y mi token chv_wgt_abc123XYZ"
             )

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session))

    [system_message, user_prompt_message] = prompt.messages
    assert system_message.role == "system"
    assert system_message.content =~ "# Rol"
    assert system_message.content =~ "Venezuela"
    assert system_message.content =~ "# Reglas Obligatorias"
    assert system_message.content =~ "No inventes stock"
    assert system_message.content =~ "precios"

    assert system_message.content =~
             "texto plano desde el backend"

    assert system_message.content =~ "Puedes usar listas cortas"
    assert system_message.content =~ "No uses HTML"
    assert user_prompt_message.role == "user"
    assert user_prompt_message.content == user_message.content_redacted
    assert user_prompt_message.content =~ "[EMAIL]"
    assert user_prompt_message.content =~ "[TOKEN]"
    refute inspect(prompt.messages) =~ "ana@example.com"
    refute inspect(prompt.messages) =~ "chv_wgt_abc123XYZ"
    assert byte_size(prompt.input_hash) == 32
    assert prompt.input_message_count == 2
  end

  test "keeps schema-owned JSON field names out of the global system prompt" do
    prompt = PromptBuilder.system_prompt()

    refute prompt =~ "answer_text"
    refute prompt =~ "card_mode"
    refute prompt =~ "selected_citation_keys"
  end

  test "allows only bounded safe visible formatting in the final answer contract" do
    prompt = PromptBuilder.system_prompt()

    assert prompt =~ "listas cortas con `-`"
    assert prompt =~ "pasos numerados `1.`"
    assert prompt =~ "No uses HTML"
    assert prompt =~ "tablas"
    assert prompt =~ "claves de cita visibles"
    assert prompt =~ "mas economico"
    assert prompt =~ "mejor valor"
    assert prompt =~ "external_id"
  end

  test "bounds recent message context by configured character budget" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    long = String.duplicate("a", 900)

    assert {:ok, _result} = Chat.append_user_message(scope, session, long)

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session),
               max_input_characters: 80
             )

    assert Enum.map(prompt.messages, & &1.role) == ["system"]
  end

  test "includes current durable summary before latest redacted turns" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, _result} = Chat.append_user_message(scope, session, "Busca zapatos rojos")
    assert {:ok, _result} = Chat.append_user_message(scope, session, "Quiere talla 38")

    policy = CompactionPolicy.new(preserve_latest_messages: 1)

    assert {:ok, summary} =
             Chat.compact_session(scope, session, mode: :local, reason: "forced", policy: policy)

    latest_messages =
      scope
      |> Chat.list_recent_messages(session)
      |> CompactionPolicy.latest_messages(policy: policy)

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, latest_messages, current_summary: summary)

    assert Enum.map(prompt.messages, & &1.role) == ["system", "system", "user"]
    assert Enum.at(prompt.messages, 1).content =~ "# Resumen Compacto"
    assert List.last(prompt.messages).content =~ "Quiere talla 38"
  end

  test "inserts bounded tenant expertise between the global contract and later context" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    assert {:ok, profile} =
             Tenants.update_assistant_profile(scope, profile, %{
               enabled: true,
               store_domain: "Ferreteria",
               jobs_to_be_done: ["reparaciones del hogar"],
               language_guidance: [
                 "interpretar terminos tecnicos incompletos como compatibilidad a confirmar"
               ],
               selection_dimensions: ["Distingue uso domestico de uso profesional"]
             })

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, [], assistant_profile: profile)

    assert Enum.map(prompt.messages, & &1.role) == ["system", "system"]
    assert Enum.at(prompt.messages, 0).content =~ "No inventes stock"
    assert Enum.at(prompt.messages, 1).content =~ "# Contexto Experto Del Tenant"
    assert Enum.at(prompt.messages, 1).content =~ "Ferreteria"
    assert Enum.at(prompt.messages, 1).content =~ "Trabajos frecuentes"
    assert Enum.at(prompt.messages, 1).content =~ "Dimensiones de seleccion"
    refute Enum.at(prompt.messages, 1).content =~ "No inventes stock"
  end

  test "builds planner prompts with generic language rules and bounded tenant planning context" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    assert {:ok, profile} =
             Tenants.update_assistant_profile(scope, profile, %{
               enabled: true,
               store_domain: "Moda",
               jobs_to_be_done: ["ropa para oficina"],
               language_guidance: ["interpretar talla y corte como compatibilidad textil"],
               disambiguation_policy: ["preguntar talla cuando falte"]
             })

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Busco una blusa formal")

    assert {:ok, prompt} =
             PromptBuilder.build_planner(scope, session, user_message, assistant_profile: profile)

    assert Enum.map(prompt.messages, & &1.role) == ["system", "system", "user"]
    assert Enum.at(prompt.messages, 0).content =~ "errores ortograficos"
    assert Enum.at(prompt.messages, 0).content =~ "comparar precios"
    assert Enum.at(prompt.messages, 0).content =~ "mejor valor"
    refute Enum.at(prompt.messages, 0).content =~ "pocesa"
    assert Enum.at(prompt.messages, 1).content =~ "# Contexto De Planificacion Del Tenant"
    assert Enum.at(prompt.messages, 1).content =~ "Moda"
    assert Enum.at(prompt.messages, 1).content =~ "Lenguaje del cliente"
    assert Enum.at(prompt.messages, 1).content =~ "Politica de desambiguacion"
  end

  test "exposes stable prompt layers for admin preview without dynamic transcript content" do
    scope = scope_fixture()
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    assert {:ok, profile} =
             Tenants.update_assistant_profile(scope, profile, %{
               enabled: true,
               store_domain: "Ferreteria",
               language_guidance: ["rosca", "calibre", "amperaje", "capacidad"]
             })

    preview = PromptBuilder.effective_prompt_preview(profile)

    assert preview.compaction_contract =~ "# Rol"
    assert preview.compaction_contract =~ "# Contrato De Salida"
    assert preview.planner_contract =~ "# Planificacion De Herramientas"
    assert preview.final_answer_contract =~ "# Voz Del Asistente"
    assert preview.planner_tenant_context =~ "# Contexto De Planificacion Del Tenant"
    assert preview.final_answer_tenant_expertise =~ "# Contexto Experto Del Tenant"
    assert preview.planner_tenant_context_size.token_estimate > 0
    assert preview.final_answer_tenant_expertise_size.character_budget == 1_800
    assert [%{code: "keyword_list_language_guidance"}] = preview.assistant_profile_warnings

    assert Enum.map(preview.dynamic_layers, & &1.name) == [
             "summary",
             "memory",
             "older_context_recall",
             "tools_evidence",
             "grounding",
             "recent_transcript",
             "planner_recent_transcript",
             "planner_state"
           ]
  end

  test "planner prompts include bounded recent sanitized context before the latest user message" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, _message} = Chat.append_user_message(scope, session, "Busco sellador para techo")

    assert {:ok, _message} =
             Chat.append_assistant_message(scope, session, "Que tipo de techo tiene?")

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Es de tejas y ahora quiero un martillo")

    assert {:ok, prompt} =
             PromptBuilder.build_planner(scope, session, user_message,
               recent_messages: Chat.list_recent_messages(scope, session)
             )

    assert Enum.map(prompt.messages, & &1.metadata["context_layer"]) == [
             "planner_contract",
             "planner_recent_transcript",
             "planner_recent_transcript",
             "latest_user_message"
           ]

    assert List.last(prompt.messages).content == user_message.content_redacted
    assert prompt.context_manifest["source_tokens"]["planner_recent_transcript"] > 0
  end

  test "omits memory prior topics when recent transcript is present" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    memory = %SessionMemory{
      active_intent: "busco un regalo",
      prior_topics: [%{"intent" => "quiero una camisa formal", "relation" => "shifted"}],
      metadata: %{}
    }

    assert {:ok, _message} = Chat.append_user_message(scope, session, "Busco un regalo")

    assert {:ok, prompt} =
             PromptBuilder.build(scope, session, Chat.list_recent_messages(scope, session),
               memory: memory
             )

    memory_message = Enum.find(prompt.messages, &(&1.metadata["context_layer"] == "memory"))

    assert memory_message.content =~ "busco un regalo"
    refute memory_message.content =~ "Temas Previos"
    refute memory_message.content =~ "quiero una camisa formal"

    assert {:ok, prompt_without_transcript} =
             PromptBuilder.build(scope, session, [], memory: memory)

    memory_message =
      Enum.find(prompt_without_transcript.messages, &(&1.metadata["context_layer"] == "memory"))

    assert memory_message.content =~ "Temas Previos"
    assert memory_message.content =~ "quiero una camisa formal"
  end

  test "appends planner state as deterministic non-fenced sections" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    assert {:ok, %{message: user_message}} =
             Chat.append_user_message(scope, session, "Necesito herramientas para pared exterior")

    assert {:ok, prompt} = PromptBuilder.build_planner(scope, session, user_message)

    prompt =
      PromptBuilder.append_planner_state(prompt, %{
        answer_kind: "grounded",
        needs_tools: true,
        tool_plan: [%{tool: "search_products", arguments: %{"query" => "nivel aluminio"}}],
        needs_clarification: false,
        recommended_final_effort: "medium",
        normalized_query: "herramientas para pared exterior"
      })

    planner_state = List.last(prompt.messages)

    assert planner_state.metadata["context_layer"] == "planner_state"
    assert planner_state.content =~ "# Capa: Estado Interno Validado Del Planificador"
    assert planner_state.content =~ "## Decision"
    assert planner_state.content =~ "- tipo_respuesta: grounded"
    assert planner_state.content =~ "- modo_completacion: needs_evidence"
    assert planner_state.content =~ "## Plan De Herramientas"
    assert planner_state.content =~ "- paso_1:"
    assert planner_state.content =~ "- herramienta: search_products"
    assert planner_state.content =~ "- argumentos: query: nivel aluminio"
    refute planner_state.content =~ "```"
    assert planner_state.content =~ "## Uso Permitido"
  end

  test "renders tool evidence as compact non-fenced facts for final answer prompts" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    evidence = %{
      "ambiguity_status" => "resolved",
      "candidate_count" => 2,
      "catalog_intent" => "product_recommendation",
      "completion_mode" => "needs_evidence",
      "currency_source" => "explicit",
      "evidence_status" => "sufficient",
      "failed_tool_count" => 0,
      "filtered_count" => 0,
      "matched_count" => 2,
      "normalized_query" => "nivel aluminio",
      "price_basis" => "not_requested",
      "products" => [
        %{
          "available" => true,
          "comparable_currency" => "USD",
          "comparable_price" => "9.90",
          "currency" => "VES",
          "external_id" => "spree_product_125",
          "facts_source" => "live_facts",
          "in_stock" => true,
          "price" => "5216.01",
          "purchasable" => true,
          "sku" => "BEB-020",
          "title" => "Set baberos x3"
        }
      ],
      "ranking_basis" => "retrieval_relevance",
      "ranking_strategy" => "relevance",
      "required_evidence" => ["product_match"],
      "tool_names" => ["search_products", "get_live_facts"],
      "tool_result_count" => 2
    }

    assert {:ok, prompt} = PromptBuilder.build(scope, session, [], tools_evidence: evidence)

    tools_evidence =
      Enum.find(prompt.messages, &(&1.metadata["context_layer"] == "tools_evidence"))

    assert tools_evidence
    assert tools_evidence.content =~ "# Capa: Evidencia De Herramientas Server-Side"
    assert tools_evidence.content =~ "## Estado"
    assert tools_evidence.content =~ "- estado_evidencia: sufficient"
    assert tools_evidence.content =~ "- busqueda: nivel aluminio"
    assert tools_evidence.content =~ "- herramientas: search_products, get_live_facts"

    assert tools_evidence.content =~ "- producto_1:"
    assert tools_evidence.content =~ "- titulo: Set baberos x3"
    assert tools_evidence.content =~ "- external_id: spree_product_125"

    assert tools_evidence.content =~ "- precio: VES 5216.01"
    assert tools_evidence.content =~ "- comparable: USD 9.90"
    assert tools_evidence.content =~ "- stock: stock=true/disponible=true/comprable=true"

    refute tools_evidence.content =~ "```"
  end
end
