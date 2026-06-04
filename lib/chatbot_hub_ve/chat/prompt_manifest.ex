defmodule ChatbotHubVe.Chat.PromptManifest do
  @moduledoc false

  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget

  def build(messages, opts \\ []) when is_list(messages) do
    layers = layers(messages)

    %{
      "layers" => layers,
      "source_tokens" => source_tokens(layers),
      "input_token_estimate" => PromptBudget.messages_tokens(messages),
      "memory_snapshot" => %{},
      "summary_snapshot" => %{},
      "transcript_range" => transcript_range(Keyword.get(opts, :transcript_messages, [])),
      "recall" => recall_snapshot(Keyword.get(opts, :recall_context)),
      "metadata" => safe_metadata(Keyword.get(opts, :metadata, %{}))
    }
  end

  def rebuild(messages, existing) when is_list(messages) and is_map(existing) do
    layers = layers(messages)

    existing
    |> Map.put("layers", layers)
    |> Map.put("source_tokens", source_tokens(layers))
    |> Map.put("input_token_estimate", PromptBudget.messages_tokens(messages))
  end

  defp layers(messages) do
    messages
    |> Enum.map(&message_entry/1)
    |> Enum.chunk_by(& &1["name"])
    |> Enum.map(fn entries ->
      %{
        "name" => entries |> hd() |> Map.fetch!("name"),
        "messages" => Enum.map(entries, &Map.drop(&1, ["name"])),
        "token_estimate" =>
          entries
          |> Enum.map(fn entry -> %{content: entry["content"]} end)
          |> PromptBudget.messages_tokens()
      }
    end)
  end

  defp message_entry(%LLMMessage{} = message) do
    %{
      "name" => message.metadata["context_layer"] || "unclassified",
      "role" => message.role,
      "content" => message.content,
      "metadata" => Map.take(message.metadata, ["sequence", "task", "source"])
    }
  end

  defp source_tokens(layers) do
    Enum.reduce(layers, %{}, fn layer, totals ->
      Map.update(totals, layer["name"], layer["token_estimate"], &(&1 + layer["token_estimate"]))
    end)
  end

  defp transcript_range(messages) when is_list(messages) do
    sequences =
      messages
      |> Enum.map(fn
        %ChatMessage{sequence: sequence} -> sequence
        %{sequence: sequence} -> sequence
        _message -> nil
      end)
      |> Enum.reject(&is_nil/1)

    case sequences do
      [] -> %{}
      values -> %{"start_sequence" => Enum.min(values), "end_sequence" => Enum.max(values)}
    end
  end

  defp transcript_range(_messages), do: %{}

  defp recall_snapshot(%{} = recall) do
    recall
    |> Map.take([:status, :strategy, :enabled, :token_estimate, :fragments])
    |> Map.new(fn {key, value} -> {to_string(key), safe_value(value)} end)
  end

  defp recall_snapshot(_recall), do: %{}

  defp safe_metadata(metadata) when is_map(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), safe_value(value)} end)
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 8_000)
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value
end
