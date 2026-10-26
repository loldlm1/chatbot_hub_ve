defmodule AgenticAssistantPlatformVeWeb.Api.V2.ChatStreamTest do
  use AgenticAssistantPlatformVeWeb.ConnCase, async: false
  alias AgenticAssistantPlatformVe.{Chat, Repo}
  alias AgenticAssistantPlatformVe.Chat.{EventStore, TurnLifecycle}

  defmodule SandboxEndpoint do
    def init(owner), do: owner

    def call(conn, owner) do
      Ecto.Adapters.SQL.Sandbox.allow(Repo, owner, self())
      send(owner, {:subscriber, self()})
      AgenticAssistantPlatformVeWeb.Endpoint.call(conn, [])
    end
  end

  @tag timeout: 45_000
  test "a healthy SSE reader detaches gracefully before the absolute lease and can replay" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    %{raw_token: token} = widget_key_fixture(scope)
    {:ok, %{session: session, capability: capability}} = Chat.create_conversation(scope, origin)

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "healthy_stream_expiry", "Hola")

    {:ok, running, _} = TurnLifecycle.claim(scope, turn.id)

    server =
      start_supervised!(
        {Bandit, plug: {SandboxEndpoint, self()}, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    path = "/api/v2/chat/conversations/#{session.public_id}/turns/#{turn.public_id}/events"

    headers = [
      {"authorization", "Bearer " <> token},
      {"origin", origin},
      {"x-conversation-capability", capability},
      {"accept", "text/event-stream"}
    ]

    started = System.monotonic_time(:millisecond)

    result =
      Req.get("http://127.0.0.1:#{port}" <> path,
        headers: headers,
        retry: false,
        decode_body: false,
        receive_timeout: 35_000
      )

    assert {:ok, %Req.Response{status: 200, body: body}} = result
    assert System.monotonic_time(:millisecond) - started < 33_000
    assert body =~ "turn.started"
    assert Repo.get!(Chat.Turn, turn.id).status == "running"

    assert eventually(fn ->
             :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
           end)

    {:ok, page} = Chat.events_after(scope, session.public_id, turn.public_id, 0)
    {:ok, _} = Chat.cancel_turn(scope, session.public_id, origin, running.public_id)
    ctx = %{base_url: "http://127.0.0.1:#{port}", widget_token: token, origin: origin}
    conversation = %{id: session.public_id, capability: capability}

    assert {:ok, [%{"type" => "turn.cancelled"}]} =
             AgenticAssistantPlatformVe.Assistant.LiveHTTP.events(
               ctx,
               conversation,
               %{"events" => path},
               System.monotonic_time(:millisecond) + 5_000,
               page.cursor
             )

    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
  end

  @tag timeout: 45_000
  test "HTTP2 flow control cannot pin a subscriber beyond its absolute lease or cancel inference" do
    scope = scope_fixture()
    origin = origin_fixture(scope).origin
    %{raw_token: token} = widget_key_fixture(scope)
    {:ok, %{session: session, capability: capability}} = Chat.create_conversation(scope, origin)

    {:ok, turn, :created} =
      Chat.submit_turn(scope, session.public_id, origin, "http2_blocked_stream", "Hola")

    {:ok, running, _} = TurnLifecycle.claim(scope, turn.id)
    # JSON escaping makes these bounded synthetic deltas large enough to block
    # multiple native writes without exceeding the 8 KiB text allowance.
    for _ <- 1..2 do
      assert :ok =
               EventStore.append(scope, running, %{
                 type: :delta,
                 text: String.duplicate(<<1>>, 4_000)
               })
    end

    server =
      start_supervised!(
        {Bandit,
         plug: {SandboxEndpoint, self()},
         ip: {127, 0, 0, 1},
         port: 0,
         startup_log: false,
         http_1_options: [enabled: false]}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)

    {:ok, client} =
      Mint.HTTP2.connect(:http, "127.0.0.1", port,
        mode: :passive,
        client_settings: [initial_window_size: 1]
      )

    path = "/api/v2/chat/conversations/#{session.public_id}/turns/#{turn.public_id}/events"

    {:ok, client, _} =
      Mint.HTTP2.request(
        client,
        "GET",
        path,
        [
          {"authorization", "Bearer " <> token},
          {"origin", origin},
          {"x-conversation-capability", capability},
          {"accept", "text/event-stream"}
        ],
        nil
      )

    assert_receive {:subscriber, owner}, 2_000
    monitor = Process.monitor(owner)
    started = System.monotonic_time(:millisecond)
    # Return only 1 KiB/s of stream credit. This makes legitimate progress above
    # Bandit's minimum rate while keeping its second large write blocked at 30s.
    # The independent application lease must end the request first.
    credit = Task.async(fn -> slowly_credit(client, 1) end)
    assert_receive {:DOWN, ^monitor, :process, ^owner, :killed}, 33_000
    assert System.monotonic_time(:millisecond) - started <= 33_000

    assert eventually(fn ->
             :sys.get_state(AgenticAssistantPlatformVe.Chat.StreamAdmission).global_count == 0
           end)

    assert Repo.get!(Chat.Turn, turn.id).status == "running"
    assert Repo.aggregate(AgenticAssistantPlatformVe.Assistant.RunRequest, :count) == 0
    Task.shutdown(credit, :brutal_kill)
    Mint.HTTP2.close(client)
    {:ok, _} = Chat.cancel_turn(scope, session.public_id, origin, running.public_id)
  end

  defp slowly_credit(client, step) do
    receive do
    after
      1_000 ->
        case Mint.HTTP2.put_settings(client, initial_window_size: 1 + step * 1_024) do
          {:ok, client} -> slowly_credit(client, step + 1)
          {:error, _, _} -> :ok
        end
    end
  end

  defp eventually(fun, left \\ 100)

  defp eventually(fun, left) when left > 0 do
    if fun.(),
      do: true,
      else:
        (
          Process.sleep(10)
          eventually(fun, left - 1)
        )
  end

  defp eventually(_, 0), do: false
end
