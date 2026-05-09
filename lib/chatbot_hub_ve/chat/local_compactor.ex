defmodule ChatbotHubVe.Chat.LocalCompactor do
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.LLM.Usage

  @provider "local"
  @model "local:deterministic-compactor-v1"

  def compact(messages, opts \\ []) when is_list(messages) do
    policy = Keyword.get(opts, :policy, CompactionPolicy.new(opts))

    source_messages =
      case Keyword.get(opts, :source_messages) do
        nil -> CompactionPolicy.compactable_messages(messages, policy: policy)
        value when is_list(value) -> value
      end

    if source_messages == [] do
      {:error, :no_messages_to_compact}
    else
      content =
        source_messages
        |> Enum.map_join("\n", &message_line/1)
        |> String.trim()
        |> then(&"Resumen local de contexto redactado:\n#{&1}")
        |> String.slice(0, CompactionPolicy.summary_character_target(policy))

      {:ok,
       %{
         content: content,
         provider: @provider,
         model: @model,
         usage:
           Usage.new(%{
             input_tokens: PromptBudget.messages_tokens(source_messages),
             output_tokens: PromptBudget.estimate_tokens(content),
             estimated_cost_micros: 0,
             metadata: %{"local" => true}
           }),
         metadata: %{"local_fallback" => true}
       }}
    end
  end

  defp message_line(%Message{} = message) do
    "[#{message.sequence}] #{message.role}: #{message.content_redacted}"
  end
end
