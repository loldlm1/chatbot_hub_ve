defmodule ChatbotHubVe.Chat.SessionStore do
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @session_collision_attempts 3

  def start_session(%Scope{} = scope, attrs \\ %{}) do
    do_start_session(scope, attrs, @session_collision_attempts)
  end

  def get(%Scope{} = scope, id) do
    Repo.get_by(Session, id: id, tenant_id: scope.tenant_id)
  end

  def get_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    Repo.get_by(Session, public_id: public_id, tenant_id: scope.tenant_id)
  end

  def get_by_public_id(%Scope{}, _public_id), do: nil

  def resume(%Scope{} = scope, public_id, attrs \\ %{}) when is_binary(public_id) do
    case get_by_public_id(scope, public_id) do
      %Session{} = session -> touch(session, attrs)
      nil -> {:error, :not_found}
    end
  end

  def resume_widget(%Scope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    with {:ok, %Session{} = session} <- resume(scope, public_id),
         :ok <- ensure_origin(session, origin) do
      {:ok, session}
    end
  end

  def resume_widget(%Scope{}, _public_id, _origin), do: {:error, :not_found}

  def close(%Scope{} = scope, public_id) do
    case get_by_public_id(scope, public_id) do
      %Session{} = session ->
        session
        |> Session.update_changeset(%{status: "closed"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def touch(%Session{} = session, attrs \\ %{}) do
    with {:ok, session} <- ensure_active(session) do
      now = utc_now()

      session
      |> Session.touch_changeset(%{
        last_seen_at: now,
        metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
        expires_at: fetch_attr(attrs, :expires_at, expires_at(now))
      })
      |> Repo.update()
    end
  end

  def ensure_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  def ensure_origin(%Session{origin: session_origin}, request_origin) do
    if session_origin == request_origin, do: :ok, else: {:error, :not_found}
  end

  def ensure_active(%Session{status: "active"} = session) do
    if DateTime.compare(session.expires_at, utc_now()) == :gt do
      {:ok, session}
    else
      {:error, :session_expired}
    end
  end

  def ensure_active(%Session{status: "closed"}), do: {:error, :session_closed}
  def ensure_active(%Session{}), do: {:error, :session_expired}

  def expires_at(now), do: DateTime.add(now, recent_message_retention_days(), :day)

  def retention_until(now), do: DateTime.add(now, recent_message_retention_days(), :day)

  def utc_now, do: DateTime.utc_now(:second)

  defp do_start_session(%Scope{} = scope, attrs, attempts) when attempts > 0 do
    now = utc_now()

    attrs =
      Map.merge(
        %{
          tenant_id: scope.tenant_id,
          public_id: Session.generate_public_id(),
          status: "active",
          started_at: now,
          last_seen_at: now,
          metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
          expires_at: expires_at(now)
        },
        Map.take(Map.new(attrs), [:origin, :anonymous_ref])
      )

    %Session{}
    |> Session.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, session} ->
        {:ok, session}

      {:error, changeset} ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_start_session(scope, attrs, attempts - 1)
        else
          {:error, changeset}
        end
    end
  end

  defp do_start_session(_scope, _attrs, 0), do: {:error, :public_id_collision}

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

  defp fetch_attr(attrs, key, default) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp recent_message_retention_days do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:recent_message_retention_days, 7)
  end
end
