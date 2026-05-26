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
          "limit" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => 5,
            "description" =>
              "Cantidad maxima de productos candidatos a recuperar; usa pocos resultados para mantener evidencia compacta."
          },
          "price_filter" => %{
            "type" => "object",
            "additionalProperties" => false,
            "description" =>
              "Filtro numerico de precio solo cuando el cliente dio monto y moneda clara; para economico/barato sin monto usa ranking_strategy.",
            "properties" => %{
              "operator" => %{
                "type" => "string",
                "enum" => ["none", "lt", "lte", "gt", "gte", "eq", "between"],
                "description" => "Comparador numerico. Usa none cuando no existe un monto claro."
              },
              "amount" => %{
                "type" => "string",
                "description" => "Monto principal como texto decimal normalizado."
              },
              "amount_max" => %{
                "type" => "string",
                "description" => "Monto maximo solo para operator=between."
              },
              "currency" => %{
                "type" => "string",
                "enum" => ["USD", "VES"],
                "description" => "Moneda clara del monto: USD o VES."
              },
              "currency_source" => %{
                "type" => "string",
                "enum" => ["explicit", "inferred", "ambiguous", "none"],
                "description" =>
                  "Origen de la moneda. Si es ambiguous, pide aclaracion antes de llamar la herramienta."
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
            ],
            "description" =>
              "Ordenamiento deseado: relevancia, mas economico, mas costoso, mejor valor o comparacion neutral."
          },
          "availability_required" => %{
            "type" => "boolean",
            "description" =>
              "Verdadero si el cliente pidio disponibilidad, stock o poder comprar/usar ahora."
          },
          "required_evidence" => %{
            "type" => "array",
            "maxItems" => 6,
            "description" =>
              "Tipos de evidencia que deben estar presentes para sostener la respuesta.",
            "items" => %{
              "type" => "string",
              "enum" => [
                "product_match",
                "price",
                "comparable_price",
                "currency",
                "availability",
                "policy"
              ],
              "description" => "Tipo de evidencia requerida por el turno."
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
          "query" => %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => 300,
            "description" => "Busqueda semantica corta para el catalogo local sincronizado."
          },
          "limit" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => 5,
            "description" => "Cantidad maxima de productos a recuperar."
          }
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
          "external_id" => %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => 255,
            "description" => "Identificador externo exacto de un producto recuperado previamente."
          }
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
            "description" =>
              "Lista de productos recuperados para consultar hechos volatiles server-side.",
            "items" => %{
              "type" => "object",
              "additionalProperties" => false,
              "properties" => %{
                "external_id" => %{
                  "type" => "string",
                  "maxLength" => 255,
                  "description" => "Identificador externo exacto del producto."
                },
                "sku" => %{
                  "type" => "string",
                  "maxLength" => 255,
                  "description" => "SKU exacto del producto cuando este disponible."
                }
              }
            }
          }
        }
      }
    })
  end
end
