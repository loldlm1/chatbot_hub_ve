defmodule AgenticAssistantPlatformVe.Chat.MessageStore do
  @moduledoc "Bounded redacted messages with paired sequence allocation."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Usage}
  alias AgenticAssistantPlatformVe.Chat.{Message, Redactor, Session, SessionStore}
  @private [log: false, telemetry_event: nil, timeout: 3_000]

  def validate_user_message(text) when is_binary(text) do
    cond do
      not String.valid?(text) -> {:error, :invalid_message}
      byte_size(text) > 8_000 -> {:error, :message_too_long}
      String.length(text) > 1_500 -> {:error, :message_too_long}
      String.trim(text) == "" -> {:error, :message_required}
      true -> {:ok, String.trim(text)}
    end
  end

  def validate_user_message(_), do: {:error, :message_required}

  def validate_answer(text) when is_binary(text) and byte_size(text) in 1..8_000 do
    if String.valid?(text) and String.trim(text) != "",
      do: :ok,
      else: {:error, :invalid_provider_response}
  end

  def validate_answer(_), do: {:error, :output_limit}

  def insert!(scope, session, role, sequence, content) do
    {text, redactions} = Redactor.redact(content)

    message =
      %Message{}
      |> Message.create_changeset(%{
        tenant_id: scope.tenant_id,
        chat_session_id: session.id,
        role: role,
        sequence: sequence,
        content_redacted: text,
        content_hash: :crypto.hash(:sha256, text),
        redaction_metadata: redactions,
        metadata: %{},
        retention_until: session.expires_at
      })
      |> Repo.insert!(@private)

    case Usage.record_message(scope, message) do
      {:ok, _event} -> message
      {:error, _reason} -> Repo.rollback(:usage_unavailable)
    end
  end

  def reserve_pair!(session) do
    sequence = (session.next_turn_sequence - 1) * 2 + 1

    session
    |> Ecto.Changeset.change(next_turn_sequence: session.next_turn_sequence + 1)
    |> Repo.update!(@private)

    sequence
  end

  def list_recent(scope, %Session{} = session, opts \\ []) do
    with :ok <- SessionStore.ensure_tenant(scope, session) do
      limit = Keyword.get(opts, :limit, 200)
      limit = if is_integer(limit) and limit in 1..200, do: limit, else: 200

      SessionStore.with_locked(scope, session.id, fn current ->
        now = SessionStore.utc_now()

        Repo.all(
          from(m in Message,
            where:
              m.tenant_id == ^scope.tenant_id and
                m.chat_session_id == ^current.id and m.retention_until > ^now,
            order_by: [desc: m.sequence],
            limit: ^limit
          ),
          @private
        )
        |> Enum.reverse()
      end)
      |> case do
        {:ok, rows} -> rows
        error -> error
      end
    end
  end

  def snapshot_rows!(scope, session, last_sequence) do
    covered = session.summary_covered_sequence || 0

    rows =
      Repo.all(
        from(m in Message,
          where:
            m.tenant_id == ^scope.tenant_id and
              m.chat_session_id == ^session.id and m.sequence > ^covered and
              m.sequence <= ^last_sequence,
          order_by: m.sequence,
          limit: 201,
          select: %{sequence: m.sequence, role: m.role, content_redacted: m.content_redacted}
        ),
        @private
      )

    if length(rows) > 200, do: Repo.rollback(:input_limit)
    rows
  end

  # Retained internal fixture/import operation uses the SAME allocator. It can
  # never occupy a reply slot already reserved by an accepted turn.
  def append_user(scope, session_or_id, content, _attrs \\ []) do
    with {:ok, content} <- validate_user_message(content) do
      identity = if is_struct(session_or_id, Session), do: session_or_id.id, else: session_or_id

      SessionStore.with_locked(scope, identity, fn session ->
        sequence = reserve_pair!(session)
        %{message: insert!(scope, session, "user", sequence, content)}
      end)
    end
  end
end
