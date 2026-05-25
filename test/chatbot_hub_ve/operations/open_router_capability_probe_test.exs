defmodule ChatbotHubVe.Operations.OpenRouterCapabilityProbeTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Operations.OpenRouterCapabilityProbe

  test "dry run reports safe request-shape matrix without raw prompt content" do
    assert {:ok, reports} =
             OpenRouterCapabilityProbe.dry_run(model: "openai/gpt-oss-120b")

    assert Enum.map(reports, & &1.scenario) == OpenRouterCapabilityProbe.scenarios()
    assert Enum.all?(reports, &(&1.status == "dry_run"))

    tools_structured = Enum.find(reports, &(&1.scenario == "tools_structured"))
    assert tools_structured.response_format_sent == true
    assert tools_structured.structured_outputs_sent == true
    assert tools_structured.tools_sent == true
    assert tools_structured.tool_choice_sent == true
    assert tools_structured.tool_choice_value == "auto"
    assert tools_structured.parallel_tool_calls_sent == false
    assert tools_structured.provider_require_parameters == true
    assert tools_structured.max_tokens == 320

    final_tool_choice_none =
      Enum.find(reports, &(&1.scenario == "final_structured_tool_choice_none"))

    assert final_tool_choice_none.response_format_sent == true
    assert final_tool_choice_none.structured_outputs_sent == true
    assert final_tool_choice_none.tools_sent == false
    assert final_tool_choice_none.tool_choice_sent == true
    assert final_tool_choice_none.tool_choice_value == "none"

    parallel_false = Enum.find(reports, &(&1.scenario == "tools_parallel_false"))
    assert parallel_false.tools_sent == true
    assert parallel_false.parallel_tool_calls_sent == true

    refute inspect(reports) =~ "Busca un producto"
    refute inspect(reports) =~ "Responde solo"
  end

  test "can dry-run one scenario with explicit model fallbacks" do
    assert {:ok, [report]} =
             OpenRouterCapabilityProbe.dry_run(
               scenario: "tools_only",
               model: "openai/gpt-5.4-nano",
               models: ["openai/gpt-5.4-nano", "openai/gpt-oss-120b"]
             )

    assert report.scenario == "tools_only"
    assert report.model == "openai/gpt-5.4-nano"
    assert report.models == ["openai/gpt-5.4-nano", "openai/gpt-oss-120b"]
    assert report.tools_sent == true
    assert report.response_format_sent == false
  end
end
