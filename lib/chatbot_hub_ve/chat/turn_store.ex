defmodule ChatbotHubVe.Chat.TurnStore do
  @moduledoc """
  Tenant-scoped widget turn lookup, creation, listing, and retry entrypoints.

  `ChatbotHubVe.Chat` remains the public context facade; this module keeps the
  persistence-heavy turn operations cohesive and independently testable.
  """

  import Ecto.Query

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.MessageStore
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionStore
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.TurnLifecycle
  alias ChatbotHubVe.Chat.Workers.TurnWorker
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Usage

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

  def retry(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
         %Turn{} = turn <- get_by_public_id(scope, session, turn_public_id),
         {:ok, turn} <- TurnLifecycle.requeue_failed(scope, turn),
         {:ok, _job} <- TurnWorker.enqueue(scope.tenant_id, turn.id) do
      {:ok, turn}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def retry(%Scope{}, _session_public_id, _turn_public_id), do: {:error, :not_found}

  def request_cancellation(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    with %Session{} = session <- SessionStore.get_by_public_id(scope, session_public_id),
         %Turn{} = turn <- get_by_public_id(scope, session, turn_public_id),
         {:ok, turn, transition} <-
           TurnLifecycle.request_cancellation(scope, turn, source: "widget") do
      {:ok, turn, transition}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def request_cancellation(%Scope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def get(%Scope{} = scope, id) when is_integer(id) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id and turn.id == ^id)
    |> preload([:session, :user_message, :assistant_message])
    |> Repo.one()
  end

  def get(%Scope{}, _id), do: nil

  def get_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    Turn
    |> where(
      [turn],
      turn.tenant_id == ^scope.tenant_id and turn.chat_session_id == ^session.id and
        turn.public_id == ^public_id
    )
    |> preload([:session, :user_message, :assistant_message])
    |> Repo.one()
  end

  def get_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def list_recent(%Scope{} = scope, %Session{} = session, opts \\ []) do
    with :ok <- SessionStore.ensure_tenant(scope, session) do
      Turn
      |> where([turn], turn.tenant_id == ^scope.tenant_id)
      |> where([turn], turn.chat_session_id == ^session.id)
      |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
      |> limit(^Keyword.get(opts, :limit, 12))
      |> preload([:user_message, :assistant_message])
      |> Repo.all()
    end
  end

  defp create_or_get(
         %Scope{} = scope,
         %Session{} = session,
         content,
         client_turn_id,
         attrs
       ) do
    Repo.transaction(fn ->
      session =
        Session
        |> where([candidate], candidate.id == ^session.id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      with {:ok, session} <- SessionStore.ensure_active(session) do
        case Repo.get_by(Turn,
               tenant_id: scope.tenant_id,
               chat_session_id: session.id,
               client_turn_id: client_turn_id
             ) do
          %Turn{} = turn ->
            {:existing, TurnLifecycle.preload(turn)}

          nil ->
            now = SessionStore.utc_now()
            {content_redacted, redaction_metadata} = Redactor.redact(content)

            message_attrs =
              MessageStore.widget_user_attrs(
                scope,
                session,
                MessageStore.next_sequence(session),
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
                   |> Turn.create_changeset(%{
                     tenant_id: scope.tenant_id,
                     chat_session_id: session.id,
                     user_message_id: user_message.id,
                     client_turn_id: client_turn_id,
                     metadata: safe_metadata(fetch_attr(attrs, :metadata, %{}))
                   })
                   |> Repo.insert(),
                 {:ok, session} <-
                   session
                   |> Session.touch_changeset(%{
                     status: "active",
                     last_seen_at: now,
                     expires_at: SessionStore.expires_at(now)
                   })
                   |> Repo.update() do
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
        _ignored = Usage.record_message(scope, user_message)

        if fetch_attr(attrs, :enqueue?, true) == false do
          {:ok, %{turn: turn, created?: true}}
        else
          with {:ok, _job} <- TurnWorker.enqueue(scope.tenant_id, turn.id) do
            {:ok, %{turn: turn, created?: true}}
          end
        end

      {:error, reason} ->
        {:error, reason}
    end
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
