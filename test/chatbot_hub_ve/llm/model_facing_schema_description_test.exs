defmodule ChatbotHubVe.LLM.ModelFacingSchemaDescriptionTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.OrchestrationDecision
  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.LLM.Tools

  test "structured response schemas describe every model-facing property" do
    response_formats = [
      PlannerDecision.response_format(),
      OrchestrationDecision.response_format(),
      RecommendationPresentation.response_format()
    ]

    for response_format <- response_formats do
      schema = get_in(response_format, ["json_schema", "schema"])
      assert_described_properties!(schema, get_in(response_format, ["json_schema", "name"]))
    end
  end

  test "OpenRouter tool schemas describe every model-facing parameter" do
    for %{"function" => %{"name" => name, "parameters" => parameters}} <-
          Tools.openrouter_tools(live_facts_enabled: true) do
      assert_described_properties!(parameters, name)
    end
  end

  defp assert_described_properties!(%{"properties" => properties} = schema, label)
       when is_map(properties) do
    for {property, spec} <- properties do
      assert useful_description?(spec),
             "#{label}.#{property} is missing a useful description"

      assert_described_properties!(spec, "#{label}.#{property}")
    end

    case schema["items"] do
      %{} = items -> assert_described_properties!(items, "#{label}[]")
      _items -> :ok
    end
  end

  defp assert_described_properties!(%{"items" => %{} = items}, label),
    do: assert_described_properties!(items, "#{label}[]")

  defp assert_described_properties!(_schema, _label), do: :ok

  defp useful_description?(%{"description" => description}) when is_binary(description) do
    description
    |> String.trim()
    |> String.length()
    |> Kernel.>=(20)
  end

  defp useful_description?(_spec), do: false
end
