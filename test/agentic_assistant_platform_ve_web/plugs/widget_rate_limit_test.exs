defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetRateLimitTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  import Plug.Conn
  alias AgenticAssistantPlatformVeWeb.Plugs.{WidgetRateLimit, WidgetClientIP}

  setup do
    limits = Application.fetch_env!(:agentic_assistant_platform_ve, :widget_rate_limits)
    proxies = Application.get_env(:agentic_assistant_platform_ve, :widget_trusted_proxies, [])

    Application.put_env(:agentic_assistant_platform_ve, :widget_rate_limits,
      session_create: [scale: 60_000, limit: 2],
      session_snapshot: [scale: 60_000, limit: 2],
      message_create: [scale: 60_000, limit: 30],
      message_stream: [scale: 60_000, limit: 30],
      message_session: [scale: 60_000, limit: 2],
      message_tenant: [scale: 60_000, limit: 3],
      auth_failure: [scale: 60_000, limit: 2]
    )

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :widget_rate_limits, limits)
      Application.put_env(:agentic_assistant_platform_ve, :widget_trusted_proxies, proxies)
    end)

    scope = scope_fixture()
    session = chat_session_fixture(scope)
    %{scope: scope, session: session}
  end

  test "caller organization IDs cannot replace the authenticated scope bucket", f do
    for value <- ["caller-one", "caller-two"] do
      conn = request(f, 1) |> Map.put(:params, %{"organization_public_id" => value})
      refute WidgetRateLimit.call(conn, mode: :session_create).halted
    end

    denied =
      request(f, 1)
      |> Map.put(:params, %{"organization_public_id" => "caller-three"})
      |> WidgetRateLimit.call(mode: :session_create)

    assert denied.status == 429
    assert get_resp_header(denied, "retry-after") != []
  end

  test "rotating IPs cannot bypass a session submission ceiling", f do
    refute WidgetRateLimit.call(request(f, 1), mode: :message_create).halted
    refute WidgetRateLimit.call(request(f, 2), mode: :message_stream).halted
    assert WidgetRateLimit.call(request(f, 3), mode: :message_create).status == 429
  end

  test "rotating sessions and IPs cannot bypass the tenant ceiling", f do
    for ip <- 1..3 do
      session = chat_session_fixture(f.scope, origin: f.session.origin)

      refute WidgetRateLimit.call(request(%{f | session: session}, ip), mode: :message_create).halted
    end

    assert WidgetRateLimit.call(request(f, 4), mode: :message_create).status == 429
  end

  test "failed authentication has a caller-independent IP ceiling", f do
    assert :ok = WidgetRateLimit.hit_auth_failure(request(f, 1), "caller-one")
    assert :ok = WidgetRateLimit.hit_auth_failure(request(f, 1), "caller-two")

    assert {:rate_limited, retry} =
             WidgetRateLimit.hit_auth_failure(request(f, 1), "caller-three")

    assert retry > 0
  end

  test "only explicitly trusted proxy hops can influence client IP", f do
    Application.put_env(:agentic_assistant_platform_ve, :widget_trusted_proxies, ["10.0.0.0/8"])
    untrusted = request(f, 9) |> put_req_header("x-forwarded-for", "1.2.3.4")
    assert WidgetClientIP.address(untrusted) == "192.0.2.9"

    trusted =
      %{request(f, 1) | remote_ip: {10, 0, 0, 1}}
      |> put_req_header("x-forwarded-for", "8.8.8.8, 192.0.2.7, 10.0.0.2")

    assert WidgetClientIP.address(trusted) == "192.0.2.7"
    malformed = trusted |> put_req_header("x-forwarded-for", "invalid, 192.0.2.7")
    assert WidgetClientIP.address(malformed) == "10.0.0.1"
    raw = trusted |> put_req_header("x-forwarded-for", <<255>>)
    assert WidgetClientIP.address(raw) == "10.0.0.1"
    assert :ok = WidgetRateLimit.hit_auth_failure(raw, "invalid-token")
  end

  defp request(f, ip) do
    Plug.Test.conn(:post, "/")
    |> Map.put(:params, %{})
    |> Map.put(:query_params, %{})
    |> Map.put(:body_params, %{})
    |> Map.put(:remote_ip, {192, 0, 2, ip})
    |> Map.put(:path_params, %{"session_id" => f.session.public_id})
    |> assign(:tenant_scope, f.scope)
    |> assign(:tenant_public_id, f.scope.tenant_public_id)
    |> assign(:widget_origin, f.session.origin)
  end
end
