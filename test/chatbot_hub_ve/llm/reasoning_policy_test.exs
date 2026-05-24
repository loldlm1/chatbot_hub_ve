defmodule ChatbotHubVe.LLM.ReasoningPolicyTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.ReasoningPolicy

  test "maps chat and compaction scenarios to bounded efforts" do
    assert ReasoningPolicy.for(:simple_chat) == %{effort: "low", exclude: false}
    assert ReasoningPolicy.for(:planner) == %{effort: "medium", exclude: false}
    assert ReasoningPolicy.for(:grounded_answer) == %{effort: "low", exclude: false}
    assert ReasoningPolicy.for(:product_comparison) == %{effort: "medium", exclude: false}
    assert ReasoningPolicy.for(:session_compaction) == %{effort: "medium", exclude: false}
    assert ReasoningPolicy.for(:compaction_repair) == %{effort: "high", exclude: false}
  end

  test "validates provider reasoning policy before request build" do
    assert {:ok, %{effort: "medium", exclude: false}} =
             ReasoningPolicy.validate(%{"effort" => "medium"})

    assert {:ok, %{effort: "medium", exclude: true}} =
             ReasoningPolicy.validate(%{"effort" => "medium", "exclude" => true})

    assert {:error, %Error{type: :configuration_error}} =
             ReasoningPolicy.validate(%{"effort" => "extreme"})
  end
end
