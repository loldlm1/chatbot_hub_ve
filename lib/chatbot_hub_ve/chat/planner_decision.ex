defmodule ChatbotHubVe.Chat.PlannerDecision do
  alias ChatbotHubVe.Chat.MemoryPatch
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  @answer_kinds ~w(simple grounded comparison clarification)
  @turn_actions ~w(answer_now needs_clarification tool_assessment needs_final_answer)
  @completion_modes ~w(answer_now needs_clarification needs_evidence cannot_answer_safely)
  @catalog_intents ~w(none product_discovery product_recommendation product_comparison price_filter availability_check follow_up policy_or_store_question other)
  @ranking_strategies ~w(relevance cheapest most_expensive best_value neutral_comparison)
  @required_evidence ~w(product_match price availability live_facts comparable_price currency)
  @active_price_operators ~w(lt lte gt gte eq between)
  @price_operators ["none" | @active_price_operators]
  @currency_sources ~w(explicit inferred ambiguous none)
  @final_efforts ~w(medium high)
  @legacy_final_efforts ~w(low medium high)
  @max_product_refs 5
  @planner_tools ~w(search_products)

  def answer_kinds, do: @answer_kinds
  def turn_actions, do: @turn_actions
  def completion_modes, do: @completion_modes
  def final_efforts, do: @final_efforts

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
                "Siguiente accion interna principal. Usa answer_now solo para turnos simples sin catalogo; tool_assessment para buscar evidencia read-only cuando exista una busqueda razonable, incluso en recomendaciones amplias; needs_clarification solo para pedir un dato critico antes de buscar; needs_final_answer cuando ya hay contexto suficiente para redactar respuesta final."
            },
            "completion_mode" => %{
              "type" => "string",
              "enum" => @completion_modes,
              "description" =>
                "Campo legado equivalente al turn_action. Mantener coherente: answer_now, needs_clarification, needs_evidence para tool_assessment/needs_final_answer, cannot_answer_safely si la solicitud esta fuera del contrato."
            },
            "catalog_intent" => %{
              "type" => "string",
              "enum" => @catalog_intents,
              "description" =>
                "Intencion de catalogo o tienda interpretada de forma general, sin depender de nichos especificos."
            },
            "normalized_query" => %{
              "type" => "string",
              "description" =>
                "Busqueda corta normalizada en espanol venezolano. Debe estar llena para tool_assessment o needs_final_answer con catalogo; para recomendaciones amplias, convierte el pedido en una consulta general util; en seguimientos como 'esas opciones', reescribe la referencia usando productos, categoria o intencion activa del historial reciente."
            },
            "needs_tools" => %{
              "type" => "boolean",
              "description" =>
                "Verdadero solo cuando turn_action es tool_assessment y se necesita evidencia read-only del backend."
            },
            "tool_plan" => tool_plan_schema(),
            "needs_clarification" => %{
              "type" => "boolean",
              "description" =>
                "Verdadero solo cuando falta un dato critico antes de buscar o finalizar. No lo uses para pedir categoria, presupuesto, ocasion o preferencias opcionales si puedes hacer una busqueda inicial razonable."
            },
            "clarification_question" => %{
              "type" => "string",
              "description" =>
                "Texto visible breve si completion_mode es needs_clarification o cannot_answer_safely; debe pedir el dato minimo critico, no una lista de preferencias opcionales."
            },
            "simple_answer_text" => %{
              "type" => "string",
              "description" =>
                "Respuesta visible breve solo si completion_mode es answer_now y no menciona productos, precios, stock, compra ni carrito."
            },
            "price_filter" => %{
              "type" => "object",
              "additionalProperties" => false,
              "description" =>
                "Usa operator=none, amount='', amount_max='', currency='' y currency_source=none cuando no hay umbral de precio. No inventes precios ni monedas.",
              "properties" => %{
                "operator" => %{
                  "type" => "string",
                  "enum" => @price_operators,
                  "description" =>
                    "Tipo de comparacion numerica. Usa none para palabras vagas como economico/barato/premium sin monto."
                },
                "amount" => %{
                  "type" => "string",
                  "description" =>
                    "Monto minimo/principal como texto decimal normalizado solo si el cliente dio un numero."
                },
                "amount_max" => %{
                  "type" => "string",
                  "description" =>
                    "Monto superior solo para operator=between; vacio en otros casos."
                },
                "currency" => %{
                  "type" => "string",
                  "enum" => ["USD", "VES", ""],
                  "description" =>
                    "Moneda del monto. Vacio si no hay monto o si no puede inferirse con seguridad."
                },
                "currency_source" => %{
                  "type" => "string",
                  "enum" => @currency_sources,
                  "description" =>
                    "Origen de la moneda: explicit si el cliente la dijo, inferred si el contexto lo hace claro, ambiguous si hay que preguntar, none si no aplica."
                }
              },
              "required" => ["operator", "amount", "amount_max", "currency", "currency_source"]
            },
            "ranking_strategy" => %{
              "type" => "string",
              "enum" => @ranking_strategies,
              "description" =>
                "Criterio de ordenamiento deseado por el cliente: relevancia, mas economico, mas costoso, mejor valor o comparacion neutral."
            },
            "required_evidence" => %{
              "type" => "array",
              "maxItems" => length(@required_evidence),
              "description" =>
                "Tipos de evidencia que la siguiente fase necesita para responder sin inventar.",
              "items" => %{
                "type" => "string",
                "enum" => @required_evidence,
                "description" => "Tipo de evidencia requerida por este turno."
              }
            },
            "recommended_final_effort" => %{
              "type" => "string",
              "enum" => @final_efforts,
              "description" =>
                "Esfuerzo recomendado para la respuesta final: medium para casos directos, high para comparaciones o ambiguedad relevante."
            },
            "answer_kind" => %{
              "type" => "string",
              "enum" => @answer_kinds,
              "description" =>
                "Tipo general de respuesta que ayudara a la fase final a redactar de forma natural."
            },
            "memory_patch" => MemoryPatch.schema()
          },
          "required" => [
            "turn_action",
            "completion_mode",
            "catalog_intent",
            "normalized_query",
            "needs_tools",
            "tool_plan",
            "needs_clarification",
            "clarification_question",
            "simple_answer_text",
            "price_filter",
            "ranking_strategy",
            "required_evidence",
            "recommended_final_effort"
          ]
        }
      }
    }
  end

  def from_response(%Response{content: content}), do: decode(content)

  def turn_action(%{turn_action: action}) when action in @turn_actions, do: action
  def turn_action(%{"turn_action" => action}) when action in @turn_actions, do: action

  def turn_action(%{completion_mode: "answer_now"}), do: "answer_now"
  def turn_action(%{completion_mode: "needs_clarification"}), do: "needs_clarification"
  def turn_action(%{completion_mode: "cannot_answer_safely"}), do: "needs_clarification"
  def turn_action(%{completion_mode: "needs_evidence", needs_tools: true}), do: "tool_assessment"
  def turn_action(%{completion_mode: "needs_evidence"}), do: "needs_final_answer"
  def turn_action(_decision), do: "needs_final_answer"

  def safe_metadata(decision) when is_map(decision) do
    %{
      "answer_kind" => decision.answer_kind,
      "turn_action" => turn_action(decision),
      "completion_mode" => decision.completion_mode,
      "catalog_intent" => decision.catalog_intent,
      "needs_tool" => decision.needs_tools,
      "needs_tools" => decision.needs_tools,
      "tool_goal" => legacy_tool_goal(decision.tool_plan),
      "tool_plan" => safe_tool_plan(decision.tool_plan),
      "needs_clarification" => decision.needs_clarification,
      "recommended_final_effort" => decision.recommended_final_effort,
      "normalized_query" => decision.normalized_query,
      "price_filter" => safe_price_filter(decision.price_filter),
      "ranking_strategy" => decision.ranking_strategy,
      "required_evidence" => decision.required_evidence,
      "memory_patch" =>
        MemoryPatch.audit(%{
          patch: Map.get(decision, :memory_patch),
          status: Map.get(decision, :memory_patch_status, "absent"),
          diagnostics: Map.get(decision, :memory_patch_diagnostics, [])
        }),
      "currency_source" => get_in(decision.price_filter || %{}, ["currency_source"]),
      "clarification_required" => decision.completion_mode == "needs_clarification",
      "simple_answer_available" => decision.completion_mode == "answer_now"
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] or value == %{} end)
    |> Map.new()
  end

  def direct_default do
    %{
      answer_kind: "grounded",
      turn_action: "tool_assessment",
      completion_mode: "needs_evidence",
      catalog_intent: "product_discovery",
      needs_tools: false,
      tool_plan: [],
      needs_clarification: false,
      recommended_final_effort: "medium",
      normalized_query: "",
      price_filter: nil,
      ranking_strategy: "relevance",
      required_evidence: [],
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

      {:error, reason} when is_atom(reason) ->
        invalid_contract_error(reason)

      _error ->
        invalid_contract_error("invalid_planner_contract")
    end
  end

  defp decode(_content),
    do: invalid_contract_error("invalid_planner_contract")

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

  defp validate(%{"completion_mode" => completion_mode} = envelope)
       when completion_mode in @completion_modes do
    normalized_query =
      envelope
      |> Map.get("normalized_query")
      |> query_value()
      |> String.slice(0, 180)

    final_effort = Map.get(envelope, "recommended_final_effort")

    catalog_intent =
      normalize_catalog_intent(Map.get(envelope, "catalog_intent"), completion_mode)

    ranking_strategy = normalize_ranking_strategy(Map.get(envelope, "ranking_strategy"))
    memory_patch = MemoryPatch.normalize(Map.get(envelope, "memory_patch"))

    with true <- final_effort in @final_efforts || {:error, :invalid_final_effort},
         {:ok, tool_plan} <-
           normalize_tool_plan(Map.get(envelope, "tool_plan", []), normalized_query),
         {:ok, required_evidence} <-
           normalize_required_evidence(Map.get(envelope, "required_evidence", [])),
         {:ok, price_filter} <-
           normalize_price_filter(
             Map.get(envelope, "price_filter"),
             price_filter_required?(catalog_intent, completion_mode)
           ),
         :ok <- validate_planner_consistency(envelope, completion_mode),
         {:ok, decision} <-
           %{
             answer_kind: normalize_answer_kind(envelope, completion_mode),
             turn_action:
               normalize_turn_action(
                 envelope,
                 completion_mode,
                 Map.get(envelope, "needs_tools") == true or tool_plan != []
               ),
             completion_mode: completion_mode,
             catalog_intent: catalog_intent,
             needs_tools: Map.get(envelope, "needs_tools") == true,
             tool_plan: tool_plan,
             needs_clarification: Map.get(envelope, "needs_clarification") == true,
             recommended_final_effort: final_effort,
             normalized_query: normalized_query,
             price_filter: price_filter,
             ranking_strategy: ranking_strategy,
             required_evidence: required_evidence,
             simple_answer_text:
               envelope |> Map.get("simple_answer_text") |> string_value() |> String.slice(0, 700),
             clarification_question:
               envelope
               |> Map.get("clarification_question")
               |> string_value()
               |> String.slice(0, 500),
             memory_patch: memory_patch.patch,
             memory_patch_status: memory_patch.status,
             memory_patch_diagnostics: memory_patch.diagnostics
           }
           |> reconcile_completion_flags()
           |> reconcile_tool_completion_mode()
           |> new_decision() do
      {:ok, decision}
    else
      false -> {:error, :invalid_final_effort}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate(
         %{
           "turn_action" => turn_action,
           "recommended_final_effort" => recommended_final_effort
         } = envelope
       )
       when turn_action in @turn_actions and recommended_final_effort in @final_efforts do
    normalized_query =
      envelope
      |> Map.get("normalized_query")
      |> query_value()
      |> String.slice(0, 180)

    completion_mode = completion_mode_from_turn_action(turn_action)
    answer_text = envelope |> Map.get("answer_text") |> string_value()

    catalog_intent =
      normalize_catalog_intent(Map.get(envelope, "catalog_intent"), completion_mode)

    memory_patch = MemoryPatch.normalize(Map.get(envelope, "memory_patch"))

    with {:ok, required_evidence} <-
           normalize_required_evidence(Map.get(envelope, "required_evidence", [])),
         {:ok, price_filter} <-
           normalize_price_filter(
             Map.get(envelope, "price_filter"),
             price_filter_required?(catalog_intent, completion_mode)
           ),
         {:ok, decision} <-
           %{
             answer_kind: normalize_answer_kind(envelope, completion_mode),
             turn_action: turn_action,
             completion_mode: completion_mode,
             catalog_intent: catalog_intent,
             needs_tools: turn_action == "tool_assessment",
             tool_plan: [],
             needs_clarification: turn_action == "needs_clarification",
             recommended_final_effort: recommended_final_effort,
             normalized_query: normalized_query,
             price_filter: price_filter,
             ranking_strategy: normalize_ranking_strategy(Map.get(envelope, "ranking_strategy")),
             required_evidence: required_evidence,
             simple_answer_text:
               visible_answer_text(turn_action, answer_text, envelope, "simple_answer_text"),
             clarification_question:
               visible_answer_text(turn_action, answer_text, envelope, "clarification_question"),
             memory_patch: memory_patch.patch,
             memory_patch_status: memory_patch.status,
             memory_patch_diagnostics: memory_patch.diagnostics
           }
           |> new_turn_action_decision() do
      {:ok, decision}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate(%{
         "answer_kind" => answer_kind,
         "needs_tools" => needs_tools,
         "tool_plan" => tool_plan,
         "needs_clarification" => needs_clarification,
         "recommended_final_effort" => recommended_final_effort,
         "normalized_query" => normalized_query
       })
       when answer_kind in @answer_kinds and is_boolean(needs_tools) and
              is_list(tool_plan) and is_boolean(needs_clarification) and
              recommended_final_effort in @legacy_final_efforts and
              is_binary(normalized_query) do
    normalized_query = normalized_query |> query_value() |> String.slice(0, 180)

    with {:ok, tool_plan} <- normalize_tool_plan(tool_plan, normalized_query) do
      new_legacy_decision(
        answer_kind,
        needs_clarification,
        recommended_final_effort,
        normalized_query,
        tool_plan
      )
    end
  end

  defp validate(%{
         "answer_kind" => answer_kind,
         "needs_tool" => needs_tool,
         "tool_goal" => tool_goal,
         "needs_clarification" => needs_clarification,
         "recommended_final_effort" => recommended_final_effort,
         "normalized_query" => normalized_query
       })
       when answer_kind in @answer_kinds and is_boolean(needs_tool) and
              is_binary(tool_goal) and is_boolean(needs_clarification) and
              recommended_final_effort in @legacy_final_efforts and
              is_binary(normalized_query) do
    normalized_query = normalized_query |> query_value() |> String.slice(0, 180)

    with {:ok, tool_plan} <- legacy_tool_plan(needs_tool, tool_goal, normalized_query) do
      new_legacy_decision(
        answer_kind,
        needs_clarification,
        recommended_final_effort,
        normalized_query,
        tool_plan
      )
    end
  end

  defp validate(_envelope), do: {:error, :invalid_shape}

  defp validate_planner_consistency(envelope, completion_mode) do
    turn_action = Map.get(envelope, "turn_action")
    needs_tools? = Map.get(envelope, "needs_tools") == true
    needs_clarification? = Map.get(envelope, "needs_clarification") == true

    cond do
      turn_action in @turn_actions and
          completion_mode_from_turn_action(turn_action) != completion_mode ->
        {:error, :inconsistent_turn_action}

      turn_action == "answer_now" and (needs_tools? or needs_clarification?) ->
        {:error, :inconsistent_answer_now}

      turn_action == "needs_clarification" and (needs_tools? or not needs_clarification?) ->
        {:error, :inconsistent_clarification}

      turn_action == "tool_assessment" and (not needs_tools? or needs_clarification?) ->
        {:error, :inconsistent_tool_assessment}

      turn_action == "needs_final_answer" and (needs_tools? or needs_clarification?) ->
        {:error, :inconsistent_final_answer}

      completion_mode == "answer_now" and (needs_tools? or needs_clarification?) ->
        {:error, :inconsistent_answer_now}

      completion_mode == "needs_clarification" and (needs_tools? or not needs_clarification?) ->
        {:error, :inconsistent_clarification}

      completion_mode == "needs_evidence" and needs_clarification? ->
        {:error, :inconsistent_evidence}

      completion_mode == "cannot_answer_safely" and (needs_tools? or not needs_clarification?) ->
        {:error, :inconsistent_safety_limit}

      true ->
        :ok
    end
  end

  defp new_legacy_decision(
         answer_kind,
         needs_clarification,
         recommended_final_effort,
         normalized_query,
         tool_plan
       ) do
    completion_mode =
      cond do
        needs_clarification -> "needs_clarification"
        tool_plan != [] -> "needs_evidence"
        true -> "needs_evidence"
      end

    new_decision(%{
      answer_kind: answer_kind,
      turn_action: turn_action_from_completion_mode(completion_mode, tool_plan != []),
      completion_mode: completion_mode,
      catalog_intent: legacy_catalog_intent(answer_kind),
      needs_tools: tool_plan != [],
      tool_plan: tool_plan,
      needs_clarification: needs_clarification,
      recommended_final_effort: normalize_legacy_final_effort(recommended_final_effort),
      normalized_query: normalized_query,
      price_filter: nil,
      ranking_strategy: legacy_ranking_strategy(answer_kind),
      required_evidence: legacy_required_evidence(answer_kind),
      simple_answer_text: "",
      clarification_question: "",
      memory_patch: nil,
      memory_patch_status: "absent",
      memory_patch_diagnostics: []
    })
  end

  defp new_decision(%{completion_mode: "answer_now", tool_plan: [_ | _]}),
    do: {:error, :tool_plan_not_allowed}

  defp new_decision(
         %{
           completion_mode: "answer_now",
           simple_answer_text: "",
           clarification_question: clarification_question
         } = decision
       )
       when clarification_question != "" do
    new_decision(%{decision | simple_answer_text: clarification_question})
  end

  defp new_decision(%{completion_mode: "answer_now", simple_answer_text: ""}),
    do: {:error, :simple_answer_required}

  defp new_decision(%{completion_mode: "answer_now"} = decision) do
    {:ok,
     %{
       decision
       | needs_tools: false,
         turn_action: "answer_now",
         needs_clarification: false,
         tool_plan: [],
         catalog_intent: "none",
         price_filter: nil,
         required_evidence: []
     }}
  end

  defp new_decision(%{completion_mode: "needs_clarification", tool_plan: [_ | _]}),
    do: {:error, :tool_plan_not_allowed}

  defp new_decision(%{completion_mode: "needs_clarification", clarification_question: ""}),
    do: {:error, :clarification_required}

  defp new_decision(%{completion_mode: "needs_clarification"} = decision) do
    {:ok,
     %{
       decision
       | needs_tools: false,
         turn_action: "needs_clarification",
         needs_clarification: true,
         tool_plan: [],
         price_filter: decision.price_filter,
         required_evidence: []
     }}
  end

  defp new_decision(%{completion_mode: "needs_evidence", tool_plan: [], normalized_query: ""}),
    do: {:error, :query_required}

  defp new_decision(%{completion_mode: "needs_evidence", price_filter: %{} = filter} = decision)
       when map_size(filter) > 0 do
    if price_filter_currency_ambiguous?(filter) do
      new_decision(%{
        decision
        | completion_mode: "needs_clarification",
          turn_action: "needs_clarification",
          catalog_intent: "price_filter",
          needs_tools: false,
          tool_plan: [],
          needs_clarification: true,
          required_evidence: [],
          clarification_question: currency_clarification_question()
      })
    else
      decision =
        if decision.tool_plan == [] do
          %{
            decision
            | tool_plan: [
                %{
                  tool: "search_products",
                  arguments: %{
                    "query" => decision.normalized_query,
                    "limit" => @max_product_refs
                  }
                }
              ]
          }
        else
          decision
        end

      {:ok,
       %{
         decision
         | needs_tools: true,
           needs_clarification: false,
           turn_action: Map.get(decision, :turn_action, "tool_assessment")
       }}
    end
  end

  defp new_decision(
         %{completion_mode: "needs_evidence", tool_plan: [], normalized_query: query} = decision
       ) do
    new_decision(%{
      decision
      | tool_plan: [
          %{
            tool: "search_products",
            arguments: %{"query" => query, "limit" => @max_product_refs}
          }
        ]
    })
  end

  defp new_decision(%{completion_mode: "needs_evidence"} = decision) do
    {:ok,
     %{
       decision
       | needs_tools: true,
         needs_clarification: false,
         turn_action: Map.get(decision, :turn_action, "tool_assessment")
     }}
  end

  defp new_decision(%{completion_mode: "cannot_answer_safely", tool_plan: [_ | _]}),
    do: {:error, :tool_plan_not_allowed}

  defp new_decision(%{completion_mode: "cannot_answer_safely", clarification_question: ""}),
    do: {:error, :clarification_required}

  defp new_decision(%{completion_mode: "cannot_answer_safely"} = decision) do
    {:ok,
     %{
       decision
       | needs_tools: false,
         turn_action: "needs_clarification",
         needs_clarification: true,
         tool_plan: [],
         price_filter: nil,
         required_evidence: []
     }}
  end

  defp new_decision(_decision), do: {:error, :invalid_shape}

  defp new_turn_action_decision(%{turn_action: "answer_now", simple_answer_text: ""}),
    do: {:error, :simple_answer_required}

  defp new_turn_action_decision(%{turn_action: "answer_now"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "answer_now",
         needs_tools: false,
         needs_clarification: false,
         tool_plan: [],
         catalog_intent: "none",
         price_filter: nil,
         required_evidence: []
     }}
  end

  defp new_turn_action_decision(%{turn_action: "needs_clarification", clarification_question: ""}),
    do: {:error, :clarification_required}

  defp new_turn_action_decision(%{turn_action: "needs_clarification"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_clarification",
         needs_tools: false,
         needs_clarification: true,
         tool_plan: [],
         required_evidence: []
     }}
  end

  defp new_turn_action_decision(%{turn_action: "tool_assessment", normalized_query: ""}),
    do: {:error, :query_required}

  defp new_turn_action_decision(%{turn_action: "tool_assessment"} = decision) do
    if price_filter_currency_ambiguous?(decision.price_filter || %{}) do
      new_turn_action_decision(%{
        decision
        | turn_action: "needs_clarification",
          completion_mode: "needs_clarification",
          catalog_intent: "price_filter",
          needs_tools: false,
          needs_clarification: true,
          clarification_question: currency_clarification_question()
      })
    else
      {:ok,
       %{
         decision
         | completion_mode: "needs_evidence",
           needs_tools: true,
           needs_clarification: false,
           tool_plan: []
       }}
    end
  end

  defp new_turn_action_decision(%{turn_action: "needs_final_answer"} = decision) do
    {:ok,
     %{
       decision
       | completion_mode: "needs_evidence",
         needs_tools: false,
         needs_clarification: false,
         tool_plan: []
     }}
  end

  defp reconcile_completion_flags(
         %{
           completion_mode: "answer_now",
           needs_clarification: true,
           clarification_question: clarification_question
         } = decision
       )
       when clarification_question != "" do
    %{
      decision
      | answer_kind: "clarification",
        completion_mode: "needs_clarification",
        needs_tools: false,
        simple_answer_text: "",
        tool_plan: []
    }
  end

  defp reconcile_completion_flags(
         %{
           completion_mode: "needs_evidence",
           needs_tools: false,
           tool_plan: [],
           needs_clarification: true,
           clarification_question: clarification_question
         } = decision
       )
       when clarification_question != "" do
    %{
      decision
      | answer_kind: "clarification",
        completion_mode: "needs_clarification",
        turn_action: "needs_clarification",
        required_evidence: [],
        simple_answer_text: ""
    }
  end

  defp reconcile_completion_flags(decision), do: decision

  defp reconcile_tool_completion_mode(%{needs_tools: false, tool_plan: [_ | _]} = decision) do
    %{decision | tool_plan: []}
  end

  defp reconcile_tool_completion_mode(
         %{completion_mode: "answer_now", tool_plan: [_ | _]} = decision
       ) do
    %{
      decision
      | completion_mode: "needs_evidence",
        needs_tools: true,
        needs_clarification: false,
        simple_answer_text: "",
        clarification_question: ""
    }
  end

  defp reconcile_tool_completion_mode(%{completion_mode: mode, tool_plan: [_ | _]} = decision)
       when mode in ["needs_clarification", "cannot_answer_safely"] do
    %{decision | tool_plan: [], needs_tools: false}
  end

  defp reconcile_tool_completion_mode(decision), do: decision

  defp normalize_tool_plan(tool_plan, normalized_query) when is_list(tool_plan) do
    tool_plan
    |> Enum.reduce_while({:ok, [], MapSet.new()}, fn tool_request, {:ok, acc, seen} ->
      case normalize_tool_request(tool_request, normalized_query) do
        {:ok, normalized} ->
          if MapSet.member?(seen, normalized.tool) do
            {:cont, {:ok, acc, seen}}
          else
            {:cont, {:ok, acc ++ [normalized], MapSet.put(seen, normalized.tool)}}
          end

        {:skip, _reason} ->
          {:cont, {:ok, acc, seen}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, normalized, _seen} when length(normalized) <= length(@planner_tools) ->
        {:ok, normalized}

      {:ok, _normalized, _seen} ->
        {:error, :too_many_tools}

      error ->
        error
    end
  end

  defp normalize_tool_plan(_tool_plan, _normalized_query), do: {:error, :invalid_tool_shape}

  defp normalize_tool_request(%{"tool" => "search_products"} = request, normalized_query) do
    query =
      request
      |> Map.get("query")
      |> query_value()
      |> case do
        "" -> normalized_query
        query -> query
      end

    if query == "" do
      {:skip, :query_required}
    else
      {:ok,
       %{
         tool: "search_products",
         arguments: %{
           "query" => String.slice(query, 0, 300),
           "limit" => normalize_limit(request["limit"])
         }
       }}
    end
  end

  defp normalize_tool_request(%{"tool" => tool}, _normalized_query) when is_binary(tool) do
    if tool in @planner_tools, do: {:error, :invalid_tool_shape}, else: {:error, :unknown_tool}
  end

  defp normalize_tool_request(_request, _normalized_query), do: {:error, :invalid_tool_shape}

  defp legacy_tool_plan(false, "none", _normalized_query), do: {:ok, []}

  defp legacy_tool_plan(true, "search_products", normalized_query) do
    normalize_tool_plan(
      [%{"tool" => "search_products", "query" => normalized_query, "limit" => @max_product_refs}],
      normalized_query
    )
  end

  defp legacy_tool_plan(true, tool, _normalized_query) when is_binary(tool) do
    if tool in @planner_tools,
      do: {:error, :legacy_tool_args_missing},
      else: {:error, :unknown_tool}
  end

  defp legacy_tool_plan(_needs_tool, _tool_goal, _normalized_query),
    do: {:error, :invalid_legacy_tool_plan}

  defp normalize_price_filter(filter, required?)
  defp normalize_price_filter(nil, false), do: {:ok, nil}
  defp normalize_price_filter(nil, true), do: {:error, :invalid_price_filter}
  defp normalize_price_filter(%{} = filter, false) when map_size(filter) == 0, do: {:ok, nil}

  defp normalize_price_filter(%{} = filter, true) when map_size(filter) == 0,
    do: {:error, :invalid_price_filter}

  defp normalize_price_filter(%{} = filter, required?) do
    operator = filter |> Map.get("operator") |> string_value()

    cond do
      operator in ["", "none"] and required? ->
        {:error, :invalid_price_filter}

      operator in ["", "none"] ->
        {:ok, nil}

      operator in @active_price_operators and vague_price_filter_without_numeric_amount?(filter) ->
        {:ok, nil}

      operator not in @active_price_operators and not required? ->
        {:ok, nil}

      true ->
        case normalize_active_price_filter(filter, operator) do
          {:ok, price_filter} -> {:ok, price_filter}
          {:error, reason} when required? -> {:error, reason}
          {:error, _reason} -> {:ok, nil}
        end
    end
  end

  defp normalize_price_filter(_filter, false), do: {:ok, nil}
  defp normalize_price_filter(_filter, true), do: {:error, :invalid_price_filter}

  defp normalize_active_price_filter(filter, operator) do
    amount_value = active_amount_value(filter, operator)

    with true <- operator in @active_price_operators || {:error, :invalid_price_filter},
         {:ok, amount} <- normalize_decimal_string(amount_value),
         {:ok, amount_max} <- normalize_amount_max(operator, filter["amount_max"]) do
      currency =
        filter
        |> Map.get("currency")
        |> string_value()
        |> String.upcase()
        |> case do
          value when value in ["USD", "VES"] -> value
          _other -> nil
        end

      currency_source =
        filter
        |> Map.get("currency_source")
        |> string_value()
        |> case do
          value when value in @currency_sources -> value
          _other -> if(is_nil(currency), do: "none", else: "explicit")
        end

      {:ok,
       %{
         "operator" => operator,
         "amount" => amount,
         "amount_max" => amount_max,
         "currency" => currency,
         "currency_source" => currency_source
       }
       |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
       |> Map.new()}
    else
      false -> {:error, :invalid_price_filter}
      {:error, reason} -> {:error, reason}
    end
  end

  defp price_filter_required?("price_filter", "needs_evidence"), do: true
  defp price_filter_required?(_catalog_intent, _completion_mode), do: false

  defp normalize_amount_max("between", value), do: normalize_decimal_string(value)
  defp normalize_amount_max(_operator, value), do: normalize_optional_decimal_string(value)

  defp active_amount_value(filter, "between"), do: filter["amount"]

  defp active_amount_value(filter, _operator) do
    amount = filter["amount"]

    if is_nil(parse_decimal(amount)) do
      filter["amount_max"]
    else
      amount
    end
  end

  defp price_filter_has_numeric_amount?(filter) do
    not is_nil(parse_decimal(filter["amount"])) or not is_nil(parse_decimal(filter["amount_max"]))
  end

  defp vague_price_filter_without_numeric_amount?(filter) do
    currency =
      filter
      |> Map.get("currency")
      |> string_value()
      |> String.upcase()

    currency_source = filter |> Map.get("currency_source") |> string_value()

    not price_filter_has_numeric_amount?(filter) and currency not in ["USD", "VES"] and
      currency_source != "explicit"
  end

  defp price_filter_currency_ambiguous?(filter) do
    Map.get(filter, "currency_source") in ["ambiguous", "none"] or
      Map.get(filter, "currency") not in ["USD", "VES"]
  end

  defp currency_clarification_question do
    "Para comparar precios con seguridad, confirmame si el monto esta en USD o en bolivares."
  end

  defp normalize_decimal_string(value) do
    case parse_decimal(value) do
      %Decimal{} = decimal -> {:ok, Decimal.to_string(decimal, :normal)}
      nil -> {:error, :invalid_price_filter}
    end
  end

  defp normalize_optional_decimal_string(nil), do: {:ok, nil}
  defp normalize_optional_decimal_string(""), do: {:ok, nil}
  defp normalize_optional_decimal_string(value), do: normalize_decimal_string(value)

  defp parse_decimal(value) when is_binary(value) do
    value =
      value
      |> String.trim()
      |> String.replace(~r/[^\d,.]/, "")
      |> String.replace(",", ".")

    case Decimal.parse(value) do
      {decimal, ""} -> decimal
      _other -> nil
    end
  end

  defp parse_decimal(value) when is_integer(value), do: Decimal.new(value)
  defp parse_decimal(value) when is_float(value), do: Decimal.from_float(value)
  defp parse_decimal(_value), do: nil

  defp normalize_required_evidence(values) when is_list(values) do
    {:ok,
     values
     |> Enum.map(&string_value/1)
     |> Enum.filter(&(&1 in @required_evidence))
     |> Enum.uniq()
     |> Enum.take(length(@required_evidence))}
  end

  defp normalize_required_evidence(_values), do: {:error, :invalid_required_evidence}

  defp normalize_answer_kind(%{"answer_kind" => kind}, _completion_mode)
       when kind in @answer_kinds,
       do: kind

  defp normalize_answer_kind(_envelope, "answer_now"), do: "simple"
  defp normalize_answer_kind(_envelope, "needs_clarification"), do: "clarification"
  defp normalize_answer_kind(_envelope, "needs_evidence"), do: "grounded"
  defp normalize_answer_kind(_envelope, "cannot_answer_safely"), do: "clarification"

  defp normalize_turn_action(%{"turn_action" => action}, completion_mode, needs_tools)
       when action in @turn_actions do
    expected_action = turn_action_from_completion_mode(completion_mode, needs_tools)

    cond do
      completion_mode in ["answer_now", "needs_clarification", "cannot_answer_safely"] ->
        expected_action

      completion_mode == "needs_evidence" and action in ["answer_now", "needs_clarification"] ->
        expected_action

      true ->
        action
    end
  end

  defp normalize_turn_action(_envelope, completion_mode, needs_tools),
    do: turn_action_from_completion_mode(completion_mode, needs_tools)

  defp turn_action_from_completion_mode("answer_now", _needs_tools), do: "answer_now"

  defp turn_action_from_completion_mode("needs_clarification", _needs_tools),
    do: "needs_clarification"

  defp turn_action_from_completion_mode("cannot_answer_safely", _needs_tools),
    do: "needs_clarification"

  defp turn_action_from_completion_mode("needs_evidence", true), do: "tool_assessment"
  defp turn_action_from_completion_mode("needs_evidence", false), do: "needs_final_answer"
  defp turn_action_from_completion_mode(_completion_mode, _needs_tools), do: "needs_final_answer"

  defp completion_mode_from_turn_action("answer_now"), do: "answer_now"
  defp completion_mode_from_turn_action("needs_clarification"), do: "needs_clarification"
  defp completion_mode_from_turn_action(_turn_action), do: "needs_evidence"

  defp visible_answer_text(action, answer_text, envelope, fallback_key)
       when action in ["answer_now", "needs_clarification"] do
    case answer_text do
      "" -> envelope |> Map.get(fallback_key) |> string_value() |> String.slice(0, 700)
      text -> String.slice(text, 0, 700)
    end
  end

  defp visible_answer_text(_action, _answer_text, envelope, fallback_key) do
    envelope
    |> Map.get(fallback_key)
    |> string_value()
    |> String.slice(0, 700)
  end

  defp normalize_catalog_intent(intent, _completion_mode) when intent in @catalog_intents,
    do: intent

  defp normalize_catalog_intent(_intent, "answer_now"), do: "none"
  defp normalize_catalog_intent(_intent, "needs_clarification"), do: "follow_up"
  defp normalize_catalog_intent(_intent, "needs_evidence"), do: "product_discovery"
  defp normalize_catalog_intent(_intent, _completion_mode), do: "other"

  defp normalize_ranking_strategy(strategy) when strategy in @ranking_strategies, do: strategy
  defp normalize_ranking_strategy(_strategy), do: "relevance"

  defp legacy_catalog_intent("simple"), do: "none"
  defp legacy_catalog_intent("comparison"), do: "product_comparison"
  defp legacy_catalog_intent("clarification"), do: "follow_up"
  defp legacy_catalog_intent(_answer_kind), do: "product_discovery"

  defp legacy_ranking_strategy("comparison"), do: "neutral_comparison"
  defp legacy_ranking_strategy(_answer_kind), do: "relevance"

  defp legacy_required_evidence("comparison"), do: ["product_match", "price"]
  defp legacy_required_evidence("grounded"), do: ["product_match"]
  defp legacy_required_evidence(_answer_kind), do: []

  defp normalize_legacy_final_effort("high"), do: "high"
  defp normalize_legacy_final_effort(_effort), do: "medium"

  defp normalize_limit(value) when is_integer(value),
    do: value |> max(1) |> min(@max_product_refs)

  defp normalize_limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> normalize_limit(integer)
      _other -> @max_product_refs
    end
  end

  defp normalize_limit(_value), do: @max_product_refs

  defp string_value(value) when is_binary(value), do: String.trim(value)
  defp string_value(value) when is_atom(value), do: Atom.to_string(value)
  defp string_value(value) when is_integer(value), do: Integer.to_string(value)
  defp string_value(value) when is_float(value), do: Float.to_string(value)
  defp string_value(_value), do: ""

  defp query_value(value) do
    value
    |> string_value()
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

  defp legacy_tool_goal([]), do: "none"
  defp legacy_tool_goal([%{tool: tool} | _rest]), do: tool

  defp safe_tool_plan(tool_plan) when is_list(tool_plan) do
    Enum.map(tool_plan, fn %{tool: tool, arguments: arguments} ->
      %{"tool" => tool, "arguments" => arguments}
    end)
  end

  defp safe_price_filter(nil), do: %{}
  defp safe_price_filter(price_filter) when is_map(price_filter), do: price_filter

  defp tool_plan_schema do
    %{
      "type" => "array",
      "maxItems" => length(@planner_tools),
      "description" =>
        "Campo legado para herramientas server-side. En OpenRouter duty-separated usa turn_action=tool_assessment y deja este arreglo vacio.",
      "items" => %{
        "type" => "object",
        "additionalProperties" => false,
        "properties" => %{
          "tool" => %{
            "type" => "string",
            "enum" => @planner_tools,
            "description" => "Nombre de herramienta legado permitido para compatibilidad."
          },
          "query" => %{
            "type" => "string",
            "description" => "Busqueda corta y corregida para search_products."
          },
          "limit" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => @max_product_refs,
            "description" => "Cantidad maxima de productos a recuperar en el camino legado."
          }
        },
        "required" => ["tool"]
      }
    }
  end
end
