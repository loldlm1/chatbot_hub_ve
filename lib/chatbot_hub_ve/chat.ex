defmodule ChatbotHubVe.Chat do
  import Ecto.Query

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @session_collision_attempts 3

  def start_session(%Scope{} = scope, attrs \\ %{}) do
    do_start_session(scope, attrs, @session_collision_attempts)
  end

  def get_session(%Scope{} = scope, id) do
    Repo.get_by(Session, id: id, tenant_id: scope.tenant_id)
  end

  def get_session_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    Repo.get_by(Session, public_id: public_id, tenant_id: scope.tenant_id)
  end

  def get_session_by_public_id(%Scope{}, _public_id), do: nil

  def resume_session(%Scope{} = scope, public_id, attrs \\ %{}) when is_binary(public_id) do
    case get_session_by_public_id(scope, public_id) do
      %Session{} = session -> touch_session(session, attrs)
      nil -> {:error, :not_found}
    end
  end

  def close_session(%Scope{} = scope, public_id) do
    case get_session_by_public_id(scope, public_id) do
      %Session{} = session ->
        session
        |> Session.update_changeset(%{status: "closed"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def append_user_message(scope, session_or_public_id, content, attrs \\ [])

  def append_user_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- ensure_session_tenant(scope, session),
         {:ok, session} <- ensure_session_active(session),
         {:ok, content} <- validate_user_message(content) do
      do_append_user_message(scope, session, content, attrs)
    end
  end

  def append_user_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case get_session_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_user_message(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def list_recent_messages(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      Message
      |> where([message], message.tenant_id == ^scope.tenant_id)
      |> where([message], message.chat_session_id == ^session.id)
      |> order_by([message], asc: message.sequence)
      |> Repo.all()
    end
  end

  defp do_start_session(%Scope{} = scope, attrs, attempts) when attempts > 0 do
    now = utc_now()

    %Session{tenant_id: scope.tenant_id}
    |> Session.create_changeset(%{
      origin: fetch_attr(attrs, :origin),
      anonymous_ref: fetch_attr(attrs, :anonymous_ref),
      metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
      last_seen_at: now,
      expires_at: session_expires_at(now)
    })
    |> Repo.insert()
    |> case do
      {:ok, session} ->
        {:ok, session}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_start_session(scope, attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp do_start_session(_scope, _attrs, 0), do: {:error, :public_id_collision}

  defp touch_session(%Session{} = session, attrs) do
    with {:ok, session} <- ensure_session_active(session) do
      now = utc_now()

      session
      |> Session.touch_changeset(%{
        status: "active",
        last_seen_at: now,
        expires_at: fetch_attr(attrs, :expires_at, session_expires_at(now))
      })
      |> Repo.update()
    end
  end

  defp do_append_user_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    Repo.transaction(fn ->
      session = Repo.get!(Session, session.id)

      case ensure_session_active(session) do
        {:ok, session} ->
          sequence = next_sequence(session)
          {content_redacted, redaction_metadata} = Redactor.redact(content)
          now = utc_now()

          message_attrs = %{
            tenant_id: scope.tenant_id,
            chat_session_id: session.id,
            role: "user",
            sequence: sequence,
            content_redacted: content_redacted,
            content_hash: :crypto.hash(:sha256, content_redacted),
            redaction_metadata: redaction_metadata,
            metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
            retention_until: retention_until(now)
          }

          with {:ok, message} <-
                 %Message{}
                 |> Message.create_changeset(message_attrs)
                 |> Repo.insert(),
               {:ok, session} <-
                 session
                 |> Session.touch_changeset(%{
                   status: "active",
                   last_seen_at: now,
                   expires_at: session_expires_at(now)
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
      {:ok, result} -> {:ok, result}
      {:error, error} -> {:error, error}
    end
  end

  defp next_sequence(%Session{} = session) do
    max_sequence =
      Message
      |> where([message], message.chat_session_id == ^session.id)
      |> select([message], max(message.sequence))
      |> Repo.one()

    (max_sequence || 0) + 1
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_session_active(%Session{status: "active"} = session) do
    if DateTime.compare(session.expires_at, utc_now()) == :gt do
      {:ok, session}
    else
      {:error, :session_expired}
    end
  end

  defp ensure_session_active(%Session{status: "closed"}), do: {:error, :session_closed}
  defp ensure_session_active(%Session{}), do: {:error, :session_expired}

  defp validate_user_message(content) when is_binary(content) do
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

  defp validate_user_message(_content), do: {:error, :message_required}

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take(["locale", "external_visitor_id"])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp session_expires_at(now), do: DateTime.add(now, recent_message_retention_days(), :day)
  defp retention_until(now), do: DateTime.add(now, recent_message_retention_days(), :day)

  defp recent_message_retention_days do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:recent_message_retention_days, 7)
  end

  defp max_user_message_characters do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:max_user_message_characters, 1_500)
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
