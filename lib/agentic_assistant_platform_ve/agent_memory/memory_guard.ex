defmodule AgenticAssistantPlatformVe.AgentMemory.MemoryGuard do
  @moduledoc """
  Guardrails for planner-only visible answers that use AgentMemory context.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Conclusion
  alias AgenticAssistantPlatformVe.AgentMemory.Observation
  alias AgenticAssistantPlatformVe.AgentMemory.Session, as: MemorySession
  alias AgenticAssistantPlatformVe.AgentMemory.SessionSummary
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @follow_up_terms ~w(
    eso esa ese esos esas esto estos estas anterior anteriores primera primero
    segundo segunda tercera tercero aquellos aquellas mencionada mencionadas mencionado mencionados
  )

  @stopwords ~w(
    ahora algo algun alguna algunos algunas ante antes aqui ayuda ayudar ayudarte bajo bien cada
    caso como con cual cuales cuando dame dato datos debe deben del desde dime donde dos el ella
    ellas ellos en entonces entre era eran eres esa esas ese esos esta estas este estos esto
    favor forma gracias hay hola la las le les lo los mas mejor me mi mis muy nada necesito
    necesitas no nos nosotros nueva nuevo o opciones opcion otra otro para pero puedes quiero
    que quien se si sin sobre solo son su sus tambien te tengo tiene tienen una uno unas unos
    usar uso ver voy ya
    aclaracion aclarar cliente clientes confirmar confirmame continuar continua continuemos
    escoger elegir general interno lista mencionada mencionadas mencionado mencionados primero
    pregunta preguntas producto productos recomendar respuesta responde seguir tienda turno
  )

  @agent_memory_layers ~w(summary current_state peer_card commitments relevant_conclusions contradictions negative_findings)

  def validate_planner_answer(
        %{
          scope: %Scope{} = scope,
          session: %Session{} = session,
          user_message: %Message{} = user_message,
          answer_text: answer_text
        } = attrs
      )
      when is_binary(answer_text) do
    do_validate_planner_answer(scope, session, user_message, answer_text, attrs)
  rescue
    exception ->
      {:error, unavailable_error(:error, exception)}
  catch
    kind, reason ->
      {:error, unavailable_error(kind, reason)}
  end

  def validate_planner_answer(_attrs), do: :ok

  defp do_validate_planner_answer(scope, session, user_message, answer_text, attrs) do
    decision = attrs |> Map.get(:planner_state, %{}) |> Map.get(:decision, %{})
    context = load_context(scope, session, user_message)

    cond do
      context.context_terms == [] ->
        :ok

      not context.memory_session? and context.recent_message_count <= 1 ->
        :ok

      not follow_up_turn?(user_message, decision) ->
        :ok

      unsupported_topic_drift?(answer_text, user_message, context) ->
        {:error,
         LLMError.invalid_response("Planner-only answer is not supported by memory context", %{
           "contract_failure" => "planner_memory_guard_topic_drift",
           "failure_category" => "planner_memory_guard",
           "planner_answer_source" => safe_answer_source(attrs),
           "context_term_count" => length(context.context_terms),
           "answer_term_count" => answer_text |> terms() |> length(),
           "matched_context_terms" => matched_terms(answer_text, context.context_terms)
         })}

      true ->
        :ok
    end
  end

  defp load_context(scope, session, user_message) do
    memory_session = AgentMemory.get_session_by_chat_session(scope, session)
    recent_messages = recent_messages(scope, session, user_message)

    memory_texts =
      memory_session
      |> memory_context_texts(scope)
      |> Enum.reject(&(&1 in [nil, ""]))

    recent_texts =
      recent_messages
      |> Enum.map(& &1.content_redacted)
      |> Enum.reject(&(&1 in [nil, ""]))

    context_terms = terms(Enum.join(memory_texts ++ recent_texts, " "))

    %{
      memory_session?: match?(%MemorySession{}, memory_session),
      context_terms: context_terms,
      recent_message_count: length(recent_messages)
    }
  end

  defp memory_context_texts(nil, _scope), do: []

  defp memory_context_texts(%MemorySession{} = memory_session, scope) do
    summary_texts =
      scope
      |> AgentMemory.list_session_summaries(memory_session, status: "current", limit: 8)
      |> Enum.filter(&(&1.summary_type in ["short", "current_state"]))
      |> Enum.map(fn %SessionSummary{} = summary -> summary.content_redacted end)

    observation_texts =
      scope
      |> AgentMemory.list_observations(memory_session, status: "accepted", limit: 40)
      |> Enum.filter(&(&1.level in ["commitment", "explicit", "negative_finding"]))
      |> Enum.map(fn %Observation{} = observation -> observation.content end)

    conclusion_texts =
      scope
      |> AgentMemory.list_conclusions(memory_session, status: "accepted", limit: 40)
      |> Enum.filter(&(&1.conclusion_type in ["current_state", "contradiction"]))
      |> Enum.map(fn %Conclusion{} = conclusion -> conclusion.content end)

    summary_texts ++ observation_texts ++ conclusion_texts
  end

  defp recent_messages(scope, session, user_message) do
    messages =
      Message
      |> where([message], message.tenant_id == ^scope.tenant_id)
      |> where([message], message.chat_session_id == ^session.id)
      |> where([message], message.role in ["user", "assistant"])
      |> order_by([message], desc: message.sequence, desc: message.id)
      |> limit(8)
      |> Repo.all()
      |> Enum.reverse()

    if Enum.any?(messages, &same_message?(&1, user_message)) do
      messages
    else
      messages ++ [user_message]
    end
  end

  defp unsupported_topic_drift?(answer_text, user_message, context) do
    answer_terms = terms(answer_text)
    user_terms = terms(user_message.content_redacted || "")
    overlap = matching_terms(answer_terms, context.context_terms)

    answer_terms != [] and
      overlap == [] and
      answer_terms -- user_terms != []
  end

  defp follow_up_turn?(%Message{content_redacted: content}, decision) do
    follow_up_reference =
      Map.get(decision, :follow_up_reference) || Map.get(decision, "follow_up_reference") || ""

    follow_up_reference != "" or follow_up_text?(content)
  end

  defp follow_up_text?(content) when is_binary(content) do
    normalized = normalize(content)
    Enum.any?(@follow_up_terms, &Regex.match?(~r/\b#{Regex.escape(&1)}\b/u, normalized))
  end

  defp follow_up_text?(_content), do: false

  defp terms(text) when is_binary(text) do
    text
    |> Redactor.redact()
    |> elem(0)
    |> normalize()
    |> String.split(~r/[^a-z0-9]+/u, trim: true)
    |> Enum.reject(&(String.length(&1) < 4))
    |> Enum.reject(&(&1 in @stopwords))
    |> Enum.reject(&internal_token?/1)
    |> Enum.uniq()
  end

  defp terms(_text), do: []

  defp normalize(text) do
    text
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/[\p{Mn}]/u, "")
  end

  defp matched_terms(answer_text, context_terms) do
    answer_text
    |> terms()
    |> matching_terms(context_terms)
    |> Enum.take(8)
  end

  defp matching_terms(candidate_terms, context_terms) do
    Enum.filter(candidate_terms, &(&1 in context_terms))
  end

  defp internal_token?(term),
    do: term in @agent_memory_layers or String.starts_with?(term, "aapv_")

  defp safe_answer_source(attrs) do
    attrs
    |> Map.get(:answer_source, "planner_only")
    |> to_string()
    |> String.slice(0, 80)
  end

  defp same_message?(%{id: id}, %{id: id}) when is_integer(id), do: true

  defp same_message?(%{sequence: sequence}, %{sequence: sequence}) when is_integer(sequence),
    do: true

  defp same_message?(_left, _right), do: false

  defp unavailable_error(kind, reason) do
    LLMError.temporary_unavailable("Planner memory guard could not validate answer", %{
      "failure_category" => "planner_memory_guard_unavailable",
      "guard_error_kind" => inspect(kind),
      "guard_error_type" => reason |> error_type() |> String.slice(0, 120)
    })
  end

  defp error_type(%{__struct__: module}), do: inspect(module)
  defp error_type(reason), do: reason |> inspect() |> String.slice(0, 120)
end
