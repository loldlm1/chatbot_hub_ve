defmodule AgenticAssistantPlatformVe.Chat.PlannerDecision do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response

  @answer_kinds ~w(simple grounded clarification)
  @turn_actions ~w(answer_now needs_clarification tool_assessment final_answer capability_gap)
  @planner_stages ~w(initial_plan evidence_review terminal_decision)
  @legacy_turn_actions %{"needs_final_answer" => "final_answer"}
  @catalog_intents ~w(none product_discovery product_recommendation product_comparison availability_check follow_up policy_or_store_question other)
  @evidence_gaps ~w(none catalog_needed price_or_stock_needed compatibility_needed policy_needed weak_evidence round_limit_reached)
  @capability_gap_categories ~w(none mutable_commerce read_only_volatile_facts security_boundary other)
  @evidence_judgements ~w(not_applicable answer_ready query_too_broad query_mismatch weak_match needs_refinement needs_clarification insufficient round_limit_reached)
  @query_revision_reasons ~w(none more_specific_user_intent remove_wrong_category add_missing_constraint use_product_synonym correct_surface_or_use_case)
  @tool_activity_text_chars 140
  @evidence_fit_reason_chars 240
  @planner_annotation_chars 240
  @context_layer_chars 80

  def answer_kinds, do: @answer_kinds
  def turn_actions, do: @turn_actions
  def planner_stages, do: @planner_stages
  def evidence_judgements, do: @evidence_judgements
  def query_revision_reasons, do: @query_revision_reasons

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "assistant_turn_plan",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" => %{
            "turn_action" => %{
              "type" => "string",
              "enum" => @turn_actions,
              "description" =>
                "Accion interna principal y unica fuente de verdad para este turno. Usa answer_now solo para saludos, cierres o respuestas simples sin catalogo y sin afirmaciones sobre precio, stock, disponibilidad, compra, envio, devoluciones, garantias, pagos o politicas. Usa tool_assessment cuando haga falta evidencia read-only del catalogo o tienda. Usa needs_clarification solo cuando falte un dato critico antes de buscar. Usa final_answer cuando el contexto recibido ya alcanza para redactar la respuesta final. Usa capability_gap cuando el turno encuentra una capacidad actual no soportada y la respuesta visible debe venir de la fase final de LLM, no de una heuristica determinista. Si el estado de herramientas recibido incluye tool_round_limit_reached=true, no uses tool_assessment; elige answer_now, needs_clarification, capability_gap o final_answer segun la evidencia disponible."
            },
            "catalog_intent" => %{
              "type" => "string",
              "enum" => @catalog_intents,
              "description" =>
                "Intencion general del turno respecto al catalogo o tienda. No define filtros, ranking ni herramientas; esos detalles pertenecen a los tool_calls nativos cuando se pidan herramientas."
            },
            "normalized_query" => %{
              "type" => "string",
              "description" =>
                "Consulta semantica breve en espanol para orientar continuidad o herramientas. Debe estar llena cuando turn_action sea tool_assessment; puede estar vacia en saludos y aclaraciones simples."
            },
            "current_intent" => %{
              "type" => "string",
              "description" =>
                "Anotacion no persistente de la intencion actual del usuario, basada solo en el ultimo turno y el contexto read-only recibido. No escribas memoria durable, hechos del cliente ni preferencias permanentes."
            },
            "follow_up_reference" => %{
              "type" => "string",
              "description" =>
                "Anotacion no persistente que identifica a que lista, compromiso o estado reciente se refiere el usuario cuando haya seguimiento o anafora. Usa cadena vacia si no hay referencia clara."
            },
            "context_layers_used" => %{
              "type" => "array",
              "description" =>
                "Nombres de capas de contexto read-only que usaste para esta decision, por ejemplo current_state, commitments, peer_card o planner_recent_transcript. Usa lista vacia si no usaste contexto adicional.",
              "items" => %{"type" => "string"}
            },
            "answer_text" => %{
              "type" => "string",
              "description" =>
                "Texto visible solo para answer_now o needs_clarification. No incluyas afirmaciones de precio, stock, disponibilidad, compra, envio, devoluciones, garantias, pagos o politicas en answer_now; elige tool_assessment, capability_gap o final_answer si necesitas evidencia. Para tool_assessment, capability_gap o final_answer usa cadena vacia porque otra fase redactara la respuesta final."
            },
            "tool_objective" => %{
              "type" => "string",
              "description" =>
                "Objetivo breve y seguro para orientar herramientas read-only. Requerido y no vacio cuando turn_action sea tool_assessment; usa cadena vacia para capability_gap, final_answer y otros turn_action. No incluyas nombres de herramientas, argumentos, filtros crudos, razonamiento oculto ni texto final visible."
            },
            "evidence_gap" => %{
              "type" => "string",
              "enum" => @evidence_gaps,
              "description" =>
                "Tipo de evidencia que falta o bloqueo actual: none, catalog_needed, price_or_stock_needed, compatibility_needed, policy_needed, weak_evidence o round_limit_reached."
            },
            "capability_gap_category" => %{
              "type" => "string",
              "enum" => @capability_gap_categories,
              "description" =>
                "Categoria segura del gap de capacidad actual. Usa mutable_commerce para acciones de carrito, checkout, orden, reserva, mutacion de producto o soporte no disponibles. Usa read_only_volatile_facts para hechos en vivo no disponibles. Usa security_boundary para limites de privacidad, tenant o credenciales. Usa other para cualquier otro gap actual."
            },
            "planner_stage_echo" => %{
              "type" => "string",
              "enum" => @planner_stages,
              "description" =>
                "Eco auditable de la etapa indicada por el servidor: initial_plan, evidence_review o terminal_decision. El servidor es la fuente de verdad; no inventes otra etapa."
            },
            "tool_activity_text" => %{
              "type" => "string",
              "description" =>
                "Texto corto, visible y seguro para mostrar como progreso transitorio cuando turn_action sea tool_assessment. No incluyas razonamiento oculto, nombres de herramientas, JSON, XML ni datos sensibles. Usa cadena vacia si no aplica."
            },
            "evidence_judgement" => %{
              "type" => "string",
              "enum" => @evidence_judgements,
              "description" =>
                "Juicio semantico del planner sobre la evidencia recibida. Usa not_applicable antes de herramientas; despues de herramientas elige si la evidencia esta lista para responder, requiere refinamiento, aclaracion o es insuficiente."
            },
            "query_revision" => %{
              "type" => "object",
              "additionalProperties" => false,
              "description" =>
                "Revision estructurada de la consulta cuando la evidencia no encaja bien con la intencion del usuario. Usa reason none y revised_query vacia cuando no hay revision material.",
              "properties" => %{
                "reason" => %{
                  "type" => "string",
                  "enum" => @query_revision_reasons,
                  "description" =>
                    "Motivo de revision de consulta. Usa none cuando no hay revision material."
                },
                "revised_query" => %{
                  "type" => "string",
                  "description" =>
                    "Consulta revisada breve. En evidence_review es requerida cuando evidence_judgement sea needs_refinement o cuando se pida tool_assessment; usa cadena vacia si reason es none."
                }
              },
              "required" => ["reason", "revised_query"]
            },
            "evidence_fit_reason" => %{
              "type" => "string",
              "description" =>
                "Resumen breve y auditable de por que la evidencia coincide o no con la intencion del usuario. No incluyas razonamiento oculto ni texto final visible."
            }
          },
          "required" => [
            "turn_action",
            "catalog_intent",
            "normalized_query",
            "current_intent",
            "follow_up_reference",
            "context_layers_used",
            "answer_text",
            "tool_objective",
            "evidence_gap",
            "capability_gap_category",
            "planner_stage_echo",
            "tool_activity_text",
            "evidence_judgement",
            "query_revision",
            "evidence_fit_reason"
          ]
        }
      }
    }
  end

  def from_response(%Response{content: content}, opts \\ []), do: decode(content, opts)

  def turn_action(%{turn_action: action}) when action in @turn_actions, do: action
  def turn_action(%{"turn_action" => action}) when action in @turn_actions, do: action
  def turn_action(%{turn_action: action}), do: normalize_turn_action(action) || "final_answer"
  def turn_action(%{"turn_action" => action}), do: normalize_turn_action(action) || "final_answer"
  def turn_action(%{completion_mode: "answer_now"}), do: "answer_now"
  def turn_action(%{completion_mode: "needs_clarification"}), do: "needs_clarification"
  def turn_action(%{completion_mode: "needs_evidence", needs_tools: true}), do: "tool_assessment"
  def turn_action(%{completion_mode: "needs_evidence"}), do: "final_answer"
  def turn_action(_decision), do: "final_answer"

  def safe_metadata(decision) when is_map(decision) do
    %{
      "answer_kind" => Map.get(decision, :answer_kind),
      "turn_action" => turn_action(decision),
      "completion_mode" => Map.get(decision, :completion_mode),
      "catalog_intent" => Map.get(decision, :catalog_intent),
      "needs_tool" => Map.get(decision, :needs_tools),
      "needs_tools" => Map.get(decision, :needs_tools),
      "needs_clarification" => Map.get(decision, :needs_clarification),
      "normalized_query" => Map.get(decision, :normalized_query),
      "current_intent" => Map.get(decision, :current_intent),
      "follow_up_reference" => Map.get(decision, :follow_up_reference),
      "context_layers_used" => Map.get(decision, :context_layers_used),
      "tool_objective" => Map.get(decision, :tool_objective),
      "evidence_gap" => Map.get(decision, :evidence_gap),
      "capability_gap_category" =>
        Map.get(
          decision,
          :capability_gap_category,
          Map.get(decision, "capability_gap_category", "none")
        ),
      "planner_stage_echo" => Map.get(decision, :planner_stage_echo),
      "tool_activity_text" => Map.get(decision, :tool_activity_text),
      "evidence_judgement" => Map.get(decision, :evidence_judgement),
      "query_revision" => Map.get(decision, :query_revision),
      "evidence_fit_reason" => Map.get(decision, :evidence_fit_reason),
      "capability_gap_recovered" =>
        Map.get(
          decision,
          :capability_gap_recovered,
          Map.get(decision, "capability_gap_recovered")
        ),
      "capability_gap_recovery_reason" =>
        Map.get(
          decision,
          :capability_gap_recovery_reason,
          Map.get(decision, "capability_gap_recovery_reason")
        ),
      "fast_path_boundary_categories" =>
        Map.get(
          decision,
          :fast_path_boundary_categories,
          Map.get(decision, "fast_path_boundary_categories")
        ),
      "fast_path_boundary_claim_kinds" =>
        Map.get(
          decision,
          :fast_path_boundary_claim_kinds,
          Map.get(decision, "fast_path_boundary_claim_kinds")
        ),
      "clarification_required" => Map.get(decision, :needs_clarification) == true,
      "simple_answer_available" => Map.get(decision, :completion_mode) == "answer_now"
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  def direct_default do
    %{
      answer_kind: "grounded",
      turn_action: "tool_assessment",
      completion_mode: "needs_evidence",
      catalog_intent: "product_discovery",
      needs_tools: true,
      needs_clarification: false,
      normalized_query: "",
      current_intent: "",
      follow_up_reference: "",
      context_layers_used: [],
      tool_objective: "",
      evidence_gap: "catalog_needed",
      capability_gap_category: "none",
      planner_stage_echo: nil,
      tool_activity_text: "",
      evidence_judgement: "not_applicable",
      query_revision: %{"reason" => "none", "revised_query" => ""},
      evidence_fit_reason: "",
      simple_answer_text: "",
      clarification_question: "",
      memory_patch: nil
    }
  end

  def tool_activity_text(decision) when is_map(decision) do
    case Map.get(decision, :tool_activity_text, Map.get(decision, "tool_activity_text")) do
      text when is_binary(text) -> text
      _other -> ""
    end
  end

  def tool_activity_text(_decision), do: ""

  defp decode(content, opts) when is_binary(content) do
    with {:ok, envelope} <- Jason.decode(content),
         {:ok, decision} <- validate(envelope, opts) do
      {:ok, decision}
    else
      {:error, %Jason.DecodeError{} = error} ->
        invalid_json_contract_error(content, error)

      {:error, reason} when is_atom(reason) ->
        invalid_contract_error(reason)
    end
  end

  defp decode(_content, _opts), do: invalid_contract_error("invalid_planner_contract")

  defp validate(
         %{
           "turn_action" => raw_turn_action,
           "catalog_intent" => catalog_intent,
           "normalized_query" => normalized_query,
           "answer_text" => answer_text
         } = envelope,
         opts
       )
       when is_binary(raw_turn_action) and catalog_intent in @catalog_intents and
              is_binary(normalized_query) and is_binary(answer_text) do
    with turn_action when turn_action in @turn_actions <- normalize_turn_action(raw_turn_action) do
      normalized_query = query_value(normalized_query) |> String.slice(0, 180)

      tool_objective =
        envelope
        |> Map.get("tool_objective", :missing)
        |> tool_objective_value(normalized_query)

      evidence_gap =
        envelope
        |> Map.get("evidence_gap")
        |> evidence_gap_value(turn_action)

      capability_gap_category =
        envelope
        |> Map.get("capability_gap_category")
        |> capability_gap_category_value(turn_action)

      query_revision = query_revision_value(Map.get(envelope, "query_revision"))

      %{
        answer_kind: answer_kind(turn_action, catalog_intent),
        turn_action: turn_action,
        completion_mode: completion_mode_from_turn_action(turn_action),
        catalog_intent: catalog_intent,
        needs_tools: turn_action == "tool_assessment",
        needs_clarification: turn_action == "needs_clarification",
        normalized_query: normalized_query,
        current_intent:
          envelope
          |> Map.get("current_intent", normalized_query)
          |> safe_text(@planner_annotation_chars),
        follow_up_reference:
          envelope
          |> Map.get("follow_up_reference", "")
          |> safe_text(@planner_annotation_chars),
        context_layers_used: context_layers_used_value(Map.get(envelope, "context_layers_used")),
        tool_objective: tool_objective,
        evidence_gap: evidence_gap,
        capability_gap_category: capability_gap_category,
        planner_stage_echo: planner_stage_echo_value(Map.get(envelope, "planner_stage_echo")),
        tool_activity_text:
          envelope
          |> Map.get("tool_activity_text", "")
          |> tool_activity_text_value(),
        evidence_judgement:
          envelope
          |> Map.get("evidence_judgement")
          |> evidence_judgement_value(),
        query_revision: query_revision,
        evidence_fit_reason:
          envelope
          |> Map.get("evidence_fit_reason", "")
          |> safe_text(@evidence_fit_reason_chars),
        simple_answer_text: visible_answer_text(turn_action, answer_text, "answer_now"),
        clarification_question:
          visible_answer_text(turn_action, answer_text, "needs_clarification"),
        memory_patch: nil
      }
      |> new_decision()
      |> validate_stage_contract(opts)
    else
      _invalid_action -> {:error, :invalid_shape}
    end
  end

  defp validate(_envelope, _opts), do: {:error, :invalid_shape}

  defp new_decision(%{evidence_gap: :invalid_evidence_gap}), do: {:error, :invalid_evidence_gap}

  defp new_decision(%{planner_stage_echo: :invalid_planner_stage_echo}),
    do: {:error, :invalid_planner_stage_echo}

  defp new_decision(%{evidence_judgement: :invalid_evidence_judgement}),
    do: {:error, :invalid_evidence_judgement}

  defp new_decision(%{query_revision: :invalid_query_revision}),
    do: {:error, :invalid_query_revision}

  defp new_decision(%{turn_action: "answer_now", simple_answer_text: ""}),
    do: {:error, :answer_text_required}

  defp new_decision(%{turn_action: "answer_now"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "answer_now",
         catalog_intent: "none",
         needs_tools: false,
         needs_clarification: false,
         normalized_query: ""
     }}
  end

  defp new_decision(%{turn_action: "needs_clarification", clarification_question: ""}),
    do: {:error, :answer_text_required}

  defp new_decision(%{turn_action: "needs_clarification"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_clarification",
         needs_tools: false,
         needs_clarification: true
     }}
  end

  defp new_decision(%{turn_action: "tool_assessment", normalized_query: ""}),
    do: {:error, :query_required}

  defp new_decision(%{turn_action: "tool_assessment", tool_objective: ""}),
    do: {:error, :tool_objective_required}

  defp new_decision(%{turn_action: "tool_assessment"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_evidence",
         needs_tools: true,
         needs_clarification: false
     }}
  end

  defp new_decision(%{turn_action: "capability_gap"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_evidence",
         needs_tools: false,
         needs_clarification: false,
         tool_objective: ""
     }}
  end

  defp new_decision(%{turn_action: "final_answer"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_evidence",
         needs_tools: false,
         needs_clarification: false
     }}
  end

  defp validate_stage_contract({:error, reason}, _opts), do: {:error, reason}

  defp validate_stage_contract({:ok, decision}, opts) do
    stage = planner_stage(Keyword.get(opts, :planner_stage))
    allowed_next_actions = Keyword.get(opts, :allowed_next_actions)

    cond do
      planner_stage_echo_mismatch?(decision, stage) ->
        {:error, :planner_stage_echo_mismatch}

      not action_allowed_by_stage?(decision, stage, opts) ->
        {:error, :planner_stage_action_forbidden}

      is_list(allowed_next_actions) and allowed_next_actions != [] and
        decision.turn_action not in allowed_next_actions and
          not initial_final_answer_compatibility?(decision, stage, opts) ->
        {:error, :planner_stage_action_forbidden}

      query_revision_required?(decision, stage) ->
        {:error, :query_revision_required}

      true ->
        {:ok, decision}
    end
  end

  defp planner_stage_echo_mismatch?(_decision, nil), do: false

  defp planner_stage_echo_mismatch?(%{planner_stage_echo: nil}, _stage), do: false

  defp planner_stage_echo_mismatch?(%{planner_stage_echo: planner_stage_echo}, stage),
    do: planner_stage_echo != stage

  defp action_allowed_by_stage?(_decision, nil, _opts), do: true

  defp action_allowed_by_stage?(%{turn_action: "tool_assessment"}, "terminal_decision", _opts),
    do: false

  defp action_allowed_by_stage?(%{turn_action: "final_answer"}, "initial_plan", opts),
    do: Keyword.get(opts, :allow_initial_final_answer?, false) == true

  defp action_allowed_by_stage?(_decision, _stage, _opts), do: true

  defp initial_final_answer_compatibility?(%{turn_action: "final_answer"}, "initial_plan", opts),
    do: Keyword.get(opts, :allow_initial_final_answer?, false) == true

  defp initial_final_answer_compatibility?(_decision, _stage, _opts), do: false

  defp query_revision_required?(%{} = decision, stage) do
    revised_query = get_in(decision, [:query_revision, "revised_query"]) || ""

    stage == "evidence_review" and
      (decision.evidence_judgement == "needs_refinement" or
         decision.turn_action == "tool_assessment") and
      revised_query == ""
  end

  defp invalid_contract_error(reason) do
    reason = to_string(reason)

    {:error,
     Error.invalid_response("Assistant planner contract is invalid", %{
       "contract_failure" => reason
     })}
  end

  defp invalid_json_contract_error(content, %Jason.DecodeError{} = error) do
    {:error,
     Error.invalid_response(
       "Assistant planner contract is invalid",
       %{
         "contract_failure" => "invalid_json"
       }
       |> Map.merge(invalid_json_diagnostics(content, error))
     )}
  end

  defp invalid_json_diagnostics(content, %Jason.DecodeError{} = error) do
    fields = Map.from_struct(error)
    {redacted_excerpt, _redaction_metadata} = content |> String.slice(0, 500) |> Redactor.redact()

    %{
      "planner_output_length" => String.length(content),
      "planner_output_sha256" => :crypto.hash(:sha256, content) |> Base.encode16(case: :lower),
      "planner_output_excerpt_redacted" => redacted_excerpt,
      "json_error_position" => fields[:position],
      "json_error_token" => safe_decode_error_token(fields[:token])
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp safe_decode_error_token(nil), do: nil
  defp safe_decode_error_token(token) when is_binary(token), do: String.slice(token, 0, 80)
  defp safe_decode_error_token(token), do: token |> inspect() |> String.slice(0, 80)

  defp normalize_turn_action(action) when action in @turn_actions, do: action

  defp normalize_turn_action(action) when is_binary(action),
    do: Map.get(@legacy_turn_actions, action)

  defp normalize_turn_action(_action), do: nil

  defp completion_mode_from_turn_action("answer_now"), do: "answer_now"
  defp completion_mode_from_turn_action("needs_clarification"), do: "needs_clarification"
  defp completion_mode_from_turn_action(_turn_action), do: "needs_evidence"

  defp answer_kind("answer_now", _intent), do: "simple"
  defp answer_kind("needs_clarification", _intent), do: "clarification"
  defp answer_kind(_turn_action, _intent), do: "grounded"

  defp visible_answer_text(turn_action, answer_text, turn_action) do
    answer_text |> String.trim() |> String.slice(0, 700)
  end

  defp visible_answer_text(_turn_action, _answer_text, _target), do: ""

  defp query_value(value) do
    value
    |> String.trim()
    |> case do
      "" -> ""
      value -> if placeholder_query?(value), do: "", else: value
    end
  end

  defp placeholder_query?(value) when is_binary(value) do
    value
    |> String.downcase()
    |> String.replace(~r/[\s._-]+/u, "")
    |> then(&(&1 in ["nil", "null", "undefined", "na", "n/a"]))
  end

  defp tool_objective_value(:missing, normalized_query), do: safe_text(normalized_query, 240)

  defp tool_objective_value(value, _normalized_query) when is_binary(value),
    do: safe_text(value, 240)

  defp tool_objective_value(_value, _normalized_query), do: ""

  defp evidence_gap_value(value, _turn_action) when value in @evidence_gaps, do: value

  defp evidence_gap_value(value, turn_action) when value in [nil, ""],
    do: default_evidence_gap(turn_action)

  defp evidence_gap_value(_value, _turn_action), do: :invalid_evidence_gap

  defp default_evidence_gap("tool_assessment"), do: "catalog_needed"
  defp default_evidence_gap(_turn_action), do: "none"

  defp capability_gap_category_value(value, _turn_action)
       when value in @capability_gap_categories,
       do: value

  defp capability_gap_category_value(value, turn_action) when value in [nil, ""],
    do: default_capability_gap_category(turn_action)

  defp capability_gap_category_value(_value, _turn_action), do: :invalid_capability_gap_category

  defp default_capability_gap_category("capability_gap"), do: "other"
  defp default_capability_gap_category(_turn_action), do: "none"

  defp planner_stage(stage) when stage in @planner_stages, do: stage
  defp planner_stage(_stage), do: nil

  defp planner_stage_echo_value(value) when value in @planner_stages, do: value
  defp planner_stage_echo_value(value) when value in [nil, ""], do: nil
  defp planner_stage_echo_value(_value), do: :invalid_planner_stage_echo

  defp evidence_judgement_value(value) when value in @evidence_judgements, do: value
  defp evidence_judgement_value(value) when value in [nil, ""], do: "not_applicable"
  defp evidence_judgement_value(_value), do: :invalid_evidence_judgement

  defp query_revision_value(%{} = query_revision) do
    reason = Map.get(query_revision, "reason", Map.get(query_revision, :reason, "none"))

    if reason in @query_revision_reasons do
      %{
        "reason" => reason,
        "revised_query" =>
          query_revision
          |> Map.get("revised_query", Map.get(query_revision, :revised_query, ""))
          |> safe_text(180)
      }
    else
      :invalid_query_revision
    end
  end

  defp query_revision_value(value) when value in [nil, ""],
    do: %{"reason" => "none", "revised_query" => ""}

  defp query_revision_value(_value), do: :invalid_query_revision

  defp tool_activity_text_value(value) when is_binary(value),
    do: safe_text(value, @tool_activity_text_chars)

  defp tool_activity_text_value(_value), do: ""

  defp context_layers_used_value(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&safe_layer_name/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(16)
  end

  defp context_layers_used_value(_values), do: []

  defp safe_layer_name(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_:-]+/, "_")
    |> String.slice(0, @context_layer_chars)
  end

  defp safe_text(value, max) when is_binary(value) do
    value
    |> String.trim()
    |> then(fn value -> if placeholder_query?(value), do: "", else: value end)
    |> Redactor.redact()
    |> elem(0)
    |> String.slice(0, max)
  end

  defp safe_text(_value, _max), do: ""
end
