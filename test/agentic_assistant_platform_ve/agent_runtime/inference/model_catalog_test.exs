defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalogTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalog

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
