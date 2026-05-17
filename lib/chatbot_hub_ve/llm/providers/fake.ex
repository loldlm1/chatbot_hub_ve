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
    if request.metadata["task"] == "session_compaction" do
      compacted_content(request)
    else
      grounded_answer_content(request)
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
