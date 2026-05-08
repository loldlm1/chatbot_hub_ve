defmodule ChatbotHubVe.Chat.PromptBuilder do
  alias ChatbotHubVe.Chat.Message, as: ChatMessage
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.Tenants.Scope

  @system_prompt """
  Eres el asistente de una tienda en Venezuela. Responde siempre en espanol claro, amable y util para comercio electronico.
  Usa solo el historial reciente redactado que recibes. No inventes stock, precios, metodos de pago, tiempos de entrega, devoluciones, garantias ni politicas.
  Si la informacion conectada no esta disponible, dilo con claridad y pide el dato necesario o indica que puede confirmarse con la tienda.
  """

  def build(%Scope{} = scope, %Session{} = session, chat_messages, opts \\ [])
      when is_list(chat_messages) do
    max_characters = Keyword.get(opts, :max_input_characters, max_input_characters())

    system_message =
      LLMMessage.new!(:system, @system_prompt, %{tenant_public_id: scope.tenant_public_id})

    context_messages =
      build_context_messages(
        chat_messages,
        max(max_characters - String.length(@system_prompt), 0)
      )

    messages = [system_message | context_messages]

    {:ok,
     %{
       messages: messages,
       input_hash: input_hash(messages),
       input_message_count: length(messages),
       session_public_id: session.public_id
     }}
  end

  def system_prompt, do: @system_prompt

  defp build_context_messages(chat_messages, character_budget) do
    chat_messages
    |> Enum.reverse()
    |> Enum.reduce({[], character_budget}, fn
      %ChatMessage{role: role, content_redacted: content}, {messages, remaining}
      when role in ["user", "assistant"] and is_binary(content) ->
        content = String.slice(content, 0, max(remaining, 0))

        cond do
          remaining <= 0 ->
            {messages, remaining}

          String.trim(content) == "" ->
            {messages, remaining}

          true ->
            message = LLMMessage.new!(role, content)
            {[message | messages], remaining - String.length(content)}
        end

      _message, acc ->
        acc
    end)
    |> elem(0)
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end

  defp max_input_characters do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:max_input_characters, 1_500)
  end
end
