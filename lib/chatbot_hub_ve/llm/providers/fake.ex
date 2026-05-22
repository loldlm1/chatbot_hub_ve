defmodule ChatbotHubVe.LLM.Providers.Fake do
  @behaviour ChatbotHubVe.LLM.Provider

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.Usage

  @provider "fake"
  @default_content "Gracias por escribir. Puedo ayudarte con preguntas sobre productos y la tienda. Para stock, precios, envios, devoluciones o politicas necesito consultar informacion conectada en una siguiente fase, asi que no voy a inventar esos datos. Cuentame que producto estas buscando o que duda tienes y te oriento con gusto."

  @impl true
  def complete(%Request{} = request, opts) do
    case simulated_error(request, opts) do
      nil ->
        content = bounded_content(request)
        usage = Usage.estimate(request.messages, content)

        Response.new(%{
          content: content,
          provider: @provider,
          model: request.model || "fake:test",
          usage: usage,
          latency_ms: 0,
          metadata:
            %{"deterministic" => true}
            |> Map.merge(recommendation_metadata(request))
        })

      type ->
        {:error, Error.new(type)}
    end
  end

  @impl true
  def stream(%Request{} = request, opts) do
    case complete(request, opts) do
      {:ok, %Response{} = response} ->
        events =
          [StreamEvent.started(%{"provider" => @provider})] ++
            delta_events(response.content) ++
            [StreamEvent.completed(response)]

        {:ok, events}

      {:error, %Error{} = error} ->
        {:error, error}
    end
  end

  defp simulated_error(%Request{} = request, opts) do
    Keyword.get(opts, :simulate_error) ||
      request.metadata["simulate_error"] ||
      request.metadata[:simulate_error]
  end

  defp bounded_content(%Request{} = request) do
    max_characters =
      request.max_output_tokens
      |> normalize_max_output_tokens()
      |> Kernel.*(4)

    request
    |> grounded_content()
    |> String.slice(0, max_characters)
  end

  defp grounded_content(%Request{} = request) do
    cond do
      request.metadata["task"] == "session_compaction" ->
        compacted_content(request)

      request.metadata["workflow_phase"] == "planner" ->
        planner_content(request)

      true ->
        grounded_answer_content(request)
    end
  end

  defp planner_content(%Request{} = request) do
    latest = latest_user_message(request)
    normalized = normalize_text(latest)

    cond do
      greeting_or_close?(normalized) ->
        planner_json(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "Hola, dime que necesitas y te ayudo.",
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        })

      ambiguous_price_without_currency?(normalized) ->
        planner_json(%{
          "completion_mode" => "needs_clarification",
          "catalog_intent" => "price_filter",
          "normalized_query" => latest |> String.slice(0, 180),
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => true,
          "clarification_question" => "Cuando dices ese monto, te refieres a USD o a bolivares?",
          "simple_answer_text" => "",
          "price_filter" => price_filter(normalized, "ambiguous"),
          "ranking_strategy" => ranking_strategy(normalized),
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        })

      product_intent?(normalized) ->
        planner_json(%{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => catalog_intent(normalized),
          "normalized_query" => latest |> String.slice(0, 180),
          "needs_tools" => true,
          "tool_plan" => [
            %{
              "tool" => "search_products",
              "query" => latest |> String.slice(0, 180),
              "limit" => 5
            }
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => price_filter(normalized, "explicit"),
          "ranking_strategy" => ranking_strategy(normalized),
          "required_evidence" => required_evidence(normalized),
          "recommended_final_effort" => final_effort(normalized)
        })

      true ->
        planner_json(%{
          "completion_mode" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" =>
            "No tengo suficiente informacion conectada para afirmar eso. Dame un dato concreto y sigo.",
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        })
    end
  end

  defp grounded_answer_content(%Request{} = request) do
    citations = get_in(request.metadata, ["grounding", "citations"]) || []

    case citations do
      [%{"title" => title} = citation | _rest] ->
        url = citation["url"]
        link_text = if is_binary(url), do: " Puedes verlo aqui: #{url}.", else: ""

        "Encontre una opcion relacionada: #{title}.#{link_text} Si quieres, puedo ayudarte a comparar caracteristicas. Solo confirmare precio o stock cuando la informacion conectada este disponible."

      _other ->
        @default_content
    end
  end

  defp compacted_content(%Request{} = request) do
    source =
      request.messages
      |> Enum.map_join("\n", & &1.content)
      |> String.slice(0, 900)

    Jason.encode!(%{
      "summary_text" => "Resumen compacto de prueba: #{source}",
      "stable_customer_intent" => "Continuar la conversacion con contexto previo redactado.",
      "known_constraints" => ["Usar solo informacion redactada disponible."],
      "products_discussed" => [],
      "negative_catalog_findings" => [],
      "unresolved_questions" => [],
      "safe_alternatives" => [],
      "decisions_already_made" => [],
      "stale_or_dropped_context" => [],
      "handoff_notes_for_next_turn" => ["Mantener continuidad sin inventar datos."]
    })
  end

  defp latest_user_message(%Request{} = request) do
    request.messages
    |> Enum.reverse()
    |> Enum.find_value("", fn
      %{role: "user", content: content} when is_binary(content) -> content
      _message -> nil
    end)
  end

  defp planner_json(attrs) do
    attrs
    |> Enum.reject(fn {_key, value} -> value in [nil, %{}] end)
    |> Map.new()
    |> Jason.encode!()
  end

  defp normalize_text(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
    |> String.downcase()
  end

  defp greeting_or_close?(text) do
    Regex.match?(
      ~r/^\s*(?:hola|buenas|buenos dias|buenas tardes|gracias|ok|listo)\s*[.!?]*\s*$/u,
      text
    )
  end

  defp product_intent?(text) do
    Regex.match?(
      ~r/\b(?:busco|buscar|recomiend|compar|precio|precios|barat|econom|costoso|premium|stock|disponible|producto|opcion|alternativa|zapato|martillo|poceta|cargador|juguete|ropa)\b/u,
      text
    )
  end

  defp catalog_intent(text) do
    cond do
      Regex.match?(
        ~r/\b(?:menos|mayor|mas de|por debajo|por encima|barat|econom|precio|precios)\b/u,
        text
      ) ->
        "price_filter"

      Regex.match?(~r/\bcompar/u, text) ->
        "product_comparison"

      Regex.match?(~r/\b(?:recomiend|opcion|alternativa)\b/u, text) ->
        "product_recommendation"

      true ->
        "product_discovery"
    end
  end

  defp ranking_strategy(text) do
    cond do
      Regex.match?(~r/\b(?:mejor valor|calidad precio)\b/u, text) -> "best_value"
      Regex.match?(~r/\b(?:costoso|premium|mayor|mas caro)\b/u, text) -> "most_expensive"
      Regex.match?(~r/\b(?:barat|econom|menos|por debajo)\b/u, text) -> "cheapest"
      Regex.match?(~r/\bcompar/u, text) -> "neutral_comparison"
      true -> "relevance"
    end
  end

  defp required_evidence(text) do
    []
    |> maybe_add_evidence(product_intent?(text), "product_match")
    |> maybe_add_evidence(price_intent?(text), "price")
    |> maybe_add_evidence(Regex.match?(~r/\bcompar/u, text), "comparable_price")
    |> Enum.reverse()
  end

  defp maybe_add_evidence(evidence, true, value), do: [value | evidence]
  defp maybe_add_evidence(evidence, _condition, _value), do: evidence

  defp final_effort(text) do
    if Regex.match?(~r/\b(?:compar|mejor valor|compatib|segur)\b/u, text),
      do: "high",
      else: "medium"
  end

  defp price_intent?(text),
    do:
      Regex.match?(
        ~r/\b(?:precio|precios|barat|econom|costoso|premium|menos|mayor|cuesta)\b/u,
        text
      )

  defp ambiguous_price_without_currency?(text) do
    price_intent?(text) and Regex.match?(~r/\b\d+(?:[,.]\d+)?\b/u, text) and
      not Regex.match?(~r/\b(?:usd|dolar|dolares|ves|bs|bolivar|bolivares)\b|\$/u, text)
  end

  defp price_filter(text, currency_source) do
    with amount when is_binary(amount) <- price_amount(text),
         operator when is_binary(operator) <- price_operator(text) do
      %{
        "operator" => operator,
        "amount" => amount,
        "currency" => price_currency(text),
        "currency_source" => currency_source
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()
    else
      _other -> %{}
    end
  end

  defp price_amount(text) do
    case Regex.run(~r/\b(\d+(?:[,.]\d+)?)\b/u, text) do
      [_match, amount] -> String.replace(amount, ",", ".")
      _other -> nil
    end
  end

  defp price_operator(text) do
    cond do
      Regex.match?(~r/\b(?:menos|menor|por debajo|barat|econom)\b/u, text) -> "lte"
      Regex.match?(~r/\b(?:mayor|mas de|por encima|costoso|premium|mas caro)\b/u, text) -> "gte"
      price_intent?(text) -> "lte"
      true -> nil
    end
  end

  defp price_currency(text) do
    cond do
      Regex.match?(~r/\b(?:usd|dolar|dolares)\b|\$/u, text) -> "USD"
      Regex.match?(~r/\b(?:ves|bs|bolivar|bolivares)\b/u, text) -> "VES"
      true -> nil
    end
  end

  defp recommendation_metadata(%Request{} = request) do
    citations = get_in(request.metadata, ["grounding", "citations"]) || []

    case citations do
      [%{} = citation | _rest] ->
        %{
          "recommendation_presentation" => %{
            "mode" => "related",
            "selected_products" => [
              %{
                "external_id" => citation["external_id"],
                "sku" => citation["sku"]
              }
              |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
              |> Map.new()
            ]
          }
        }

      _other ->
        %{
          "recommendation_presentation" => %{
            "mode" => "none",
            "selected_products" => []
          }
        }
    end
  end

  defp normalize_max_output_tokens(value) when is_integer(value) and value > 0, do: value
  defp normalize_max_output_tokens(_value), do: 240

  defp delta_events(content) do
    content
    |> String.split(~r/(\s+)/, include_captures: true, trim: true)
    |> Enum.map(&StreamEvent.delta/1)
  end
end
