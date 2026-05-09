defmodule ChatbotHubVe.LLM.ToolsTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Tools

  test "exposes only read-only initial tools" do
    names = Tools.all() |> Enum.map(& &1.name)

    assert names == ["search_products", "get_product_context"]
    refute Enum.any?(names, &String.contains?(&1, "checkout"))
    refute Enum.any?(names, &String.contains?(&1, "cart"))
    refute Enum.any?(names, &String.contains?(&1, "order"))
  end

  test "can include live facts only when explicitly enabled" do
    names = Tools.all(live_facts_enabled: true) |> Enum.map(& &1.name)
    assert "get_live_facts" in names
  end
end
