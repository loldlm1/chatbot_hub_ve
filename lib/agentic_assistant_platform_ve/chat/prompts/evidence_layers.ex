defmodule AgenticAssistantPlatformVe.Chat.Prompts.EvidenceLayers do
  @moduledoc """
  Prompt layer builders for catalog evidence, tool evidence, and planner review context.
  """

  alias AgenticAssistantPlatformVe.Chat.EvidenceContract
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext

  @evidence_review_context_budget 3_600

  def final_grounding_layers(_opts, character_budget) when character_budget <= 0, do: []

  def final_grounding_layers(opts, character_budget) do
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

      [layer(:system, content, "grounding_context", :final_answer)]
    end
  end

  def planner_review_evidence_layers(opts, planner_stage) do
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
        layer(
          :system,
          """
          <#{context_tag}>
          #{evidence_text}
          #{tool_chain_summary_xml(summary)}
          #{planner_review_policy_xml(planner_stage)}
          </#{context_tag}>
          """
          |> String.trim(),
          context_tag,
          planner_review_phase(planner_stage)
        )
      ]
    end
  end

  def planner_grounding_layers(nil), do: []

  def planner_grounding_layers(%{retrieval_mode: retrieval_mode, citations: citations}) do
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
      layer(
        :system,
        """
        #{PromptXml.render("anclaje_de_productos_del_planificador", %{"retrieval_mode" => retrieval_mode || "unknown", "retrieved_product_count" => length(citations || []), "visible_products" => citations_payload}, item_tags: %{"visible_products" => "product"})}
        #{PromptXml.rules("politica_de_uso_del_anclaje_de_productos", ["Usa esta capa solo para resolver referencias a productos ya visibles.", "No inventes productos ni atributos fuera de esta capa."])}
        """
        |> String.trim(),
        "planner_grounding",
        :planner
      )
    ]
  end

  def planner_grounding_layers(_grounding_context), do: []

  def grounding_context_text(%RAGContext{} = context, character_budget) do
    context
    |> EvidenceContract.from_context()
    |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
    |> String.trim()
  end

  def grounding_context_text(%{prompt_text: prompt_text}, _character_budget)
      when is_binary(prompt_text) do
    prompt_text
    |> String.trim()
  end

  def grounding_context_text(_grounding_context, _character_budget), do: ""

  def tool_chain_summary_xml(summary) when summary == %{}, do: ""

  def tool_chain_summary_xml(summary) do
    PromptXml.render("resumen_de_herramientas", summary,
      item_tags: %{
        "limitations" => "limitation",
        "queries" => "query",
        "query_history" => "query",
        "tools_called" => "tool"
      }
    )
  end

  def compact_tool_chain_summary(%{} = summary) do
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

  def compact_tool_chain_summary(_summary), do: %{}

  def compact_tools_evidence(%{} = evidence) do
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

  def compact_tools_evidence(_evidence), do: %{}

  defp final_grounding_evidence_text(%{} = evidence, _grounding_context, character_budget),
    do: tools_evidence_text(evidence, character_budget)

  defp final_grounding_evidence_text(_evidence, grounding_context, character_budget),
    do: grounding_context_text(grounding_context, character_budget)

  defp tools_evidence_text(evidence, character_budget) do
    evidence
    |> EvidenceContract.from_tools_evidence()
    |> EvidenceContract.render_xml(character_budget: max(character_budget, 0))
  end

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

  defp planner_review_phase("terminal_decision"), do: :terminal_decision
  defp planner_review_phase(_planner_stage), do: :planner_after_tools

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

  defp maybe_put_compact_products(map, []), do: map
  defp maybe_put_compact_products(map, products), do: Map.put(map, "products", products)

  defp layer(role, content, layer, phase) do
    %{role: role, content: content, layer: layer, phase: phase, metadata: %{}}
  end
end
