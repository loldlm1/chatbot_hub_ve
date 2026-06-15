defmodule AgenticAssistantPlatformVe.LLM.ReasoningPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy

  test "maps chat and compaction scenarios to bounded efforts" do
    assert ReasoningPolicy.for(:simple_chat) == %{effort: "low", exclude: true}
    assert ReasoningPolicy.for(:planner) == %{effort: "medium", exclude: true}
    assert ReasoningPolicy.for(:grounded_answer) == %{effort: "low", exclude: true}
    assert ReasoningPolicy.for(:product_comparison) == %{effort: "medium", exclude: true}
    assert ReasoningPolicy.for(:session_compaction) == %{effort: "medium", exclude: true}
    assert ReasoningPolicy.for(:compaction_repair) == %{effort: "high", exclude: true}

    assert ReasoningPolicy.for(:planner, effort: "low") == %{effort: "low", exclude: true}
  end

  test "validates provider reasoning policy before request build" do
    assert {:ok, %{effort: "medium", exclude: true}} =
             ReasoningPolicy.validate(%{"effort" => "medium"})

    assert {:ok, %{effort: "medium", exclude: true}} =
             ReasoningPolicy.validate(%{"effort" => "medium", "exclude" => true})

    assert {:ok, %{effort: "medium", exclude: false}} =
             ReasoningPolicy.validate(%{"effort" => "medium", "exclude" => false})

    assert {:error, %Error{type: :configuration_error}} =
             ReasoningPolicy.validate(%{"effort" => "extreme"})
  end
end
