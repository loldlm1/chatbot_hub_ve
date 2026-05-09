defmodule ChatbotHubVe.Chat.SummaryPromptBuilder do
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Tenants.Scope

  @system_prompt """
  Eres un compactador interno de contexto para un chatbot de comercio electronico en Venezuela.
  Resume solo los mensajes redactados. Conserva datos estables, preferencias, restricciones, productos mencionados, preguntas abiertas y decisiones pendientes.
  No agregues stock, precios, envios, politicas, garantias ni datos que no aparezcan en el contexto. No incluyas tokens, credenciales ni datos personales sin redactar.
  Devuelve un resumen compacto en espanol.
  """

  def build(%Scope{} = scope, %Session{} = session, messages, opts \\ [])
      when is_list(messages) do
    policy = Keyword.get(opts, :policy, CompactionPolicy.new(opts))
    current_summary = Keyword.get(opts, :current_summary)

    source_messages =
      case Keyword.get(opts, :source_messages) do
        nil -> CompactionPolicy.compactable_messages(messages, policy: policy)
        value when is_list(value) -> value
      end

    if source_messages == [] do
      {:error, :no_messages_to_compact}
    else
      prompt_text = source_text(source_messages, current_summary, policy)

      {:ok,
       %{
         messages: [
           LLMMessage.new!(:system, @system_prompt, %{tenant_public_id: scope.tenant_public_id}),
           LLMMessage.new!(:user, prompt_text, %{
             "task" => "session_compaction",
             "session_public_id" => session.public_id
           })
         ],
         source_messages: source_messages,
         source_message_count: length(source_messages),
         source_token_estimate: PromptBudget.messages_tokens(source_messages),
         source_start_sequence: source_sequence(source_messages, :first),
         source_end_sequence: source_sequence(source_messages, :last),
         source_started_at: source_time(source_messages, :first),
         source_ended_at: source_time(source_messages, :last),
         input_hash: input_hash(source_messages)
       }}
    end
  end

  def validate_summary(content, opts \\ [])

  def validate_summary(content, opts) when is_binary(content) do
    policy = Keyword.get(opts, :policy, CompactionPolicy.new(opts))

    summary =
      content
      |> String.trim()
      |> String.slice(0, CompactionPolicy.summary_character_max(policy))

    if summary == "" do
      {:error, :empty_summary}
    else
      {:ok, summary}
    end
  end

  def validate_summary(_content, _opts), do: {:error, :invalid_summary}

  def system_prompt, do: @system_prompt

  defp source_text(source_messages, current_summary, policy) do
    previous =
      case current_summary do
        %SessionSummary{summary_text_redacted: text} when is_binary(text) ->
          "Resumen actual:\n#{String.slice(text, 0, CompactionPolicy.summary_character_target(policy))}\n\n"

        _other ->
          ""
      end

    messages =
      source_messages
      |> Enum.map_join("\n", fn %Message{} = message ->
        "[#{message.sequence}] #{message.role}: #{message.content_redacted}"
      end)
      |> String.slice(0, CompactionPolicy.summary_character_max(policy))

    """
    #{previous}Mensajes redactados a compactar:
    #{messages}

    Escribe un resumen operativo breve. Mantiene:
    - preferencias y restricciones del visitante
    - productos o categorias mencionadas
    - dudas abiertas
    - decisiones ya aclaradas
    - detalles que no deben repetirse
    """
    |> String.trim()
  end

  defp source_sequence(messages, :first), do: messages |> List.first() |> sequence()
  defp source_sequence(messages, :last), do: messages |> List.last() |> sequence()

  defp sequence(%Message{sequence: sequence}), do: sequence
  defp sequence(_message), do: nil

  defp source_time(messages, :first), do: messages |> List.first() |> inserted_at()
  defp source_time(messages, :last), do: messages |> List.last() |> inserted_at()

  defp inserted_at(%Message{inserted_at: inserted_at}), do: inserted_at
  defp inserted_at(_message), do: nil

  defp input_hash(messages) do
    messages
    |> Enum.map(fn %Message{} = message ->
      {message.sequence, message.role, message.content_hash}
    end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
