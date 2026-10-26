defmodule AgenticAssistantPlatformVeWeb.HttpPrivacyTest do
  use ExUnit.Case, async: false
  @secret "synthetic-private-http-sentinel"
  @client __MODULE__.Client

  defmodule CrashPlug do
    def init(opts), do: opts

    def call(_conn, _) do
      send(
        Process.whereis(AgenticAssistantPlatformVeWeb.HttpPrivacyTest.Owner),
        {:entered, self()}
      )

      receive do
        :continue -> raise("synthetic-private-http-sentinel")
      end
    end
  end

  defmodule ClosedWireProbe do
    def init(opts), do: opts

    def call(conn, _) do
      result = AgenticAssistantPlatformVeWeb.HttpBoundary.call(conn, plug: CrashPlug)

      send(
        Process.whereis(AgenticAssistantPlatformVeWeb.HttpPrivacyTest.Owner),
        :boundary_returned
      )

      result
    end
  end

  @events for(phase <- [:start, :stop, :exception], do: [:bandit, :request, phase]) ++
            for(
              owner <- [:endpoint, :router_dispatch],
              phase <- [:start, :stop, :exception],
              do: [:phoenix, owner, phase]
            ) ++
            [[:phoenix, :error_rendered]] ++
            for(
              phase <- [
                :start,
                :stop,
                :exception,
                :recv,
                :async_recv,
                :send,
                :send_error,
                :recv_error
              ],
              do: [:thousand_island, :connection, phase]
            )

  defmodule WirePlug do
    def init(owner), do: owner

    def call(conn, owner) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(owner, {:received, Plug.Conn.get_http_protocol(conn), body})

      conn
      |> Plug.Conn.put_resp_header("x-private", "synthetic-private-http-sentinel")
      |> Plug.Conn.send_resp(200, "synthetic-private-http-sentinel")
    end
  end

  setup do
    owner = self()
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        id,
        @events,
        fn name, measurements, metadata, _ ->
          send(owner, {:observed, name, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(id) end)
    :ok
  end

  for protocol <- [:http1, :http2] do
    @protocol protocol
    test "#{protocol} HTTP retains wire bytes but never emits private data to telemetry" do
      server =
        start_supervised!(
          {Bandit,
           plug: {WirePlug, self()},
           ip: {127, 0, 0, 1},
           port: 0,
           startup_log: false,
           http_1_options: [enabled: @protocol == :http1]}
        )

      {:ok, {_, port}} = ThousandIsland.listener_info(server)
      start_supervised!({Finch, name: @client, pools: %{default: [protocols: [@protocol]]}})

      request =
        Finch.build(
          :post,
          "http://127.0.0.1:#{port}/?private=#{@secret}",
          [{"authorization", "Bearer " <> @secret}, {"x-conversation-capability", @secret}],
          @secret
        )

      assert {:ok, %{body: @secret}} = Finch.request(request, @client)
      assert_receive {:received, selected, @secret}
      assert selected == if(@protocol == :http1, do: :"HTTP/1.1", else: :"HTTP/2")

      assert_receive {:observed, [:bandit, :request, :stop], stop_measurements, stop_metadata},
                     1_000

      assert_receive {:observed, [:thousand_island, :connection, :send], send_measurements,
                      send_metadata},
                     1_000

      events = [
        {[:bandit, :request, :stop], stop_measurements, stop_metadata},
        {[:thousand_island, :connection, :send], send_measurements, send_metadata} | collect()
      ]

      assert Enum.any?(events, fn {name, _, _} -> name == [:bandit, :request, :start] end)

      assert Enum.any?(events, fn {name, _, _} ->
               name == [:thousand_island, :connection, :send]
             end)

      refute inspect(events, limit: :infinity, printable_limit: :infinity) =~ @secret

      assert Enum.all?(events, fn {_, measurements, _} ->
               Enum.all?(measurements, fn {_, v} -> is_number(v) end)
             end)
    end
  end

  test "native span exception boundaries discard arbitrary reason, stacktrace and incoming data" do
    bandit = Bandit.Telemetry.start_span(:request, %{private: @secret}, %{conn: @secret})
    Bandit.Telemetry.span_exception(bandit, :error, @secret, [@secret])

    island =
      ThousandIsland.Telemetry.start_span(:connection, %{data: @secret}, %{
        handler: Bandit.InitialHandler,
        private: @secret
      })

    ThousandIsland.Telemetry.exception_span(island, :throw, @secret, [@secret])
    events = collect()
    assert length(events) == 4
    refute inspect(events, limit: :infinity, printable_limit: :infinity) =~ @secret
    refute inspect(bandit) =~ @secret
    refute inspect(island) =~ @secret
  end

  test "real Endpoint success, parser failure and unknown routes never emit credentials or bodies" do
    server =
      start_supervised!(
        {Bandit,
         plug: AgenticAssistantPlatformVeWeb.Endpoint,
         ip: {127, 0, 0, 1},
         port: 0,
         startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    start_supervised!({Finch, name: @client})

    for {path, body, expected} <- [
          {"/up", nil, 200},
          {"/missing", nil, 404},
          {"/api/v1/storefront/search", @secret, 400}
        ] do
      request =
        Finch.build(
          if(body, do: :post, else: :get),
          "http://127.0.0.1:#{port}#{path}?private=#{@secret}",
          [{"authorization", "Bearer " <> @secret}, {"content-type", "application/json"}],
          body
        )

      assert {:ok, %{status: ^expected}} = Finch.request(request, @client)
    end

    events = collect()
    assert Enum.any?(events, fn {name, _, _} -> name == [:bandit, :request, :start] end)
    refute inspect(events, limit: :infinity, printable_limit: :infinity) =~ @secret
  end

  test "a closed wire cannot let an error-response failure escape the private boundary" do
    Process.register(self(), __MODULE__.Owner)

    server =
      start_supervised!(
        {Bandit, plug: ClosedWireProbe, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false])

    :ok =
      :gen_tcp.send(
        socket,
        "GET /up HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer #{@secret}\r\n\r\n"
      )

    assert_receive {:entered, owner}, 2_000
    :ok = :inet.setopts(socket, linger: {true, 0})
    :ok = :gen_tcp.close(socket)
    send(owner, :continue)
    assert_receive :boundary_returned, 2_000
    refute inspect(collect(), limit: :infinity, printable_limit: :infinity) =~ @secret
  end

  test "unsupported and missing media types cannot bypass the v2 body ceiling" do
    server =
      start_supervised!(
        {Bandit,
         plug: AgenticAssistantPlatformVeWeb.Endpoint,
         ip: {127, 0, 0, 1},
         port: 0,
         startup_log: false}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    start_supervised!({Finch, name: @client})

    for headers <- [[], [{"content-type", "text/plain"}]] do
      request =
        Finch.build(
          :post,
          "http://127.0.0.1:#{port}/api/v2/chat/conversations",
          headers,
          String.duplicate("x", 16_385)
        )

      assert {:ok, %{status: 413}} = Finch.request(request, @client)
    end
  end

  defp collect(acc \\ []) do
    receive do
      {:observed, name, measures, metadata} -> collect([{name, measures, metadata} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
