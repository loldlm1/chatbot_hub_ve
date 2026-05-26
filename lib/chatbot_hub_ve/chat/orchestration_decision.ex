defmodule ChatbotHubVe.Chat.OrchestrationDecision do
  @moduledoc """
  Strict stop-response contract for OpenRouter native tool orchestration.

  Native tool attempts can finish in two valid ways:

  - `finish_reason=tool_calls`: the provider response is driven by tool calls
    and content may be blank.
  - `finish_reason=stop`: content must be this compact JSON contract.

  The contract is internal routing/evidence guidance. It is not the final
  customer-facing answer schema.
  """

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  @turn_actions ~w(answer_now needs_final_answer needs_clarification tool_assessment)
  @evidence_statuses ~w(unknown sufficient partial insufficient)
  @recommendation_intents ~w(none recommend compare clarify answer_simple)
  @semantic_fits ~w(unknown strong weak none)
  @max_missing_information 8
  @max_text 700

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "native_orchestration_stop",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" => %{
            "turn_action" => %{
              "type" => "string",
              "enum" => @turn_actions,
              "description" =>
                "Siguiente accion interna. Para productos, recomendaciones, precios, disponibilidad, comparaciones o seguimiento de catalogo, usa tool_calls primero; no uses needs_clarification antes de buscar salvo monto sin moneda ambigua o intencion imposible de buscar."
            },
            "answer_text" => %{
              "type" => "string",
              "description" =>
                "Texto visible en espanol solo para answer_now o aclaracion simple; usa cadena vacia cuando la respuesta final la redactara otro intento."
            },
            "evidence_status" => %{
              "type" => "string",
              "enum" => @evidence_statuses,
              "description" =>
                "Estado interno de evidencia: unknown sin evaluacion, sufficient si sostiene la respuesta, partial si sirve con limites, insufficient si no alcanza."
            },
            "recommendation_intent" => %{
              "type" => "string",
              "enum" => @recommendation_intents,
              "description" =>
                "Intencion semantica del turno: none, recommend, compare, clarify o answer_simple."
            },
            "semantic_fit" => %{
              "type" => "string",
              "enum" => @semantic_fits,
              "description" =>
                "Que tan bien coincide la evidencia disponible con la solicitud del cliente."
            },
            "missing_information" => %{
              "type" => "array",
              "description" =>
                "Datos minimos faltantes para continuar, expresados como claves internas cortas.",
              "items" => %{
                "type" => "string",
                "description" => "Clave interna del dato faltante, por ejemplo budget_currency."
              }
            },
            "final_answer_guidance" => %{
              "type" => "string",
              "description" =>
                "Guia interna breve para el intento final; no se muestra literalmente al cliente y nunca debe pedir catalog_evidence, XML, JSON, herramientas ni contexto interno al usuario."
            },
            "should_answer_with_products" => %{
              "type" => "boolean",
              "description" =>
                "Verdadero si la respuesta final deberia seleccionar tarjetas de productos validados."
            }
          },
          "required" => [
            "turn_action",
            "answer_text",
            "evidence_status",
            "recommendation_intent",
            "semantic_fit",
            "missing_information",
            "final_answer_guidance",
            "should_answer_with_products"
          ]
        }
      }
    }
  end

  def normalize_response(%Response{tool_calls: [_ | _]}), do: {:tool_calls, nil}

  def normalize_response(%Response{} = response) do
    response
    |> Map.get(:content, "")
    |> decode()
    |> normalize()
  end

  def visible_answer(%{} = decision) do
    decision
    |> Map.get("answer_text", "")
    |> to_string()
    |> String.trim()
  end

  def audit_text(%{} = decision) do
    [
      decision["final_answer_guidance"],
      decision["answer_text"]
    ]
    |> Enum.find(fn value -> is_binary(value) and String.trim(value) != "" end)
    |> case do
      nil -> nil
      text -> text |> String.trim() |> String.slice(0, @max_text)
    end
  end

  defp decode(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, %{} = envelope} ->
        {:ok, envelope}

      _error ->
        {:error,
         Error.invalid_response("Native orchestration stop contract is invalid JSON", %{
           "contract_failure" => "invalid_native_orchestration_json"
         })}
    end
  end

  defp decode(_content) do
    {:error,
     Error.invalid_response("Native orchestration stop contract is invalid JSON", %{
       "contract_failure" => "invalid_native_orchestration_json"
     })}
  end

  defp normalize({:error, %Error{} = error}), do: {:error, error}

  defp normalize({:ok, %{} = envelope}) do
    with :ok <- require_fields(envelope),
         {:ok, turn_action} <- enum_value(envelope, "turn_action", @turn_actions),
         {:ok, evidence_status} <- enum_value(envelope, "evidence_status", @evidence_statuses),
         {:ok, recommendation_intent} <-
           enum_value(envelope, "recommendation_intent", @recommendation_intents),
         {:ok, semantic_fit} <- enum_value(envelope, "semantic_fit", @semantic_fits),
         {:ok, answer_text} <- string_value(envelope, "answer_text"),
         {:ok, final_answer_guidance} <- string_value(envelope, "final_answer_guidance"),
         {:ok, missing_information} <- string_list(envelope, "missing_information"),
         {:ok, should_answer_with_products} <-
           boolean_value(envelope, "should_answer_with_products") do
      {:ok,
       %{
         "turn_action" => turn_action,
         "answer_text" => answer_text,
         "evidence_status" => evidence_status,
         "recommendation_intent" => recommendation_intent,
         "semantic_fit" => semantic_fit,
         "missing_information" => missing_information,
         "final_answer_guidance" => final_answer_guidance,
         "should_answer_with_products" => should_answer_with_products
       }}
    end
  end

  defp require_fields(envelope) do
    missing =
      response_format()
      |> get_in(["json_schema", "schema", "required"])
      |> Enum.reject(&Map.has_key?(envelope, &1))

    if missing == [] do
      :ok
    else
      {:error,
       Error.invalid_response("Native orchestration stop contract is missing fields", %{
         "contract_failure" => "missing_native_orchestration_fields",
         "missing_fields" => missing
       })}
    end
  end

  defp enum_value(envelope, key, allowed) do
    case Map.get(envelope, key) do
      value when is_binary(value) ->
        if value in allowed do
          {:ok, value}
        else
          invalid_field(key)
        end

      _value ->
        invalid_field(key)
    end
  end

  defp invalid_field(key) do
    {:error,
     Error.invalid_response("Native orchestration stop contract has invalid #{key}", %{
       "contract_failure" => "invalid_native_orchestration_field",
       "field" => key
     })}
  end

  defp string_value(envelope, key) do
    case Map.get(envelope, key) do
      value when is_binary(value) ->
        {:ok, value |> String.trim() |> String.slice(0, @max_text)}

      _value ->
        {:error,
         Error.invalid_response("Native orchestration stop contract has invalid #{key}", %{
           "contract_failure" => "invalid_native_orchestration_field",
           "field" => key
         })}
    end
  end

  defp string_list(envelope, key) do
    case Map.get(envelope, key) do
      values when is_list(values) ->
        values =
          values
          |> Enum.filter(&is_binary/1)
          |> Enum.map(&String.slice(String.trim(&1), 0, 80))
          |> Enum.reject(&(&1 == ""))
          |> Enum.take(@max_missing_information)

        {:ok, values}

      _value ->
        {:error,
         Error.invalid_response("Native orchestration stop contract has invalid #{key}", %{
           "contract_failure" => "invalid_native_orchestration_field",
           "field" => key
         })}
    end
  end

  defp boolean_value(envelope, key) do
    case Map.get(envelope, key) do
      value when is_boolean(value) ->
        {:ok, value}

      _value ->
        {:error,
         Error.invalid_response("Native orchestration stop contract has invalid #{key}", %{
           "contract_failure" => "invalid_native_orchestration_field",
           "field" => key
         })}
    end
  end
end
