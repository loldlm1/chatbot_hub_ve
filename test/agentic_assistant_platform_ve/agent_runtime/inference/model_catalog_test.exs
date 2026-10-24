defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalogTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalog

  test "native OAuth capabilities enable exact choices without inferring missing capabilities" do
    model = %{
      "slug" => "gpt-6-luna",
      "visibility" => "list",
      "supports_parallel_tool_calls" => true,
      "supported_reasoning_levels" => [
        %{"effort" => "low"},
        %{"effort" => "max"},
        %{"effort" => "ultra"}
      ],
      "context_window" => 272_000
    }

    assert {:ok, %{model: "gpt-6-luna", reasoning: "low", context_window: 272_000}} =
             ModelCatalog.select([model], "gpt-6-luna", "low")

    assert {:ok, _} = ModelCatalog.select([model], "gpt-6-luna", "max")

    for effort <- ~w(none minimal ultra default) do
      advertised = Map.put(model, "reasoning_efforts", [effort])

      assert {:error, :unsupported_reasoning} =
               ModelCatalog.select([advertised], "gpt-6-luna", effort)
    end

    assert {:error, :unsupported_model} =
             ModelCatalog.select([Map.put(model, "visibility", "hide")], "gpt-6-luna", "low")

    for unsupported <- [
          Map.put(model, "supports_tools", false),
          Map.put(model, "supports_tools", "true"),
          Map.delete(model, "supports_parallel_tool_calls")
        ] do
      assert {:error, :unsupported_tools} =
               ModelCatalog.select([unsupported], "gpt-6-luna", "low")
    end

    for malformed <- [
          Map.put(model, "supported_reasoning_levels", "low"),
          Map.put(model, "reasoning_efforts", [%{"effort" => "low"}])
        ] do
      assert {:error, :unsupported_reasoning} =
               ModelCatalog.select([malformed], "gpt-6-luna", "low")
    end
  end

  test "exact account models and reasoning must be supported without substitution" do
    assert Code.ensure_loaded?(ModelCatalog)

    models = [
      %{
        "slug" => "gpt-6-luna",
        "reasoning_efforts" => ["low", "medium"],
        "supports_tools" => true,
        "context_window" => 32000
      }
    ]

    assert {:ok, selected} = ModelCatalog.select(models, "gpt-6-luna", "low")
    assert selected.model == "gpt-6-luna"
    assert selected.reasoning == "low"
    assert selected.context_window == 32000
    assert {:error, :unsupported_model} = ModelCatalog.select(models, "latest", "low")
    assert {:error, :unsupported_reasoning} = ModelCatalog.select(models, "gpt-6-luna", "high")

    assert {:error, :unsupported_tools} =
             ModelCatalog.select([%{"slug" => "gpt-6-luna"}], "gpt-6-luna", "low")
  end
end
