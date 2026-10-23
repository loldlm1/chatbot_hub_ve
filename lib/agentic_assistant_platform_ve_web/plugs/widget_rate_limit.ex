defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimit do
  import Plug.Conn
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{RateLimit, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.Scope
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVeWeb.Api.V1.Widget.ErrorHelpers
  alias AgenticAssistantPlatformVeWeb.Plugs.WidgetClientIP

  def init(opts), do: opts

  def call(conn, opts) do
    mode = Keyword.fetch!(opts, :mode)

    case admission(conn, mode) do
      {:allow, _count} ->
        conn

      {:deny, retry_after} ->
        conn
        |> put_resp_header("retry-after", retry_after_seconds(retry_after))
        |> ErrorHelpers.send_error(429, error_code(mode), "Too many requests")
    end
  end

  def hit_auth_failure(conn, _caller_public_id) do
    {scale, limit} = limit_for(:auth_failure)
    # Supplied scope/origin cannot partition a pre-authentication attack ceiling.
    case RateLimit.hit_many([{"widget:auth:ip:" <> WidgetClientIP.address(conn), scale, limit}]) do
      {:allow, _} -> :ok
      {:deny, retry} -> {:rate_limited, retry}
    end
  end

  defp admission(conn, mode) do
    with {:ok, scope} <- scope(conn),
         {:ok, origin} <-
           TenantOrigin.normalize_origin(
             conn.assigns[:widget_origin] || conn.assigns[:organization_widget_origin]
           ) do
      ip = WidgetClientIP.address(conn)
      scope_key = inspect(scope)
      session = authorized_session(conn, scope, origin)
      buckets = buckets(conn, mode, scope_key, session, ip, origin)
      {scale, limit} = limit_for(mode)
      local_key = "widget:local:#{mode}:#{scope_key}:#{session || :none}:#{ip}:#{origin}"
      # The existing local ETS gate is only a cheap rejection; shared Postgres
      # independently enforces each dimension across every node.
      case RateLimit.hit(local_key, scale, limit) do
        {:allow, _} -> RateLimit.hit_many(buckets)
        {:deny, retry} -> {:deny, retry}
      end
    else
      _ -> {:deny, 60_000}
    end
  rescue
    _exception -> {:deny, 60_000}
  catch
    :exit, _ -> {:deny, 60_000}
  end

  defp buckets(_conn, :session_create, scope, _session, ip, origin) do
    {scale, limit} = limit_for(:session_create)
    [{"widget:start:#{ip}:#{origin}", scale, limit}, {"widget:start:#{scope}", scale, 120}]
  end

  defp buckets(_conn, :session_snapshot, scope, session, ip, _origin) do
    {scale, limit} = limit_for(:session_snapshot)

    [{"widget:snapshot:#{scope}:#{ip}", scale, limit}] ++
      if(session, do: [{"widget:snapshot:#{scope}:#{session}", scale, limit}], else: [])
  end

  defp buckets(conn, mode, scope, session, ip, origin)
       when mode in [:message_create, :message_stream] do
    {ip_scale, ip_limit} = limit_for(:message_create)
    {session_scale, session_limit} = limit_for(:message_session, {60_000, 10})
    {tenant_scale, tenant_limit} = limit_for(:message_tenant, {60_000, 120})

    connection_buckets =
      if mode == :message_stream do
        {scale, limit} = limit_for(:message_stream)
        [{"widget:stream:#{scope}:#{ip}:#{session || :none}", scale, limit}]
      else
        []
      end

    submissions =
      if conn.private[:phoenix_action] == :cancel do
        []
      else
        [
          {"widget:submission:ip:#{ip}:#{origin}", ip_scale, ip_limit},
          {"widget:submission:scope:#{scope}", tenant_scale, tenant_limit}
        ] ++
          if(session,
            do: [{"widget:submission:session:#{scope}:#{session}", session_scale, session_limit}],
            else: []
          )
      end

    connection_buckets ++ submissions
  end

  defp scope(%{
         assigns: %{tenant_scope: %AgenticAssistantPlatformVe.Tenants.Scope{tenant_id: id}}
       }),
       do: {:ok, {:tenant, id}}

  defp scope(%{
         assigns: %{
           assistant_runtime_scope: %AgenticAssistantPlatformVe.Assistants.RuntimeScope{
             scope_type: "organization",
             organization_id: id
           }
         }
       }),
       do: {:ok, {:organization, id}}

  defp scope(_), do: {:error, :scope_unavailable}

  defp authorized_session(conn, scope, origin) do
    case conn.path_params["session_id"] do
      "chat_sess_" <> _ = id when byte_size(id) <= 128 ->
        sessions = Scope.owned_query(Session, scope)

        Repo.one(
          from(s in sessions, where: s.public_id == ^id and s.origin == ^origin, select: s.id),
          log: false
        )

      _ ->
        nil
    end
  end

  defp limit_for(mode, default \\ nil) do
    config = Application.get_env(:agentic_assistant_platform_ve, :widget_rate_limits, [])[mode]
    if config, do: {Keyword.fetch!(config, :scale), Keyword.fetch!(config, :limit)}, else: default
  end

  defp error_code(:session_snapshot), do: "session_snapshot_rate_limited"
  defp error_code(_mode), do: "rate_limited"
  defp retry_after_seconds(retry), do: (retry + 999) |> div(1000) |> max(1) |> Integer.to_string()
end
