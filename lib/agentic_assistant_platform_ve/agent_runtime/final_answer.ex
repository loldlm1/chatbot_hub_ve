defmodule AgenticAssistantPlatformVe.AgentRuntime.FinalAnswer do
  @moduledoc "Strict final-answer validation against server-held run references and commerce facts."
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Response
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation

  def validate(content, context) when is_binary(content) and byte_size(content) <= 65_536 do
    with {:ok,
          %{"answer_text" => text, "card_mode" => mode, "selected_citation_keys" => keys} =
            envelope} <- Jason.decode(content),
         true <-
           map_size(envelope) == 3 and is_binary(text) and String.valid?(text) and
             String.length(text) in 1..2_000,
         true <-
           mode in ["none", "related", "recommended"] and is_list(keys) and length(keys) <= 5,
         true <- length(Enum.uniq(keys)) == length(keys),
         true <- (mode == "none" and keys == []) or (mode != "none" and keys != []),
         true <-
           Enum.all?(keys, fn key ->
             match?({:ok, _}, Ecto.UUID.cast(key)) and
               Enum.any?(context.citations, &(&1.key == key))
           end),
         true <- Enum.all?(context.citations, &(not String.contains?(text, &1.key))),
         response = %Response{content: content, provider: "native", model: "storefront"},
         {:ok, normalized, presentation} <-
           RecommendationPresentation.normalize_response(response, context) do
      {:ok,
       %{
         content: normalized.content,
         grounding: RecommendationPresentation.public_grounding_metadata(context, presentation)
       }}
    else
      _ -> {:error, :invalid_answer}
    end
  rescue
    _ -> {:error, :invalid_answer}
  end

  def validate(_, _), do: {:error, :invalid_answer}
end
