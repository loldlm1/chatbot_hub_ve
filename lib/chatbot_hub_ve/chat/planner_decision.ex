defmodule ChatbotHubVe.Chat.PlannerDecision do
  @moduledoc false

  alias ChatbotHubVe.Chat.MemoryPatch
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  @answer_kinds ~w(simple grounded clarification)
  @turn_actions ~w(answer_now needs_clarification tool_assessment final_answer)
  @legacy_turn_actions %{"needs_final_answer" => "final_answer"}
  @catalog_intents ~w(none product_discovery product_recommendation product_comparison availability_check follow_up policy_or_store_question other)
  @evidence_gaps ~w(none catalog_needed price_or_stock_needed compatibility_needed policy_needed weak_evidence round_limit_reached)

  def answer_kinds, do: @answer_kinds
  def turn_actions, do: @turn_actions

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
                "Accion interna principal y unica fuente de verdad para este turno. Usa answer_now para saludos, cierres o respuestas simples sin catalogo. Usa tool_assessment cuando haga falta evidencia read-only del catalogo o tienda. Usa needs_clarification solo cuando falte un dato critico antes de buscar. Usa final_answer cuando el contexto recibido ya alcanza para redactar la respuesta final. Si el estado de herramientas recibido incluye tool_round_limit_reached=true, no uses tool_assessment; elige answer_now, needs_clarification o final_answer segun la evidencia disponible."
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
            "answer_text" => %{
              "type" => "string",
              "description" =>
                "Texto visible solo para answer_now o needs_clarification. Para tool_assessment o final_answer usa cadena vacia porque otra fase redactara la respuesta final."
            },
            "tool_objective" => %{
              "type" => "string",
              "description" =>
                "Objetivo breve y seguro para orientar herramientas read-only. Requerido y no vacio cuando turn_action sea tool_assessment; usa cadena vacia para otros turn_action. No incluyas nombres de herramientas, argumentos, filtros crudos, razonamiento oculto ni texto final visible."
            },
            "evidence_gap" => %{
              "type" => "string",
              "enum" => @evidence_gaps,
              "description" =>
                "Tipo de evidencia que falta o bloqueo actual: none, catalog_needed, price_or_stock_needed, compatibility_needed, policy_needed, weak_evidence o round_limit_reached."
            },
            "memory_patch" => MemoryPatch.schema()
          },
          "required" => [
            "turn_action",
            "catalog_intent",
            "normalized_query",
            "answer_text",
            "tool_objective",
            "evidence_gap",
            "memory_patch"
          ]
        }
      }
    }
  end

  def from_response(%Response{content: content}), do: decode(content)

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
      "tool_objective" => Map.get(decision, :tool_objective),
      "evidence_gap" => Map.get(decision, :evidence_gap),
      "memory_patch" =>
        MemoryPatch.audit(%{
          patch: Map.get(decision, :memory_patch),
          status: Map.get(decision, :memory_patch_status, "absent"),
          diagnostics: Map.get(decision, :memory_patch_diagnostics, [])
        }),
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
      tool_objective: "",
      evidence_gap: "catalog_needed",
      simple_answer_text: "",
      clarification_question: "",
      memory_patch: nil,
      memory_patch_status: "absent",
      memory_patch_diagnostics: []
    }
  end

  defp decode(content) when is_binary(content) do
    with {:ok, envelope} <- Jason.decode(content),
         {:ok, decision} <- validate(envelope) do
      {:ok, decision}
    else
      {:error, %Jason.DecodeError{} = error} ->
        invalid_json_contract_error(content, error)

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, reason} when is_atom(reason) ->
        invalid_contract_error(reason)

      _error ->
        invalid_contract_error("invalid_planner_contract")
    end
  end

  defp decode(_content), do: invalid_contract_error("invalid_planner_contract")

  defp validate(
         %{
           "turn_action" => raw_turn_action,
           "catalog_intent" => catalog_intent,
           "normalized_query" => normalized_query,
           "answer_text" => answer_text
         } = envelope
       )
       when is_binary(raw_turn_action) and catalog_intent in @catalog_intents and
              is_binary(normalized_query) and is_binary(answer_text) do
    with turn_action when turn_action in @turn_actions <- normalize_turn_action(raw_turn_action) do
      normalized_query = query_value(normalized_query) |> String.slice(0, 180)

      memory_patch = MemoryPatch.normalize(Map.get(envelope, "memory_patch"))

      tool_objective =
        envelope
        |> Map.get("tool_objective", :missing)
        |> tool_objective_value(normalized_query)

      evidence_gap =
        envelope
        |> Map.get("evidence_gap")
        |> evidence_gap_value(turn_action)

      %{
        answer_kind: answer_kind(turn_action, catalog_intent),
        turn_action: turn_action,
        completion_mode: completion_mode_from_turn_action(turn_action),
        catalog_intent: catalog_intent,
        needs_tools: turn_action == "tool_assessment",
        needs_clarification: turn_action == "needs_clarification",
        normalized_query: normalized_query,
        tool_objective: tool_objective,
        evidence_gap: evidence_gap,
        simple_answer_text: visible_answer_text(turn_action, answer_text, "answer_now"),
        clarification_question:
          visible_answer_text(turn_action, answer_text, "needs_clarification"),
        memory_patch: memory_patch.patch,
        memory_patch_status: memory_patch.status,
        memory_patch_diagnostics: memory_patch.diagnostics
      }
      |> new_decision()
    else
      _invalid_action -> {:error, :invalid_shape}
    end
  end

  defp validate(_envelope), do: {:error, :invalid_shape}

  defp new_decision(%{evidence_gap: :invalid_evidence_gap}), do: {:error, :invalid_evidence_gap}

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

  defp new_decision(%{turn_action: "final_answer"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_evidence",
         needs_tools: false,
         needs_clarification: false
     }}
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
