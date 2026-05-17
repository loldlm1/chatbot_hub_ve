defmodule ChatbotHubVe.Chat.PlannerDecision do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response

  @answer_kinds ~w(simple grounded comparison clarification)
  @tool_goals ~w(none search_products get_product_context get_live_facts)
  @final_efforts ~w(low medium)

  def answer_kinds, do: @answer_kinds
  def tool_goals, do: @tool_goals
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
            "answer_kind" => %{"type" => "string", "enum" => @answer_kinds},
            "needs_tool" => %{"type" => "boolean"},
            "tool_goal" => %{"type" => "string", "enum" => @tool_goals},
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
            "needs_tool",
            "tool_goal",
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
      "needs_tool" => decision.needs_tool,
      "tool_goal" => decision.tool_goal,
      "needs_clarification" => decision.needs_clarification,
      "recommended_final_effort" => decision.recommended_final_effort,
      "normalized_query" => decision.normalized_query
    }
  end

  def direct_default do
    %{
      answer_kind: "grounded",
      needs_tool: false,
      tool_goal: "none",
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
      _error ->
        {:error,
         Error.invalid_response("Assistant planner contract is invalid", %{
           "contract_failure" => "invalid_planner_contract"
         })}
    end
  end

  defp decode(_content),
    do:
      {:error,
       Error.invalid_response("Assistant planner contract is invalid", %{
         "contract_failure" => "invalid_planner_contract"
       })}

  defp validate(%{
         "answer_kind" => answer_kind,
         "needs_tool" => needs_tool,
         "tool_goal" => tool_goal,
         "needs_clarification" => needs_clarification,
         "recommended_final_effort" => recommended_final_effort,
         "normalized_query" => normalized_query
       })
       when answer_kind in @answer_kinds and is_boolean(needs_tool) and
              tool_goal in @tool_goals and is_boolean(needs_clarification) and
              recommended_final_effort in @final_efforts and is_binary(normalized_query) do
    cond do
      needs_tool and tool_goal == "none" ->
        {:error, :tool_goal_required}

      not needs_tool and tool_goal != "none" ->
        {:error, :tool_goal_not_allowed}

      true ->
        {:ok,
         %{
           answer_kind: answer_kind,
           needs_tool: needs_tool,
           tool_goal: tool_goal,
           needs_clarification: needs_clarification,
           recommended_final_effort: recommended_final_effort,
           normalized_query: normalized_query |> String.trim() |> String.slice(0, 180)
         }}
    end
  end

  defp validate(_envelope), do: {:error, :invalid_shape}
end
