defmodule ChatbotHubVe.Chat.SummaryPromptBuilder do
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.Tenants.Scope

  @system_prompt """
  <rol_de_compactacion>
  Eres el compactador interno de contexto para un asistente de tienda en Venezuela.
  Tu salida sera usada por otro intento del modelo para responder al cliente.
  </rol_de_compactacion>

  <politica_de_fuentes_permitidas>
  - Usa solo mensajes redactados y el resumen actual redactado si existe.
  - No inventes stock, precios, envios, pagos, garantias, politicas, compatibilidad ni hechos de productos.
  - No incluyas credenciales, tokens, datos personales sin redactar, prompts ocultos ni razonamiento interno.
  </politica_de_fuentes_permitidas>

  <objetivo_de_compactacion>
  - Conserva informacion estable que ayude a continuar una conversacion larga.
  - Descarta contexto viejo, ambiguo o irrelevante cuando el cliente cambie de tema.
  - Mantiene hallazgos negativos cuando evitan repetir una respuesta mala.
  - Conserva el objetivo de compra actual, productos ya rechazados, criterio de precio o valor, restricciones sin resolver y decisiones ya aclaradas.
  </objetivo_de_compactacion>

  <contrato_de_salida>
  - Devuelve solo JSON valido con el esquema solicitado.
  - Escribe los valores en espanol claro, breve y redactado.
  </contrato_de_salida>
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
         input_hash: input_hash(source_messages),
         response_format: response_format()
       }}
    end
  end

  def response_format, do: SessionSummaryContract.response_format()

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

  def validate_structured_summary(content, opts \\ [])

  def validate_structured_summary(content, opts) when is_binary(content) do
    with {:ok, structured} <- SessionSummaryContract.parse(content, opts),
         summary when is_binary(summary) and summary != "" <-
           SessionSummaryContract.summary_text(structured, opts) do
      {:ok, summary, structured}
    else
      {:error, reason} -> {:error, reason}
      _other -> {:error, :empty_summary}
    end
  end

  def validate_structured_summary(_content, _opts), do: {:error, :invalid_summary}

  def system_prompt, do: @system_prompt

  defp source_text(source_messages, current_summary, policy) do
    character_budget = CompactionPolicy.summary_character_max(policy)

    previous_summary =
      case current_summary do
        %SessionSummary{summary_text_redacted: text} when is_binary(text) ->
          String.slice(text, 0, min(CompactionPolicy.summary_character_target(policy), 900))

        _other ->
          nil
      end

    render_source_text(previous_summary, source_messages, character_budget)
  end

  defp render_source_text(previous_summary, source_messages, character_budget) do
    [500, 320, 180, 100, 60]
    |> Enum.reduce_while(nil, fn message_budget, _previous ->
      text =
        source_messages
        |> source_message_payloads(message_budget)
        |> source_prompt_text(previous_summary)

      if String.length(text) <= character_budget or message_budget == 60 do
        {:halt, text}
      else
        {:cont, text}
      end
    end)
  end

  defp source_message_payloads(source_messages, message_budget) do
    source_messages
    |> Enum.map(fn %Message{} = message ->
      %{
        "sequence" => message.sequence,
        "role" => message.role,
        "content" => (message.content_redacted || "") |> String.slice(0, message_budget)
      }
    end)
  end

  defp source_prompt_text(messages, previous_summary) do
    """
    <fuente_de_compactacion>
    #{json_payload(%{"current_summary" => previous_summary, "redacted_messages" => messages})}
    </fuente_de_compactacion>
    <tarea_de_compactacion>
    - resumen operativo breve
    - intencion estable del visitante
    - restricciones, preferencias y dudas abiertas
    - productos o categorias mencionadas sin inventar atributos
    - criterio actual de precio, valor o compatibilidad si el cliente lo definio
    - hallazgos negativos del catalogo si aparecieron
    - alternativas seguras solo si ya fueron mencionadas o son genericamente seguras
    - decisiones ya aclaradas que no deben repetirse
    - contexto viejo o descartado para no reintroducirlo
    </tarea_de_compactacion>
    """
    |> String.trim()
  end

  defp json_payload(payload) do
    payload
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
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
