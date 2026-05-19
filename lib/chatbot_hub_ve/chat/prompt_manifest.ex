defmodule ChatbotHubVe.Chat.PromptManifest do
  @moduledoc false

  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget

  def build(messages, opts \\ []) when is_list(messages) do
    layers = layers(messages)

    %{
      "layers" => layers,
      "source_tokens" => source_tokens(layers),
      "input_token_estimate" => PromptBudget.messages_tokens(messages),
      "memory_snapshot" => memory_snapshot(Keyword.get(opts, :memory)),
      "summary_snapshot" => summary_snapshot(Keyword.get(opts, :current_summary)),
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

  defp memory_snapshot(%SessionMemory{} = memory) do
    %{
      "active_intent" => memory.active_intent || memory.normalized_intent,
      "prior_topics" => memory.prior_topics || [],
      "durable_facts" => memory.durable_facts || [],
      "known_constraints" => memory.known_constraints || [],
      "negative_findings" => memory.negative_catalog_findings || [],
      "unresolved_questions" => memory.unresolved_questions || [],
      "products_discussed" => memory.products_discussed || [],
      "active_product_context" => product_memory(memory, "active_product_context"),
      "prior_product_context" => product_memory(memory, "prior_product_context"),
      "clarification_count" => memory.clarification_count || 0
    }
    |> reject_empty()
  end

  defp memory_snapshot(_memory), do: %{}

  defp summary_snapshot(%SessionSummary{} = summary) do
    %{
      "id" => summary.id,
      "status" => summary.status,
      "source_start_sequence" => summary.source_start_sequence,
      "source_end_sequence" => summary.source_end_sequence,
      "summary_token_estimate" => summary.summary_token_estimate,
      "contract_version" => summary.metadata["summary_contract_version"]
    }
    |> reject_empty()
  end

  defp summary_snapshot(_summary), do: %{}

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

  defp product_memory(%SessionMemory{metadata: metadata}, key) when is_map(metadata) do
    metadata
    |> Map.get(key, [])
    |> List.wrap()
    |> Enum.filter(&is_map/1)
    |> Enum.take(6)
  end

  defp product_memory(_memory, _key), do: []

  defp reject_empty(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 8_000)
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value
end
