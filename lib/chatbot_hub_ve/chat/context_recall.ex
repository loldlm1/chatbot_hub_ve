defmodule ChatbotHubVe.Chat.ContextRecall do
  @moduledoc false

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.LLM.PromptBudget

  @default_top_k 2
  @default_token_cap 220
  @default_threshold 0.22
  @stopwords ~w(
    a al algo algun alguna algunas algunos ante como con contra cual cuando de del desde donde
    el ella ellas ellos en entre era eran es esa esas ese eso esos esta estas este esto estos fue
    ha hay la las le les lo los mas me mi mis muy no nos o para pero por porque que se si sin su
    sus te tengo tiene tienen tu tus un una unas uno unos y ya
  )

  def select(messages, latest_user_message, opts \\ [])

  def select(messages, %Message{} = latest_user_message, opts) when is_list(messages) do
    enabled = Keyword.get(opts, :enabled, false)
    recent_sequences = recent_sequences(Keyword.get(opts, :recent_messages, []))

    if enabled do
      fragments =
        messages
        |> Enum.reject(&MapSet.member?(recent_sequences, &1.sequence))
        |> Enum.reject(&(&1.sequence == latest_user_message.sequence))
        |> Enum.map(&score_fragment(&1, latest_user_message.content_redacted))
        |> Enum.filter(&(&1.score >= Keyword.get(opts, :threshold, @default_threshold)))
        |> Enum.sort_by(&{-&1.score, -&1.sequence})
        |> take_with_budget(
          Keyword.get(opts, :top_k, @default_top_k),
          Keyword.get(opts, :token_cap, @default_token_cap)
        )

      %{
        enabled: true,
        status: if(fragments == [], do: "empty", else: "used"),
        strategy: "lexical_overlap_v1",
        fragments: Enum.map(fragments, &safe_fragment/1),
        token_estimate:
          fragments
          |> Enum.map(&%{content_redacted: &1.content_redacted})
          |> PromptBudget.messages_tokens()
      }
    else
      %{enabled: false, status: "disabled", strategy: "lexical_overlap_v1", fragments: []}
    end
  end

  def select(_messages, _latest_user_message, _opts),
    do: %{enabled: false, status: "disabled", strategy: "lexical_overlap_v1", fragments: []}

  def prompt_text(%{fragments: []}), do: nil

  def prompt_text(%{fragments: fragments}) when is_list(fragments) do
    """
    <recuerdo_de_contexto_anterior>
    #{json_payload(%{"fragments" => fragments})}
    </recuerdo_de_contexto_anterior>
    <politica_de_uso_del_recuerdo>
    - Usa solo lo que siga siendo relevante para el turno actual.
    - No lo muestres como memoria interna.
    </politica_de_uso_del_recuerdo>
    """
    |> String.trim()
  end

  def prompt_text(_recall), do: nil

  defp json_payload(payload) do
    payload
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
  end

  defp recent_sequences(messages) do
    messages
    |> Enum.map(& &1.sequence)
    |> Enum.reject(&is_nil/1)
    |> MapSet.new()
  end

  defp score_fragment(%Message{} = message, latest_text) do
    score = score(message, latest_text)
    Map.put(message, :score, score)
  end

  defp score(%Message{content_redacted: content}, latest_text) do
    left = content |> normalized_terms() |> MapSet.new()
    right = latest_text |> normalized_terms() |> MapSet.new()
    intersection = MapSet.intersection(left, right) |> MapSet.size()
    union = MapSet.union(left, right) |> MapSet.size()

    if union == 0, do: 0.0, else: intersection / union
  end

  defp normalized_terms(text) do
    text
    |> to_string()
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^\p{L}\p{N}\s]/u, " ")
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.reject(&(&1 in @stopwords))
  end

  defp take_with_budget(entries, top_k, token_cap) do
    entries
    |> Enum.reduce_while({[], 0}, fn entry, {kept, tokens} ->
      entry_tokens = PromptBudget.messages_tokens([entry])

      cond do
        length(kept) >= max(top_k, 0) ->
          {:halt, {kept, tokens}}

        tokens + entry_tokens > token_cap ->
          {:cont, {kept, tokens}}

        true ->
          {:cont, {kept ++ [entry], tokens + entry_tokens}}
      end
    end)
    |> elem(0)
  end

  defp safe_fragment(%Message{} = message) do
    %{
      "sequence" => message.sequence,
      "role" => message.role,
      "content_redacted" => message.content_redacted,
      "score" => Float.round(Map.get(message, :score, 0.0), 4)
    }
  end
end
