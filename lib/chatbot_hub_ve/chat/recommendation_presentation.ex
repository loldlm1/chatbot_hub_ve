defmodule ChatbotHubVe.Chat.RecommendationPresentation do
  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.RAG.Citation
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @modes ~w(none related recommended)
  @max_cards 5
  @contract_metadata_key "recommendation_presentation"
  @public_card_fields ~w(title url image_url currency price in_stock available purchasable)

  @type t :: %{
          required(:mode) => String.t(),
          required(:selected_citation_keys) => [String.t()]
        }

  def response_format do
    %{
      "type" => "json_schema",
      "json_schema" => %{
        "name" => "assistant_answer",
        "strict" => true,
        "schema" => %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" => %{
            "answer_text" => %{
              "type" => "string",
              "description" =>
                "Respuesta visible al cliente en espanol, texto plano, sin Markdown ni claves de cita."
            },
            "card_mode" => %{
              "type" => "string",
              "enum" => @modes,
              "description" =>
                "none si no hay producto adecuado, related para alternativas, recommended para recomendaciones exactas."
            },
            "selected_citation_keys" => %{
              "type" => "array",
              "maxItems" => @max_cards,
              "items" => %{"type" => "string"},
              "description" =>
                "Claves internas de los productos realmente presentados, en el mismo orden de la respuesta."
            }
          },
          "required" => ["answer_text", "card_mode", "selected_citation_keys"]
        }
      }
    }
  end

  def normalize_response(%Response{tool_calls: [_ | _]} = response, _context),
    do: {:ok, response, none()}

  def normalize_response(%Response{} = response, context) do
    with {:ok, answer_text, requested_presentation} <- answer_parts(response) do
      presentation = validate_presentation(requested_presentation, context)

      {:ok,
       %{
         response
         | content: answer_text,
           metadata:
             Map.put(response.metadata || %{}, @contract_metadata_key, internal_map(presentation))
       }, presentation}
    end
  end

  def public_grounding_metadata(nil, _presentation), do: %{}

  def public_grounding_metadata(%RAGContext{} = context, presentation) do
    citations = selected_citations(context, presentation)

    %{
      "retrieval_mode" => context.retrieval_mode,
      "live_facts_status" => context.live_facts_status,
      "trace_public_id" => context.trace_public_id,
      "presentation" => %{"mode" => presentation.mode},
      "citations" => Enum.map(citations, &public_card_map/1)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] end)
    |> Map.new()
  end

  def none, do: %{mode: "none", selected_citation_keys: []}

  defp answer_parts(%Response{metadata: metadata, content: content} = response)
       when is_map(metadata) do
    case metadata[@contract_metadata_key] do
      %{} = presentation ->
        answer_from_metadata(content, presentation)

      _other ->
        answer_from_content(response)
    end
  end

  defp answer_parts(%Response{} = response), do: answer_from_content(response)

  defp answer_from_metadata(content, presentation) do
    with {:ok, answer_text} <- normalize_answer_text(content) do
      {:ok, answer_text, requested_presentation(presentation)}
    end
  end

  defp answer_from_content(%Response{provider: "openrouter", content: content}) do
    with {:ok, %{} = envelope} <- Jason.decode(content),
         {:ok, answer_text} <- normalize_answer_text(envelope["answer_text"]) do
      {:ok, answer_text, requested_presentation(envelope)}
    else
      _error ->
        {:error, Error.invalid_response("Assistant answer contract is invalid")}
    end
  end

  defp answer_from_content(%Response{content: content}) do
    with {:ok, answer_text} <- normalize_answer_text(content) do
      {:ok, answer_text, none()}
    end
  end

  defp normalize_answer_text(content) when is_binary(content) do
    case String.trim(content) do
      "" -> {:error, Error.invalid_response("Assistant answer text is missing")}
      answer_text -> {:ok, answer_text}
    end
  end

  defp normalize_answer_text(_content),
    do: {:error, Error.invalid_response("Assistant answer text is invalid")}

  defp requested_presentation(source) when is_map(source) do
    %{
      mode: source["card_mode"] || source[:card_mode] || source["mode"] || source[:mode],
      selected_citation_keys:
        source["selected_citation_keys"] || source[:selected_citation_keys] || []
    }
  end

  defp validate_presentation(%{mode: "none"}, _context), do: none()

  defp validate_presentation(%{mode: mode, selected_citation_keys: keys}, %RAGContext{} = context)
       when mode in ["related", "recommended"] and is_list(keys) do
    keys =
      keys
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()
      |> Enum.take(@max_cards)

    valid_keys = MapSet.new(Enum.map(context.citations, & &1.key))

    if keys != [] and Enum.all?(keys, &MapSet.member?(valid_keys, &1)) do
      %{mode: mode, selected_citation_keys: keys}
    else
      none()
    end
  end

  defp validate_presentation(_presentation, _context), do: none()

  defp selected_citations(%RAGContext{} = context, %{selected_citation_keys: keys}) do
    citations_by_key = Map.new(context.citations, &{&1.key, &1})

    keys
    |> Enum.map(&Map.get(citations_by_key, &1))
    |> Enum.filter(&match?(%Citation{}, &1))
  end

  defp public_card_map(%Citation{} = citation) do
    citation
    |> Citation.to_map()
    |> Map.take(@public_card_fields)
  end

  defp internal_map(presentation) do
    %{
      "mode" => presentation.mode,
      "selected_citation_keys" => presentation.selected_citation_keys
    }
  end
end
