defmodule ChatbotHubVe.LLM.ToolsTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.LLM.Tools

  test "exposes only read-only initial tools" do
    names = Tools.all() |> Enum.map(& &1.name)

    assert names == ["search_catalog", "get_product_context"]
    refute Enum.any?(names, &String.contains?(&1, "checkout"))
    refute Enum.any?(names, &String.contains?(&1, "cart"))
    refute Enum.any?(names, &String.contains?(&1, "order"))
  end

  test "keeps legacy search_products registered for non-native compatibility" do
    assert "search_products" in Tools.registered_names()
    assert "search_catalog" in Tools.registered_names()
  end

  test "can include live facts only when explicitly enabled" do
    names = Tools.all(live_facts_enabled: true) |> Enum.map(& &1.name)
    assert "get_live_facts" in names
  end

  test "search_catalog keeps generalized semantic query guidance" do
    tool = Enum.find(Tools.all(), &(&1.name == "search_catalog"))
    query = tool.parameters["properties"]["query"]

    assert tool.description =~ "busqueda semantica normalizada"
    assert tool.description =~ "intencion, restricciones, problema, uso"
    assert tool.description =~ "compatibilidad y presupuesto"
    assert tool.description =~ "solicitudes amplias de recomendacion son validas"
    assert tool.description =~ "antes de pedir datos adicionales"
    assert query["description"] =~ "Busqueda semantica corta"
    assert query["description"] =~ "destinatario"
    refute tool.description =~ "boda"
    refute inspect(tool.parameters) =~ "recommendation_context"
  end
end
