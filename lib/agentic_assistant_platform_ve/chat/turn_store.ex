defmodule AgenticAssistantPlatformVe.Chat.TurnStore do
  @moduledoc """
  Tenant-scoped widget turn lookup, creation, listing, and retry entrypoints.

  `AgenticAssistantPlatformVe.Chat` remains the public context facade; this module keeps the
  persistence-heavy turn operations cohesive and independently testable.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.MessageStore
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.SessionStore
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, TurnExecution}
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  @client_turn_id_pattern ~r/^[A-Za-z0-9_-]+$/

  def start(scope, session_public_id, content, attrs \\ [])

  def start(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
         {:ok, client_turn_id} <- validate_client_turn_id(fetch_attr(attrs, :client_turn_id)),
         {:ok, content} <- MessageStore.validate_user_message(content) do
      create_or_get(scope, session, content, client_turn_id, attrs)
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def start(%Scope{}, _session_public_id, _content, _attrs), do: {:error, :not_found}

  def start(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
         {:ok, client_turn_id} <- validate_client_turn_id(fetch_attr(attrs, :client_turn_id)),
         {:ok, content} <- MessageStore.validate_user_message(content) do
      create_or_get(scope, session, content, client_turn_id, attrs)
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def start(%RuntimeScope{}, _session_public_id, _content, _attrs), do: {:error, :not_found}

  def retry(scope, session_public_id, turn_public_id)
      when (is_struct(scope, Scope) or is_struct(scope, RuntimeScope)) and
             is_binary(session_public_id) and is_binary(turn_public_id) do
    Admission.transaction(fn now ->
      TurnExecution.lock_scope!(scope)

      with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
           %Turn{} = found <- get_by_public_id(scope, session, turn_public_id) do
        turn = TurnExecution.lock_turn!(scope, found.id)
        unless turn.status in ["failed", "cancelled"], do: Repo.rollback(:turn_not_retryable)
        TurnExecution.cancel_binding!(turn)

        case TurnLifecycle.requeue_failed(scope, Repo.reload!(turn)) do
          {:ok, turn} ->
            TurnExecution.enqueue!(scope, turn.id, now)
            turn

          {:error, reason} ->
            Repo.rollback(reason)
        end
      else
        _ -> Repo.rollback(:not_found)
      end
    end)
  end

  def retry(_, _, _), do: {:error, :not_found}

  def request_cancellation(scope, session_public_id, turn_public_id)
      when (is_struct(scope, Scope) or is_struct(scope, RuntimeScope)) and
             is_binary(session_public_id) and is_binary(turn_public_id) do
    Admission.transaction(fn _now ->
      TurnExecution.lock_scope!(scope)

      with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
           %Turn{} = found <- get_by_public_id(scope, session, turn_public_id) do
        turn = TurnExecution.lock_turn!(scope, found.id)

        case TurnLifecycle.request_cancellation(scope, turn, source: "widget") do
          {:ok, requested, transition} ->
            TurnExecution.cancel_binding!(requested)
            {TurnLifecycle.preload(Repo.reload!(requested)), transition}

          {:error, reason} ->
            Repo.rollback(reason)
        end
      else
        _ -> Repo.rollback(:not_found)
      end
    end)
    |> case do
      {:ok, {turn, transition}} -> {:ok, turn, transition}
      error -> error
    end
  end

  def request_cancellation(_, _, _), do: {:error, :not_found}

  def get(%Scope{} = scope, id) when is_integer(id) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id and turn.id == ^id)
    |> preload([
      :session,
      user_message: ^retained_messages(),
      assistant_message: ^retained_messages()
    ])
    |> Repo.one()
  end

  def get(%Scope{}, _id), do: nil

  def get(%RuntimeScope{} = scope, id) when is_integer(id) do
    Turn
    |> where([turn], turn.id == ^id)
    |> where_runtime_scope(scope)
    |> preload([
      :session,
      user_message: ^retained_messages(),
      assistant_message: ^retained_messages()
    ])
    |> Repo.one()
  end

  def get(%RuntimeScope{}, _id), do: nil

  def get_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    Turn
    |> where(
      [turn],
      turn.tenant_id == ^scope.tenant_id and turn.chat_session_id == ^session.id and
        turn.public_id == ^public_id
    )
    |> preload([
      :session,
      user_message: ^retained_messages(),
      assistant_message: ^retained_messages()
    ])
    |> Repo.one()
  end

  def get_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def get_by_public_id(%RuntimeScope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    Turn
    |> where([turn], turn.chat_session_id == ^session.id and turn.public_id == ^public_id)
    |> where_runtime_scope(scope)
    |> preload([
      :session,
      user_message: ^retained_messages(),
      assistant_message: ^retained_messages()
    ])
    |> Repo.one()
  end

  def get_by_public_id(%RuntimeScope{}, %Session{}, _public_id), do: nil

  def list_recent(scope, session, opts \\ [])

  def list_recent(%Scope{} = scope, %Session{} = session, opts) do
    with :ok <- SessionStore.ensure_tenant(scope, session) do
      Turn
      |> where([turn], turn.tenant_id == ^scope.tenant_id)
      |> where([turn], turn.chat_session_id == ^session.id)
      |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
      |> limit(^Keyword.get(opts, :limit, 12))
      |> preload(user_message: ^retained_messages(), assistant_message: ^retained_messages())
      |> Repo.all()
    end
  end

  def list_recent(%RuntimeScope{} = scope, %Session{} = session, opts) do
    with :ok <- SessionStore.ensure_scope(scope, session) do
      Turn
      |> where([turn], turn.chat_session_id == ^session.id)
      |> where_runtime_scope(scope)
      |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
      |> limit(^Keyword.get(opts, :limit, 12))
      |> preload(user_message: ^retained_messages(), assistant_message: ^retained_messages())
      |> Repo.all()
    end
  end

  defp retained_messages do
    from(m in Message,
      where: m.retention_until > ^DateTime.utc_now(:second) and m.content_redacted != ""
    )
  end

  defp create_or_get(
         scope,
         %Session{} = session,
         content,
         client_turn_id,
         attrs
       ) do
    Admission.transaction(fn admission_now ->
      TurnExecution.lock_scope!(scope)

      session =
        Session
        |> where([candidate], candidate.id == ^session.id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      with {:ok, session} <- SessionStore.ensure_active(session) do
        case get_existing_turn(scope, session, client_turn_id) do
          %Turn{} = turn ->
            {:existing, TurnLifecycle.preload(turn)}

          nil ->
            now = SessionStore.utc_now()
            {content_redacted, redaction_metadata} = Redactor.redact(content)

            message_attrs =
              user_message_attrs(
                scope,
                session,
                content_redacted,
                redaction_metadata,
                now,
                attrs
              )

            with {:ok, user_message} <-
                   %Message{}
                   |> Message.create_changeset(message_attrs)
                   |> Repo.insert(),
                 {:ok, turn} <-
                   %Turn{}
                   |> Turn.create_changeset(
                     owner_attrs(scope)
                     |> Map.merge(%{
                       chat_session_id: session.id,
                       user_message_id: user_message.id,
                       client_turn_id: client_turn_id,
                       metadata: safe_metadata(fetch_attr(attrs, :metadata, %{}))
                     })
                   )
                   |> Repo.insert(),
                 {:ok, session} <-
                   session
                   |> Session.touch_changeset(%{
                     status: "active",
                     last_seen_at: now,
                     expires_at: SessionStore.expires_at(now)
                   })
                   |> Repo.update() do
              if enqueue_turn?(scope, attrs),
                do: TurnExecution.enqueue!(scope, turn.id, admission_now)

              {:created, TurnLifecycle.preload(turn), session, user_message}
            else
              {:error, reason} -> Repo.rollback(reason)
            end
        end
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {:existing, turn}} ->
        {:ok, %{turn: turn, created?: false}}

      {:ok, {:created, turn, _session, user_message}} ->
        _ignored = record_message(scope, user_message)

        {:ok, %{turn: turn, created?: true}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp get_existing_turn(%Scope{} = scope, %Session{} = session, client_turn_id) do
    Repo.get_by(Turn,
      tenant_id: scope.tenant_id,
      chat_session_id: session.id,
      client_turn_id: client_turn_id
    )
  end

  defp get_existing_turn(%RuntimeScope{} = scope, %Session{} = session, client_turn_id) do
    Turn
    |> where(
      [turn],
      turn.chat_session_id == ^session.id and turn.client_turn_id == ^client_turn_id
    )
    |> where_runtime_scope(scope)
    |> Repo.one()
  end

  defp user_message_attrs(
         %Scope{} = scope,
         session,
         content_redacted,
         redaction_metadata,
         now,
         attrs
       ) do
    MessageStore.widget_user_attrs(
      scope,
      session,
      MessageStore.next_sequence(session),
      content_redacted,
      redaction_metadata,
      now,
      attrs
    )
  end

  defp user_message_attrs(
         %RuntimeScope{} = scope,
         %Session{} = session,
         content_redacted,
         redaction_metadata,
         now,
         attrs
       ) do
    scope
    |> owner_attrs()
    |> Map.merge(%{
      chat_session_id: session.id,
      role: "user",
      sequence: MessageStore.next_sequence(session),
      content_redacted: content_redacted,
      content_hash: :crypto.hash(:sha256, content_redacted),
      redaction_metadata: redaction_metadata,
      metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
      retention_until: SessionStore.retention_until(now)
    })
  end

  defp owner_attrs(%Scope{} = scope), do: %{scope_type: "tenant", tenant_id: scope.tenant_id}
  defp owner_attrs(%RuntimeScope{} = scope), do: RuntimeScope.owner_attrs(scope)

  defp record_message(%Scope{} = scope, %Message{} = message),
    do: Usage.record_message(scope, message)

  defp record_message(%RuntimeScope{}, %Message{}), do: :ok

  defp enqueue_turn?(%Scope{}, attrs), do: fetch_attr(attrs, :enqueue?, true)
  defp enqueue_turn?(%RuntimeScope{}, attrs), do: fetch_attr(attrs, :enqueue?, true)

  defp where_runtime_scope(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    tenant_id = scope.tenant_id

    where(query, [turn], turn.scope_type == "tenant" and turn.tenant_id == ^tenant_id)
  end

  defp where_runtime_scope(query, %RuntimeScope{scope_type: "organization"} = scope) do
    organization_id = scope.organization_id
    assistant_id = scope.assistant_id

    where(
      query,
      [turn],
      turn.scope_type == "organization" and
        turn.organization_id == ^organization_id and
        turn.assistant_id == ^assistant_id
    )
  end

  defp validate_client_turn_id(value) when is_binary(value) do
    value = String.trim(value)

    cond do
      byte_size(value) < 8 -> {:error, :client_turn_id_required}
      byte_size(value) > 160 -> {:error, :invalid_client_turn_id}
      not Regex.match?(@client_turn_id_pattern, value) -> {:error, :invalid_client_turn_id}
      true -> {:ok, value}
    end
  end

  defp validate_client_turn_id(_value), do: {:error, :client_turn_id_required}

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "locale",
      "external_visitor_id",
      "assistant_evaluation",
      "evaluation_case_id",
      "evaluation_kind",
      "evaluation_runner",
      "daily_attempt_limit",
      "prompt_budget_mode"
    ])
  end

  defp safe_metadata(_metadata), do: %{}

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end
end
