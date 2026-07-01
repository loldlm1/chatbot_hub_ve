defmodule AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry do
  @moduledoc """
  Registry for workflow-builder schema definitions.

  Phase 60 keeps the current planner and final-answer schemas app-managed while
  allowing future workflow-owned schemas to be normalized from source-bundle
  metadata.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation

  @planner_source_ref "AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0"
  @answer_source_ref "AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0"

  def app_managed_definitions do
    [
      planner_definition!(),
      final_answer_definition!()
    ]
  end

  def app_managed_schema_refs do
    %{"items" => Enum.map(app_managed_definitions(), &SchemaDefinition.to_ref/1)}
  end

  def fetch_app_managed(name) when is_binary(name) do
    app_managed_definitions()
    |> Enum.find(&(&1.name == name))
    |> case do
      %SchemaDefinition{} = definition -> {:ok, definition}
      nil -> {:error, :schema_ref_not_found}
    end
  end

  def fetch_app_managed(_name), do: {:error, :schema_ref_not_found}

  def definitions_from_sidecar(%{"schema_definitions" => definitions})
      when is_list(definitions) do
    definitions
    |> Enum.reduce_while({:ok, []}, fn definition_attrs, {:ok, definitions} ->
      case normalize_sidecar_definition(definition_attrs) do
        {:ok, definition} -> {:cont, {:ok, [definition | definitions]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, definitions} -> {:ok, Enum.reverse(definitions)}
      {:error, reason} -> {:error, reason}
    end
  end

  def definitions_from_sidecar(%{}), do: {:ok, app_managed_definitions()}
  def definitions_from_sidecar(_sidecar), do: {:error, :invalid_sidecar}

  defp normalize_sidecar_definition(%{"source" => "app_managed", "name" => name}) do
    fetch_app_managed(name)
  end

  defp normalize_sidecar_definition(%{"source" => "workflow_owned"} = attrs) do
    SchemaDefinition.from_schema(attrs)
  end

  defp normalize_sidecar_definition(_attrs), do: {:error, :invalid_schema_definition}

  defp planner_definition! do
    PlannerDecision.response_format()
    |> SchemaDefinition.from_response_format(
      source_ref: @planner_source_ref,
      routeable_fields: [
        "turn_action",
        "evidence_gap",
        "capability_gap_category",
        "planner_stage_echo",
        "evidence_judgement",
        "query_revision.reason"
      ],
      audit_projection: "planner_safe_metadata"
    )
    |> unwrap!()
  end

  defp final_answer_definition! do
    RecommendationPresentation.response_format()
    |> SchemaDefinition.from_response_format(
      source_ref: @answer_source_ref,
      audit_projection: "final_answer_public_metadata"
    )
    |> unwrap!()
  end

  defp unwrap!({:ok, definition}), do: definition

  defp unwrap!({:error, reason}) do
    raise ArgumentError, "invalid app-managed schema definition: #{inspect(reason)}"
  end
end
