defmodule AgenticAssistantPlatformVe.Chat.AnswerClaims do
  @moduledoc """
  Conservative signal extractor for high-risk visible answer claims.

  The extractor keeps raw answer text out of returned metadata. It reports only
  categories, polarity, safe normalized values, and counts.
  """

  alias AgenticAssistantPlatformVe.Chat.MoneyAmount

  @version "answer_claims_v2"
  @money_amount_pattern ~S/(?:[0-9]{1,3}(?:[.,][0-9]{3})+(?:[.,][0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)/

  @price_terms ~w(precio precios cuesta cuestan costo costos vale valen sale salen)
  @stock_terms ~w(stock existencia existencias inventario queda quedan)
  @availability_terms ~w(disponible disponibles tenemos tienen hay)
  @purchasability_terms ~w(comprar compralo comprala comprarlo comprarla compra carrito agregar agregalo agregala agregarlo agregarla anadir anadelo anadela anadirlo anadirla reservar reservalo reservala reservarlo reservarla reserva reservas pedido pedidos checkout)
  @delivery_terms ~w(envio envios delivery entrega entregas despacho despachos llega llegan)
  @returns_terms ~w(devolucion devoluciones retorno retornos cambio cambios)
  @warranty_terms ~w(garantia garantias)
  @payment_terms ~w(pago pagos transferencia tarjeta efectivo zelle paypal binance movil)
  @policy_terms ~w(politica politicas horario horarios condiciones terminos)

  @currency_terms ~w(usd us$ $ dolares dolar ves bs bolivares bolivar)

  @type claim :: %{
          required(String.t()) => String.t() | non_neg_integer() | [map()]
        }

  def extract(answer_text) when is_binary(answer_text) do
    normalized = normalize_text(answer_text)
    polarity = polarity(normalized)

    claims =
      []
      |> Kernel.++(price_claims(normalized, polarity))
      |> maybe_add("stock", normalized, @stock_terms, polarity)
      |> maybe_add_availability(normalized, polarity)
      |> maybe_add("purchasability", normalized, @purchasability_terms, polarity)
      |> maybe_add("delivery", normalized, @delivery_terms, polarity)
      |> maybe_add("returns", normalized, @returns_terms, polarity)
      |> maybe_add("warranty", normalized, @warranty_terms, polarity)
      |> maybe_add("payment_method", normalized, @payment_terms, polarity)
      |> maybe_add("store_policy", normalized, @policy_terms, polarity)
      |> merge_duplicate_claims()

    %{
      "version" => @version,
      "claim_count" => length(claims),
      "claim_categories" => Enum.map(claims, & &1["category"]),
      "claims" => claims
    }
  end

  def extract(_answer_text), do: extract("")

  def safe_metadata(%{"claims" => claims} = report) when is_list(claims) do
    %{
      "answer_claims_version" => report["version"] || @version,
      "claim_count" => report["claim_count"] || length(claims),
      "claim_categories" => report["claim_categories"] || Enum.map(claims, & &1["category"]),
      "claim_kinds" => safe_claim_kinds(claims),
      "claim_kind_counts" => claim_kind_counts(claims),
      "claim_polarities" => polarity_counts(claims)
    }
  end

  def safe_metadata(_report) do
    %{
      "answer_claims_version" => @version,
      "claim_count" => 0,
      "claim_categories" => [],
      "claim_kinds" => [],
      "claim_kind_counts" => %{},
      "claim_polarities" => %{}
    }
  end

  def version, do: @version

  def capability_limitation_text?(answer_text) when is_binary(answer_text) do
    normalized = normalize_text(answer_text)

    capability_limitation?(normalized) and not completed_mutation_claim?(normalized)
  end

  def capability_limitation_text?(_answer_text), do: false

  defp price_claims(normalized, polarity) do
    values = money_values(normalized)

    cond do
      values != [] ->
        [claim("price", polarity, values)]

      contains_any?(normalized, @price_terms) ->
        [claim("price", polarity, [])]

      true ->
        []
    end
  end

  defp maybe_add(claims, category, normalized, terms, polarity) do
    if contains_any?(normalized, terms) do
      [claim(category, polarity, [], claim_kind(category, polarity, normalized)) | claims]
    else
      claims
    end
  end

  defp maybe_add_availability(claims, normalized, polarity) do
    cond do
      not contains_any?(normalized, @availability_terms) ->
        claims

      contextual_availability_only?(normalized) ->
        claims

      true ->
        [claim("availability", polarity, []) | claims]
    end
  end

  defp claim(category, polarity, values, kind \\ nil) do
    %{
      "category" => category,
      "claim_kind" => kind || claim_kind(category, polarity, ""),
      "polarity" => polarity,
      "values" => values,
      "value_count" => length(values)
    }
  end

  defp merge_duplicate_claims(claims) do
    claims
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn claim, acc ->
      category = claim["category"]

      Map.update(acc, category, claim, fn existing ->
        %{
          existing
          | "values" => Enum.uniq(existing["values"] ++ claim["values"]),
            "value_count" => length(Enum.uniq(existing["values"] ++ claim["values"]))
        }
      end)
    end)
    |> Map.values()
    |> Enum.sort_by(& &1["category"])
  end

  defp money_values(normalized) do
    normalized
    |> currency_before_amount()
    |> Kernel.++(amount_before_currency(normalized))
    |> maybe_add_bare_price_amount(normalized)
    |> Enum.uniq()
  end

  defp currency_before_amount(normalized) do
    Regex.compile!(
      "\\b(usd|us\\$|\\$|dolares|dolar|ves|bs|bolivares|bolivar)\\s*(#{@money_amount_pattern})\\b",
      "u"
    )
    |> Regex.scan(normalized, capture: :all_but_first)
    |> Enum.map(fn [currency, amount] ->
      %{
        "kind" => "currency_amount",
        "currency" => normalize_currency(currency),
        "amount" => normalize_amount(amount)
      }
    end)
    |> Enum.reject(&blank_amount?/1)
  end

  defp amount_before_currency(normalized) do
    Regex.compile!(
      "\\b(#{@money_amount_pattern})\\s*(usd|dolares|dolar|ves|bs|bolivares|bolivar)\\b",
      "u"
    )
    |> Regex.scan(normalized, capture: :all_but_first)
    |> Enum.map(fn [amount, currency] ->
      %{
        "kind" => "currency_amount",
        "currency" => normalize_currency(currency),
        "amount" => normalize_amount(amount)
      }
    end)
    |> Enum.reject(&blank_amount?/1)
  end

  defp maybe_add_bare_price_amount(values, normalized) do
    if values == [] and contains_any?(normalized, @price_terms) do
      Regex.compile!("\\b#{@money_amount_pattern}\\b", "u")
      |> Regex.scan(normalized)
      |> Enum.map(fn [amount] ->
        %{
          "kind" => "amount",
          "currency" => nil,
          "amount" => normalize_amount(amount)
        }
      end)
      |> Enum.reject(&blank_amount?/1)
    else
      values
    end
  end

  defp blank_amount?(%{"amount" => amount}), do: amount in [nil, ""]

  defp polarity(normalized) do
    cond do
      limitation?(normalized) -> "limitation"
      negative?(normalized) -> "negative"
      true -> "positive"
    end
  end

  defp limitation?(normalized) do
    Regex.match?(
      ~r/\b(no puedo confirmar|no puedo recomendar|no dispongo|no tengo evidencia|no tengo informacion|falta evidencia|sin evidencia|sin informacion|necesito consultar|debo consultar|hay que confirmar|debes confirmar|sugiero confirmar|consulta con la tienda|revisa con la tienda|no esta confirmado|no esta confirmada)\b/u,
      normalized
    ) or
      Regex.match?(
        ~r/\b(sin inventar|solo confirmare|confirmar con evidencia|cuando la informacion conectada este disponible|confirma (?:stock|precio|precios|disponibilidad|envio|garantia|pago))\b/u,
        normalized
      )
  end

  defp capability_limitation?(normalized) do
    Regex.match?(
      ~r/\b(?:no puedo|no tengo acceso|no estoy habilitado|no gestiono|no realizo|no proceso|actualmente no puedo|por ahora no puedo)\b.{0,100}\b(?:carrito|compr(?:a|ar)|pago|pagar|checkout|pedido|reserva|reservar|anadir|agregar)\b/u,
      normalized
    ) or
      Regex.match?(
        ~r/\b(?:carrito|compr(?:a|ar)|pago|pagar|checkout|pedido|reserva|reservar|anadir|agregar)\b.{0,100}\b(?:no esta disponible|no esta habilitado|no puedo|solo puedo ayudarte|puedo ayudarte a (?:elegir|recomendar|comparar|revisar))\b/u,
        normalized
      ) or
      Regex.match?(
        ~r/\b(?:no puedo|no tengo acceso|no estoy habilitado|no gestiono|no realizo|no proceso|actualmente no puedo|por ahora no puedo)\b.{0,100}\b(?:cambiar|modificar|actualizar|editar|ajustar)\b.{0,80}\b(?:precio|precios|producto|productos|catalogo)\b/u,
        normalized
      ) or
      Regex.match?(
        ~r/\b(?:precio|precios|producto|productos|catalogo)\b.{0,80}\b(?:no esta disponible|no esta habilitado|no puedo|solo puedo ayudarte|puedo ayudarte a (?:elegir|recomendar|comparar|revisar))\b/u,
        normalized
      )
  end

  defp completed_mutation_claim?(normalized) do
    Regex.match?(
      ~r/\b(?:ya (?:lo |la |te )?(?:agregue|anadi|reserve|compre)|he (?:agregado|anadido|reservado|comprado)|quedo? list[oa] para pagar|checkout listo|pedido creado|compra completada|pago procesado)\b/u,
      normalized
    ) or
      Regex.match?(
        ~r/\b(?:ya (?:lo |la |te )?(?:cambie|modifique|actualice|edite|ajuste)|he (?:cambiado|modificado|actualizado|editado|ajustado)|precio (?:cambiado|modificado|actualizado|editado|ajustado)|precio listo|producto (?:cambiado|modificado|actualizado|editado|ajustado))\b/u,
        normalized
      )
  end

  defp negative?(normalized) do
    Regex.match?(
      ~r/\b(no hay|sin stock|agotado|agotada|agotados|agotadas|no disponible|no disponibles|no se puede comprar|no es comprable)\b/u,
      normalized
    )
  end

  defp contains_any?(normalized, terms) do
    Enum.any?(terms, fn term ->
      if term in @currency_terms do
        String.contains?(normalized, term)
      else
        Regex.match?(~r/\b#{Regex.escape(term)}\b/u, normalized)
      end
    end)
  end

  defp contextual_availability_only?(normalized) do
    Regex.match?(
      ~r/\b(?:contexto|evidencia|informacion|catalogo)\s+disponible\b/u,
      normalized
    ) and
      not Regex.match?(
        ~r/\b(?:producto|productos|opcion|opciones|talla|tallas|stock|existencia|hay|tenemos|tienen|queda|quedan)\b/u,
        normalized
      )
  end

  defp claim_kind(_category, "limitation", _normalized), do: "limitation_wording"

  defp claim_kind("purchasability", _polarity, normalized) do
    if purchase_action_invitation?(normalized) do
      "purchase_action_invitation"
    else
      "grounded_purchasability_fact"
    end
  end

  defp claim_kind("store_policy", _polarity, _normalized), do: "store_policy_claim"

  defp claim_kind(category, _polarity, _normalized)
       when category in ["delivery", "returns", "warranty", "payment_method"],
       do: "store_service_claim"

  defp claim_kind(category, _polarity, _normalized)
       when category in ["price", "stock", "availability"],
       do: "grounded_fact_claim"

  defp claim_kind(_category, _polarity, _normalized), do: "other_claim"

  defp purchase_action_invitation?(normalized) do
    Regex.match?(
      ~r/\b(?:agrega(?:r)?(?:lo|la)?|anad(?:e|ir)(?:lo|la)?|compra(?:lo|la|rlo|rla)?\s+ahora|reserva(?:lo|la|rlo|rla)?|carrito|checkout|pedido|pedidos)\b/u,
      normalized
    )
  end

  defp normalize_currency("$"), do: "USD"
  defp normalize_currency("us$"), do: "USD"
  defp normalize_currency("usd"), do: "USD"
  defp normalize_currency("dolar"), do: "USD"
  defp normalize_currency("dolares"), do: "USD"
  defp normalize_currency("ves"), do: "VES"
  defp normalize_currency("bs"), do: "VES"
  defp normalize_currency("bolivar"), do: "VES"
  defp normalize_currency("bolivares"), do: "VES"
  defp normalize_currency(_currency), do: nil

  defp normalize_amount(amount), do: MoneyAmount.normalize(amount)

  defp normalize_text(value) when is_binary(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp polarity_counts(claims) do
    Enum.reduce(claims, %{}, fn claim, counts ->
      polarity = claim["polarity"] || "unknown"
      Map.update(counts, polarity, 1, &(&1 + 1))
    end)
  end

  defp safe_claim_kinds(claims) do
    claims
    |> Enum.map(& &1["claim_kind"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp claim_kind_counts(claims) do
    Enum.reduce(claims, %{}, fn claim, counts ->
      kind = claim["claim_kind"] || "unknown_claim"
      Map.update(counts, kind, 1, &(&1 + 1))
    end)
  end
end
