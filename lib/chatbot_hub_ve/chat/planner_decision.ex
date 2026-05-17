defmodule ChatbotHubVe.Chat.PlannerDecision do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Tools

  @answer_kinds ~w(simple grounded comparison clarification)
  @final_efforts ~w(low medium)
  @max_product_refs 5

  def answer_kinds, do: @answer_kinds
  def final_efforts, do: @final_efforts

  def response_format do
    tool_names = Tools.registered_names()

    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "assistant_turn_plan",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" => %{
            "answer_kind" => %{"type" => "string", "enum" => @answer_kinds},
            "needs_tools" => %{"type" => "boolean"},
            "tool_plan" => %{
              "type" => "array",
              "maxItems" => Tools.registered_count(),
              "items" => %{
                "type" => "object",
                "additionalProperties" => false,
                "properties" => %{
                  "tool" => %{"type" => "string", "enum" => tool_names},
                  "query" => %{
                    "type" => "string",
                    "description" =>
                      "Busqueda corta y corregida para search_products; vacio para otras herramientas."
                  },
                  "limit" => %{
                    "type" => "integer",
                    "minimum" => 1,
                    "maximum" => @max_product_refs
                  },
                  "external_id" => %{
                    "type" => "string",
                    "description" =>
                      "external_id del producto para get_product_context; vacio si no aplica."
                  },
                  "products" => %{
                    "type" => "array",
                    "maxItems" => @max_product_refs,
                    "items" => %{
                      "type" => "object",
                      "additionalProperties" => false,
                      "properties" => %{
                        "external_id" => %{"type" => "string"},
                        "sku" => %{"type" => "string"}
                      }
                    },
                    "description" => "Productos para get_live_facts; vacio si no aplica."
                  }
                },
                "required" => ["tool"]
              }
            },
            "needs_clarification" => %{"type" => "boolean"},
            "recommended_final_effort" => %{"type" => "string", "enum" => @final_efforts},
            "normalized_query" => %{
              "type" => "string",
              "description" =>
                "Consulta corta normalizada en espanol venezolano, corrigiendo typos probables sin inventar productos."
            }
          },
          "required" => [
            "answer_kind",
            "needs_tools",
            "tool_plan",
            "needs_clarification",
            "recommended_final_effort",
            "normalized_query"
          ]
        }
      }
    }
  end

  def from_response(%Response{content: content}), do: decode(content)

  def safe_metadata(decision) when is_map(decision) do
    %{
      "answer_kind" => decision.answer_kind,
      "needs_tool" => decision.needs_tools,
      "needs_tools" => decision.needs_tools,
      "tool_goal" => legacy_tool_goal(decision.tool_plan),
      "tool_plan" => safe_tool_plan(decision.tool_plan),
      "needs_clarification" => decision.needs_clarification,
      "recommended_final_effort" => decision.recommended_final_effort,
      "normalized_query" => decision.normalized_query
    }
  end

  def direct_default do
    %{
      answer_kind: "grounded",
      needs_tools: false,
      tool_plan: [],
      needs_clarification: false,
      recommended_final_effort: "low",
      normalized_query: ""
    }
  end

  defp decode(content) when is_binary(content) do
    with {:ok, envelope} <- Jason.decode(content),
         {:ok, decision} <- validate(envelope) do
      {:ok, decision}
    else
      {:error, %Jason.DecodeError{}} ->
        invalid_contract_error("invalid_json")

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
              recommended_final_effort in @final_efforts and is_binary(normalized_query) do
    normalized_query = normalized_query |> String.trim() |> String.slice(0, 180)

    with {:ok, tool_plan} <- normalize_tool_plan(tool_plan, normalized_query) do
      {:ok,
       %{
         answer_kind: answer_kind,
         needs_tools: tool_plan != [],
         tool_plan: tool_plan,
         needs_clarification: needs_clarification,
         recommended_final_effort: recommended_final_effort,
         normalized_query: normalized_query
       }}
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
              recommended_final_effort in @final_efforts and is_binary(normalized_query) do
    normalized_query = normalized_query |> String.trim() |> String.slice(0, 180)

    with {:ok, tool_plan} <- legacy_tool_plan(needs_tool, tool_goal, normalized_query) do
      {:ok,
       %{
         answer_kind: answer_kind,
         needs_tools: tool_plan != [],
         tool_plan: tool_plan,
         needs_clarification: needs_clarification,
         recommended_final_effort: recommended_final_effort,
         normalized_query: normalized_query
       }}
    end
  end

  defp validate(_envelope), do: {:error, :invalid_shape}

  defp normalize_tool_plan(tool_plan, normalized_query) do
    cond do
      length(tool_plan) > Tools.registered_count() ->
        {:error, :too_many_tools}

      true ->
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
          {:ok, normalized, _seen} -> {:ok, normalized}
          error -> error
        end
    end
  end

  defp normalize_tool_request(%{"tool" => "search_products"} = request, normalized_query) do
    query =
      request
      |> Map.get("query")
      |> string_value()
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

  defp normalize_tool_request(%{"tool" => "get_product_context"} = request, _normalized_query) do
    external_id = request |> Map.get("external_id") |> string_value()

    if external_id == "" do
      {:skip, :external_id_required}
    else
      {:ok,
       %{
         tool: "get_product_context",
         arguments: %{"external_id" => String.slice(external_id, 0, 255)}
       }}
    end
  end

  defp normalize_tool_request(%{"tool" => "get_live_facts"} = request, _normalized_query) do
    products = normalize_products(request["products"])

    if products == [] do
      {:skip, :products_required}
    else
      {:ok, %{tool: "get_live_facts", arguments: %{"products" => products}}}
    end
  end

  defp normalize_tool_request(%{"tool" => tool}, _normalized_query) when is_binary(tool) do
    if Tools.allowed_name?(tool), do: {:error, :invalid_tool_shape}, else: {:error, :unknown_tool}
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
    if Tools.allowed_name?(tool),
      do: {:error, :legacy_tool_args_missing},
      else: {:error, :unknown_tool}
  end

  defp legacy_tool_plan(_needs_tool, _tool_goal, _normalized_query),
    do: {:error, :invalid_legacy_tool_plan}

  defp normalize_limit(value) when is_integer(value),
    do: value |> max(1) |> min(@max_product_refs)

  defp normalize_limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> normalize_limit(integer)
      _other -> @max_product_refs
    end
  end

  defp normalize_limit(_value), do: @max_product_refs

  defp normalize_products(products) when is_list(products) do
    products
    |> Enum.take(@max_product_refs)
    |> Enum.filter(&is_map/1)
    |> Enum.map(fn product ->
      %{
        "external_id" => string_value(product["external_id"] || product[:external_id]),
        "sku" => string_value(product["sku"] || product[:sku])
      }
      |> Enum.reject(fn {_key, value} -> value == "" end)
      |> Map.new()
    end)
    |> Enum.reject(&(&1 == %{}))
  end

  defp normalize_products(_products), do: []

  defp string_value(value) when is_binary(value), do: String.trim(value)
  defp string_value(_value), do: ""

  defp legacy_tool_goal([]), do: "none"
  defp legacy_tool_goal([%{tool: tool} | _rest]), do: tool

  defp safe_tool_plan(tool_plan) when is_list(tool_plan) do
    Enum.map(tool_plan, fn %{tool: tool, arguments: arguments} ->
      %{"tool" => tool, "arguments" => arguments}
    end)
  end
end
