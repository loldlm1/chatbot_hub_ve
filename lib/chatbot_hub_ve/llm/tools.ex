defmodule ChatbotHubVe.LLM.Tools do
  alias ChatbotHubVe.LLM.Tool

  def all(opts \\ []) do
    tools = [search_catalog(), get_product_context()]

    if Keyword.get(opts, :live_facts_enabled, false) do
      tools ++ [get_live_facts()]
    else
      tools
    end
  end

  def registered do
    [search_products() | all(live_facts_enabled: true)]
    |> Enum.uniq_by(& &1.name)
  end

  def registered_count, do: length(registered())

  def names(opts \\ []) do
    opts
    |> all()
    |> Enum.map(& &1.name)
  end

  def registered_names do
    Enum.map(registered(), & &1.name)
  end

  def openrouter_tools(opts \\ []) do
    opts
    |> all()
    |> Enum.map(&Tool.to_openrouter/1)
  end

  def allowed_name?(name) when is_binary(name),
    do: name in registered_names()

  def allowed_name?(_name), do: false

  defp search_catalog do
    Tool.new!(%{
      name: "search_catalog",
      description:
        "Busca productos read-only del catalogo conectado del tenant actual. Usa query como una busqueda semantica normalizada que preserve intencion, restricciones, problema, uso, destinatario, compatibilidad y presupuesto del cliente cuando existan. Las solicitudes amplias de recomendacion son validas: busca con una query general util antes de pedir datos adicionales. Usa price_filter solo con monto numerico y moneda explicita o inferida con alta confianza. Palabras vagas como economico, barato, premium o mejor valor deben afectar query/ranking, no crear filtros numericos. Si el cliente da un monto sin moneda y no es claro si significa USD o VES, pide aclaracion antes de llamar esta herramienta.",
      parameters: %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["query"],
        "properties" => %{
          "query" => %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => 300,
            "description" =>
              "Busqueda semantica corta, corregida y util para el catalogo. Preserva la intencion del cliente, restricciones, problema, uso, destinatario, compatibilidad y preferencias de presupuesto cuando existan."
          },
          "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 5},
          "price_filter" => %{
            "type" => "object",
            "additionalProperties" => false,
            "properties" => %{
              "operator" => %{
                "type" => "string",
                "enum" => ["none", "lt", "lte", "gt", "gte", "eq", "between"]
              },
              "amount" => %{"type" => "string"},
              "amount_max" => %{"type" => "string"},
              "currency" => %{"type" => "string", "enum" => ["USD", "VES"]},
              "currency_source" => %{
                "type" => "string",
                "enum" => ["explicit", "inferred", "ambiguous", "none"]
              }
            }
          },
          "ranking_strategy" => %{
            "type" => "string",
            "enum" => [
              "relevance",
              "cheapest",
              "most_expensive",
              "best_value",
              "neutral_comparison"
            ]
          },
          "availability_required" => %{"type" => "boolean"},
          "required_evidence" => %{
            "type" => "array",
            "maxItems" => 6,
            "items" => %{
              "type" => "string",
              "enum" => [
                "product_match",
                "price",
                "comparable_price",
                "currency",
                "availability",
                "policy"
              ]
            }
          }
        }
      }
    })
  end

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
