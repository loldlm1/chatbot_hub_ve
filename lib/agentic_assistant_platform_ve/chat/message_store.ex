defmodule AgenticAssistantPlatformVe.Chat.MessageStore do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.SessionStore
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  def append_user(scope, session_or_public_id, content, attrs \\ [])

  def append_user(%Scope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- SessionStore.ensure_tenant(scope, session),
         {:ok, session} <- SessionStore.ensure_active(session),
         {:ok, content} <- validate_user_message(content) do
      append(scope, session, "user", content, attrs)
    end
  end

  def append_user(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case SessionStore.get_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_user(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def append_user(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- SessionStore.ensure_scope(scope, session),
         {:ok, session} <- SessionStore.ensure_active(session),
         {:ok, content} <- validate_user_message(content) do
      append(scope, session, "user", content, attrs)
    end
  end

  def append_user(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case SessionStore.get_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_user(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def append_assistant(scope, session_or_public_id, content, attrs \\ [])

  def append_assistant(%Scope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- SessionStore.ensure_tenant(scope, session),
         {:ok, session} <- SessionStore.ensure_active(session),
         {:ok, content} <- validate_assistant_message(normalize_assistant_output(content)) do
      append(scope, session, "assistant", content, attrs)
    end
  end

  def append_assistant(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case SessionStore.get_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_assistant(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def append_assistant(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- SessionStore.ensure_scope(scope, session),
         {:ok, session} <- SessionStore.ensure_active(session),
         {:ok, content} <- validate_assistant_message(normalize_assistant_output(content)) do
      append(scope, session, "assistant", content, attrs)
    end
  end

  def append_assistant(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case SessionStore.get_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_assistant(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def list_recent(scope, session, opts \\ [])

  def list_recent(%Scope{} = scope, %Session{} = session, opts) do
    with :ok <- SessionStore.ensure_tenant(scope, session) do
      base_query =
        Message
        |> where([message], message.tenant_id == ^scope.tenant_id)
        |> where([message], message.chat_session_id == ^session.id)
        |> where(
          [message],
          message.retention_until > ^DateTime.utc_now(:second) and message.content_redacted != ""
        )

      case Keyword.get(opts, :limit) do
        limit when is_integer(limit) and limit > 0 ->
          base_query
          |> order_by([message], desc: message.sequence)
          |> limit(^limit)
          |> Repo.all()
          |> Enum.reverse()

        _other ->
          base_query
          |> order_by([message], asc: message.sequence)
          |> Repo.all()
      end
    end
  end

  def list_recent(%RuntimeScope{} = scope, %Session{} = session, opts) do
    with :ok <- SessionStore.ensure_scope(scope, session) do
      base_query =
        Message
        |> where([message], message.chat_session_id == ^session.id)
        |> where_runtime_scope(scope)
        |> where(
          [message],
          message.retention_until > ^DateTime.utc_now(:second) and message.content_redacted != ""
        )

      case Keyword.get(opts, :limit) do
        limit when is_integer(limit) and limit > 0 ->
          base_query
          |> order_by([message], desc: message.sequence)
          |> limit(^limit)
          |> Repo.all()
          |> Enum.reverse()

        _other ->
          base_query
          |> order_by([message], asc: message.sequence)
          |> Repo.all()
      end
    end
  end

  def next_sequence(%Session{} = session) do
    max_sequence =
      Message
      |> where([message], message.chat_session_id == ^session.id)
      |> select([message], max(message.sequence))
      |> Repo.one()

    (max_sequence || 0) + 1
  end

  def widget_user_attrs(
        %Scope{} = scope,
        %Session{} = session,
        sequence,
        content_redacted,
        redaction_metadata,
        now,
        attrs
      ) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: session.id,
      role: "user",
      sequence: sequence,
      content_redacted: content_redacted,
      content_hash: :crypto.hash(:sha256, content_redacted),
      redaction_metadata: redaction_metadata,
      metadata: safe_message_metadata("user", fetch_attr(attrs, :metadata, %{})),
      retention_until: SessionStore.retention_until(now)
    }
  end

  def validate_user_message(content) when is_binary(content) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:error, :message_required}

      String.length(content) > max_user_message_characters() ->
        {:error, :message_too_long}

      true ->
        {:ok, content}
    end
  end

  def validate_user_message(_content), do: {:error, :message_required}

  defp append(scope, %Session{} = session, role, content, attrs) do
    Repo.transaction(fn ->
      session = Repo.get!(Session, session.id)

      case SessionStore.ensure_active(session) do
        {:ok, session} ->
          sequence = next_sequence(session)
          {content_redacted, redaction_metadata} = Redactor.redact(content)
          now = SessionStore.utc_now()

          message_attrs =
            scope
            |> owner_attrs()
            |> Map.merge(%{
              chat_session_id: session.id,
              role: role,
              sequence: sequence,
              content_redacted: content_redacted,
              content_hash: :crypto.hash(:sha256, content_redacted),
              redaction_metadata: redaction_metadata,
              metadata: safe_message_metadata(role, fetch_attr(attrs, :metadata, %{})),
              retention_until: SessionStore.retention_until(now)
            })

          with {:ok, message} <-
                 %Message{}
                 |> Message.create_changeset(message_attrs)
                 |> Repo.insert(),
               {:ok, session} <-
                 session
                 |> Session.touch_changeset(%{
                   status: "active",
                   last_seen_at: now,
                   expires_at: SessionStore.expires_at(now)
                 })
                 |> Repo.update() do
            %{session: session, message: message}
          else
            {:error, error} -> Repo.rollback(error)
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, result} ->
        _ignored = record_message(scope, result.message)
        {:ok, result}

      {:error, error} ->
        {:error, error}
    end
  end

  defp owner_attrs(%Scope{} = scope), do: %{scope_type: "tenant", tenant_id: scope.tenant_id}
  defp owner_attrs(%RuntimeScope{} = scope), do: RuntimeScope.owner_attrs(scope)

  defp record_message(%Scope{} = scope, %Message{} = message),
    do: Usage.record_message(scope, message)

  defp record_message(%RuntimeScope{}, %Message{}), do: :ok

  defp where_runtime_scope(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    tenant_id = scope.tenant_id

    where(query, [message], message.scope_type == "tenant" and message.tenant_id == ^tenant_id)
  end

  defp where_runtime_scope(query, %RuntimeScope{scope_type: "organization"} = scope) do
    organization_id = scope.organization_id
    assistant_id = scope.assistant_id

    where(
      query,
      [message],
      message.scope_type == "organization" and
        message.organization_id == ^organization_id and
        message.assistant_id == ^assistant_id
    )
  end

  defp validate_assistant_message(content) when is_binary(content) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:error, :assistant_message_required}

      String.length(content) > max_assistant_message_characters() ->
        {:error, :assistant_message_too_long}

      true ->
        {:ok, content}
    end
  end

  defp validate_assistant_message(_content), do: {:error, :assistant_message_required}

  defp normalize_assistant_output(content) when is_binary(content) do
    content
    |> String.replace(~r/\*\*(.*?)\*\*/s, "\\1")
    |> String.replace(~r/__(.*?)__/s, "\\1")
    |> String.replace(~r/`([^`]*)`/s, "\\1")
    |> String.replace(~r/^\s{0,3}[#]{1,6}\s+/m, "")
    |> String.replace(~r/\[P\d+\]\s*/i, "")
  end

  defp normalize_assistant_output(content), do: content

  defp safe_message_metadata("assistant", metadata), do: safe_assistant_metadata(metadata)
  defp safe_message_metadata(_role, metadata), do: safe_metadata(metadata)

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
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_assistant_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "provider",
      "model",
      "input_tokens",
      "output_tokens",
      "estimated_cost_micros",
      "grounding"
    ])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_assistant_metadata(_metadata), do: %{}

  defp fetch_attr(attrs, key, default) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp max_user_message_characters do
    :agentic_assistant_platform_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:max_user_message_characters, 1_500)
  end

  defp max_assistant_message_characters do
    :agentic_assistant_platform_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:max_assistant_message_characters, 1_200)
  end
end
