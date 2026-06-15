defmodule AgenticAssistantPlatformVe.LLM.Providers.Fake do
  @behaviour AgenticAssistantPlatformVe.LLM.Provider

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.LLM.Usage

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
      request.metadata["agent_memory_task"] == "memory_validation" ->
        memory_validation_content(request)

      request.metadata["agent_memory_task"] == "memory_derivation" ->
        memory_derivation_content(request)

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
          "turn_action" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "answer_text" => "Hola, dime que necesitas y te ayudo.",
          "tool_objective" => "",
          "evidence_gap" => "none"
        })

      ambiguous_price_without_currency?(normalized) ->
        planner_json(%{
          "turn_action" => "needs_clarification",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => latest |> String.slice(0, 180),
          "answer_text" => "Cuando dices ese monto, te refieres a USD o a bolivares?",
          "tool_objective" => "",
          "evidence_gap" => "price_or_stock_needed"
        })

      product_intent?(normalized) ->
        planner_json(%{
          "turn_action" => "tool_assessment",
          "catalog_intent" => catalog_intent(normalized),
          "normalized_query" => latest |> String.slice(0, 180),
          "answer_text" => "",
          "tool_objective" => latest |> String.slice(0, 240),
          "evidence_gap" => "catalog_needed"
        })

      true ->
        planner_json(%{
          "turn_action" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "answer_text" =>
            "No tengo suficiente informacion conectada para afirmar eso. Dame un dato concreto y sigo.",
          "tool_objective" => "",
          "evidence_gap" => "none"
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

  defp memory_derivation_content(%Request{} = request) do
    event_refs = request.metadata["memory_event_refs"] || []

    user_event = Enum.find(event_refs, &match?(%{"event_type" => "user_message"}, &1))
    assistant_event = Enum.find(event_refs, &match?(%{"event_type" => "assistant_message"}, &1))
    negative_event = Enum.find(event_refs, &match?(%{"event_type" => "negative_finding"}, &1))

    Jason.encode!(%{
      "observations" => maybe_memory_item(user_event, "user_stated"),
      "assistant_commitments" => maybe_memory_item(assistant_event, "assistant_commitment"),
      "negative_findings" => maybe_memory_item(negative_event, "negative_finding"),
      "candidate_conclusions" => conclusion_items(user_event, assistant_event),
      "peer_card_entries" => peer_card_items(user_event),
      "contradictions" => []
    })
  end

  defp maybe_memory_item(nil, _kind), do: []

  defp maybe_memory_item(%{} = event_ref, "user_stated") do
    [
      %{
        "observation_type" => "user_stated",
        "level" => "explicit",
        "content" => "User stated: #{safe_event_content(event_ref)}",
        "confidence" => "high"
      }
      |> put_source_refs(event_ref)
    ]
  end

  defp maybe_memory_item(%{} = event_ref, "assistant_commitment") do
    [
      %{
        "content" => "Assistant committed: #{safe_event_content(event_ref)}",
        "confidence" => "high"
      }
      |> put_source_refs(event_ref)
    ]
  end

  defp maybe_memory_item(%{} = event_ref, "negative_finding") do
    [
      %{
        "finding_type" => "unavailable_or_unverified",
        "content" => "Negative finding: #{safe_event_content(event_ref)}",
        "confidence" => "medium"
      }
      |> put_source_refs(event_ref)
    ]
  end

  defp conclusion_items(%{} = user_event, %{} = assistant_event) do
    [
      %{
        "conclusion_type" => "current_state",
        "content" =>
          "Conversation has a user request and an assistant commitment to continue it.",
        "confidence" => "medium",
        "source_event_ids" => source_ids(user_event, assistant_event, "event_id"),
        "source_message_ids" => source_ids(user_event, assistant_event, "source_message_ids"),
        "source_start_sequence" => source_start_sequence(user_event, assistant_event),
        "source_end_sequence" => source_end_sequence(user_event, assistant_event)
      }
    ]
  end

  defp conclusion_items(_user_event, _assistant_event), do: []

  defp peer_card_items(%{} = user_event) do
    [
      %{
        "entry_type" => "preference",
        "content" =>
          "Remember this redacted user request for continuity: #{safe_event_content(user_event)}",
        "confidence" => "medium"
      }
      |> put_source_refs(user_event)
    ]
  end

  defp peer_card_items(_user_event), do: []

  defp put_source_refs(item, %{} = event_ref) do
    item
    |> Map.put("source_event_ids", List.wrap(event_ref["event_id"]))
    |> Map.put("source_message_ids", List.wrap(event_ref["source_message_ids"]) |> List.flatten())
    |> maybe_put_source_sequence("source_start_sequence", event_ref)
    |> maybe_put_source_sequence("source_end_sequence", event_ref)
  end

  defp maybe_put_source_sequence(item, key, event_ref) do
    case event_ref[key] do
      value when is_integer(value) and value > 0 -> Map.put(item, key, value)
      _value -> item
    end
  end

  defp source_ids(first, second, "event_id") do
    [first["event_id"], second["event_id"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp source_ids(first, second, "source_message_ids") do
    [first["source_message_ids"], second["source_message_ids"]]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp source_start_sequence(first, second) do
    [first["source_start_sequence"], second["source_start_sequence"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  defp source_end_sequence(first, second) do
    [first["source_end_sequence"], second["source_end_sequence"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  defp safe_event_content(%{"content_redacted" => content}) when is_binary(content) do
    content
    |> String.trim()
    |> String.slice(0, 260)
  end

  defp safe_event_content(_event_ref), do: "redacted event"

  defp memory_validation_content(%Request{} = request) do
    candidates = request.metadata["memory_validation_candidates"] || []

    Jason.encode!(%{
      "decisions" => Enum.map(candidates, &memory_validation_decision/1)
    })
  end

  defp memory_validation_decision(%{} = candidate) do
    content = candidate["content"] |> to_string() |> normalize_text()
    risk_category = validation_risk_category(candidate)
    status = validation_status(content)

    %{
      "candidate_ref" => candidate["candidate_ref"],
      "status" => status,
      "risk_category" => risk_category,
      "reason" => validation_reason(status),
      "source_event_ids" => List.wrap(candidate["source_event_ids"]),
      "source_message_ids" => List.wrap(candidate["source_message_ids"])
    }
  end

  defp validation_status(content) do
    cond do
      Regex.match?(~r/\b(?:utiles escolares|escolar|cuaderno|lapiz|boligrafo|morral)\b/u, content) ->
        "unsupported"

      Regex.match?(~r/\b(?:ambiguous|ambiguo|ambigua|no claro)\b/u, content) ->
        "ambiguous"

      Regex.match?(~r/\b(?:contradice|contradiction|conflicto)\b/u, content) ->
        "contradicted"

      true ->
        "supported"
    end
  end

  defp validation_reason("unsupported"), do: "unsupported_topic_drift"
  defp validation_reason("ambiguous"), do: "ambiguous_source_support"
  defp validation_reason("contradicted"), do: "contradicted_by_source"
  defp validation_reason("supported"), do: "supported_by_cited_events"

  defp validation_risk_category(%{"risk_category" => risk_category})
       when risk_category in [
              "topic_change",
              "durable_preference",
              "contradiction",
              "commitment",
              "current_intent",
              "negative_finding"
            ],
       do: risk_category

  defp validation_risk_category(_candidate), do: "current_intent"

  defp latest_user_message(%Request{} = request) do
    request.messages
    |> Enum.reverse()
    |> Enum.find_value("", fn
      %{role: "user", content: content} when is_binary(content) -> content
      _message -> nil
    end)
  end

  defp planner_json(attrs) do
    %{
      "current_intent" => "",
      "follow_up_reference" => "",
      "context_layers_used" => [],
      "planner_stage_echo" => "",
      "tool_activity_text" => "",
      "evidence_judgement" => "not_applicable",
      "query_revision" => %{"reason" => "none", "revised_query" => ""},
      "evidence_fit_reason" => ""
    }
    |> Map.merge(attrs)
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
