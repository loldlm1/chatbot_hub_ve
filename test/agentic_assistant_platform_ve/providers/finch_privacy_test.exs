defmodule AgenticAssistantPlatformVe.Providers.FinchPrivacyTest do
  use ExUnit.Case, async: false

  @finch __MODULE__.Client
  @secret "synthetic-finch-private-sentinel"
  @events for event <- [:request, :queue, :connect, :send, :recv, :privacy],
              phase <- [:start, :stop, :exception],
              do: [:finch, event, phase]

  defmodule WirePlug do
    def init(owner), do: owner

    def call(conn, owner) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(owner, {:wire, Plug.Conn.get_http_protocol(conn), conn.req_headers, body})

      if conn.request_path == "/fail" do
        {:ok, _conn} =
          conn
          |> Plug.Conn.send_chunked(200)
          |> Plug.Conn.chunk("synthetic-finch-private-sentinel")

        Process.exit(self(), :kill)
      else
        conn
        |> Plug.Conn.put_resp_header("x-private", "synthetic-finch-private-sentinel")
        |> Plug.Conn.send_resp(200, "synthetic-finch-private-sentinel")
      end
    end
  end

  setup do
    owner = self()
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach_many(
        id,
        @events ++ [[:finch, :privacy]],
        fn event, measures, meta, _ ->
          if meta[:name] == @finch, do: send(owner, {:finch_event, event, measures, meta})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(id) end)
    :ok
  end

  test "every emission helper projects metadata and numeric measurements before handlers run" do
    meta = %{name: @finch, request: @secret, error: @secret, host: @secret, private: @secret}
    start = Finch.Telemetry.start(:privacy, meta, %{idle_time: 0, private: @secret})
    Finch.Telemetry.stop(:privacy, start, Map.put(meta, :result, {:ok, @secret}))
    Finch.Telemetry.exception(:privacy, start, :error, @secret, [@secret], meta)
    Finch.Telemetry.event(:privacy, %{duration: 0, private: @secret}, meta)
    events = collect_events()
    assert length(events) == 4
    assert Enum.any?(events, fn {_, _, m} -> m[:kind] == :error end)
    assert_safe(events)
  end

  test "span preserves return forms, numeric measurements and correlation without capturing payloads" do
    for form <- [:pair, :triple] do
      result =
        Finch.Telemetry.span(:privacy, %{name: @finch, request: @secret}, fn ->
          case form do
            :pair -> {@secret, %{name: @finch, headers: [@secret]}}
            :triple -> {@secret, %{idle_time: 0, private: @secret}, %{name: @finch}}
          end
        end)

      assert result == @secret
      [start, stop] = collect_events()
      assert elem(start, 0) == [:finch, :privacy, :start]
      assert elem(stop, 0) == [:finch, :privacy, :stop]
      assert is_reference(elem(start, 2).telemetry_span_context)
      assert elem(start, 2).telemetry_span_context == elem(stop, 2).telemetry_span_context
      assert is_integer(elem(start, 1).monotonic_time)
      assert is_integer(elem(stop, 1).duration)
      assert_safe([start, stop])
    end
  end

  test "span keeps original error throw and exit semantics while emitting bounded exceptions" do
    for kind <- [:error, :throw, :exit] do
      assert catch_kind(kind, fn ->
               Finch.Telemetry.span(:privacy, %{name: @finch}, fn ->
                 :erlang.raise(kind, @secret, [])
               end)
             end) == @secret

      [start, exception] = collect_events()
      assert elem(exception, 0) == [:finch, :privacy, :exception]
      assert elem(exception, 2).kind == kind
      assert elem(start, 2).telemetry_span_context == elem(exception, 2).telemetry_span_context
      assert_safe([start, exception])
    end
  end

  test "streamed wire failure preserves the error accumulator and emits only its safe result tag" do
    server =
      start_supervised!(
        {Bandit, plug: {WirePlug, self()}, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    start_supervised!({Finch, name: @finch, pools: %{default: [protocols: [:http1]]}})
    request = Finch.build(:post, "http://127.0.0.1:#{port}/fail", [], @secret)

    assert {:error, _reason, @secret} =
             Finch.stream(request, @finch, "", fn
               {:data, data}, acc -> acc <> data
               _, acc -> acc
             end)

    events = collect_events()

    assert Enum.any?(events, fn {name, _, meta} ->
             name == [:finch, :request, :stop] and meta[:result] == :error
           end)

    assert_safe(events)
  end

  for protocol <- [:http1, :http2] do
    @protocol protocol
    test "#{protocol} wire payloads and caller results survive without raw telemetry" do
      server =
        start_supervised!(
          {Bandit,
           plug: {WirePlug, self()},
           ip: {127, 0, 0, 1},
           port: 0,
           startup_log: false,
           http_1_options: [enabled: @protocol == :http1]}
        )

      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
      start_supervised!({Finch, name: @finch, pools: %{default: [protocols: [@protocol]]}})

      request =
        Finch.build(
          :post,
          "http://127.0.0.1:#{port}/?private=#{@secret}",
          [{"authorization", "Bearer " <> @secret}],
          @secret
        )
        |> Map.put(:private, %{secret: @secret})

      assert {:ok, %{body: @secret}} = Finch.request(request, @finch)
      assert_receive {:wire, selected, headers, @secret}
      assert selected == if(@protocol == :http1, do: :"HTTP/1.1", else: :"HTTP/2")
      assert {"authorization", "Bearer " <> @secret} in headers

      assert {:ok, @secret} =
               Finch.stream(request, @finch, "", fn
                 {:data, data}, acc -> acc <> data
                 _, acc -> acc
               end)

      assert_receive {:wire, ^selected, _, @secret}

      assert catch_kind(:throw, fn ->
               Finch.stream(request, @finch, nil, fn _, _ -> throw(@secret) end)
             end) == @secret

      assert_receive {:wire, ^selected, _, @secret}
      events = collect_events()
      assert Enum.any?(events, fn {name, _, _} -> name == [:finch, :request, :stop] end)
      assert Enum.any?(events, fn {name, _, _} -> name == [:finch, :recv, :stop] end)
      assert Enum.any?(events, fn {name, _, _} -> name == [:finch, :recv, :exception] end)
      assert_safe(events)
    end
  end

  defp assert_safe(events) do
    refute inspect(events, limit: :infinity, printable_limit: :infinity) =~ @secret

    for {_, measurements, metadata} <- events do
      assert Enum.all?(measurements, fn {_, value} -> is_number(value) end)

      assert Map.keys(metadata) --
               [
                 :name,
                 :pool,
                 :scheme,
                 :port,
                 :status,
                 :kind,
                 :telemetry_span_context,
                 :error,
                 :result
               ] == []
    end
  end

  defp collect_events(acc \\ []) do
    receive do
      {:finch_event, name, measurements, metadata} ->
        collect_events([{name, measurements, metadata} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp catch_kind(kind, fun) do
    fun.()
  catch
    ^kind, reason -> reason
  end
end
