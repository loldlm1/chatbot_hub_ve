defmodule AgenticAssistantPlatformVe.LLM.ToolsTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Tools

  test "exposes only read-only initial tools" do
    names = Tools.all() |> Enum.map(& &1.name)

    assert names == ["search_catalog", "get_product_context"]

    mutable_terms = ["cart", "checkout", "order", "reserve", "mutation"]
    refute Enum.any?(names, &contains_any?(&1, mutable_terms))
  end

  test "keeps legacy search_products registered for non-native compatibility" do
    assert "search_products" in Tools.registered_names()
    assert "search_catalog" in Tools.registered_names()
  end

  test "can include live facts only when explicitly enabled" do
    names = Tools.all(live_facts_enabled: true) |> Enum.map(& &1.name)
    assert "get_live_facts" in names
  end

  test "registered current tools do not expose mutable commerce actions" do
    names = Tools.registered_names()
    mutable_terms = ["cart", "checkout", "order", "reserve", "mutation"]

    assert "search_products" in names
    assert "search_catalog" in names
    assert "get_product_context" in names
    refute Enum.any?(names, &contains_any?(&1, mutable_terms))
  end

  test "search_catalog keeps generalized semantic query guidance" do
    tool = Enum.find(Tools.all(), &(&1.name == "search_catalog"))
    query = tool.parameters["properties"]["query"]

    assert tool.description =~ "read-only"
    assert tool.description =~ "ambito actual"
    assert query["description"] =~ "Busqueda semantica corta"
    assert query["description"] =~ "intencion del cliente, restricciones, problema, uso"
    assert query["description"] =~ "compatibilidad y preferencias de presupuesto"
    assert query["description"] =~ "destinatario"
    refute tool.description =~ "boda"
    refute tool.description =~ "tenant actual"
    refute inspect(tool.parameters) =~ "recommendation_context"
  end

  defp contains_any?(value, terms) do
    value = String.downcase(value)
    Enum.any?(terms, &String.contains?(value, &1))
  end
end
