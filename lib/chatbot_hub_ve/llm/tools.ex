defmodule ChatbotHubVe.LLM.Tools do
  alias ChatbotHubVe.LLM.Tool

  def all(opts \\ []) do
    tools = [search_products(), get_product_context()]

    if Keyword.get(opts, :live_facts_enabled, false) do
      tools ++ [get_live_facts()]
    else
      tools
    end
  end

  def openrouter_tools(opts \\ []) do
    opts
    |> all()
    |> Enum.map(&Tool.to_openrouter/1)
  end

  def allowed_name?(name) when is_binary(name),
    do: name in Enum.map(all(live_facts_enabled: true), & &1.name)

  def allowed_name?(_name), do: false

  defp search_products do
    Tool.new!(%{
      name: "search_products",
      description: "Busca productos del catalogo local sincronizado para el tenant actual.",
      parameters: %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["query"],
        "properties" => %{
          "query" => %{"type" => "string", "minLength" => 1, "maxLength" => 300},
          "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 5}
        }
      }
    })
  end

  defp get_product_context do
    Tool.new!(%{
      name: "get_product_context",
      description: "Obtiene contexto publico y seguro de un producto recuperado por external_id.",
      parameters: %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["external_id"],
        "properties" => %{
          "external_id" => %{"type" => "string", "minLength" => 1, "maxLength" => 255}
        }
      }
    })
  end

  defp get_live_facts do
    Tool.new!(%{
      name: "get_live_facts",
      description:
        "Consulta hechos volatiles de productos seleccionados usando credenciales server-side confiables.",
      parameters: %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["products"],
        "properties" => %{
          "products" => %{
            "type" => "array",
            "minItems" => 1,
            "maxItems" => 5,
            "items" => %{
              "type" => "object",
              "additionalProperties" => false,
              "properties" => %{
                "external_id" => %{"type" => "string", "maxLength" => 255},
                "sku" => %{"type" => "string", "maxLength" => 255}
              }
            }
          }
        }
      }
    })
  end
end
