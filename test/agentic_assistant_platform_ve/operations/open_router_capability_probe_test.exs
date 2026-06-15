defmodule AgenticAssistantPlatformVe.Operations.OpenRouterCapabilityProbeTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Operations.OpenRouterCapabilityProbe

  test "dry run reports safe request-shape matrix without raw prompt content" do
    assert {:ok, reports} =
             OpenRouterCapabilityProbe.dry_run(model: "openai/gpt-oss-120b")

    assert Enum.map(reports, & &1.scenario) == OpenRouterCapabilityProbe.scenarios()
    assert Enum.all?(reports, &(&1.status == "dry_run"))

    tools_only = Enum.find(reports, &(&1.scenario == "tools_only"))
    assert tools_only.response_format_sent == false
    assert tools_only.structured_outputs_sent == false
    assert tools_only.tools_sent == true
    assert tools_only.tool_choice_sent == true
    assert tools_only.tool_choice_value == "auto"
    assert tools_only.parallel_tool_calls_sent == false
    assert tools_only.max_tokens == 320

    tools_require_parameters = Enum.find(reports, &(&1.scenario == "tools_require_parameters"))
    assert tools_require_parameters.tools_sent == true
    assert tools_require_parameters.provider_require_parameters == true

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
