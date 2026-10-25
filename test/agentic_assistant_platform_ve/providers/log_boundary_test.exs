defmodule AgenticAssistantPlatformVe.Providers.LogBoundaryTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import AgenticAssistantPlatformVe.ProviderTransportFixture

  defmodule Handler do
    def log(event, %{config: %{owner: owner}}), do: send(owner, {:structured_log, event})
  end

  defmodule CrashProbe do
    use GenServer
    def init(state), do: {:ok, state}
    def handle_call(:crash, _from, _state), do: raise("synthetic-crash-reason")
  end

  test "provider redirects neither resend prompts nor expose private locations" do
    :ok = :logger.add_handler(__MODULE__, Handler, %{config: %{owner: self()}})
    on_exit(fn -> :logger.remove_handler(__MODULE__) end)
    parent = self()

    log =
      capture_log(fn ->
        for mode <- [:invoke, :stream_typed_events] do
          source = Bypass.open()
          target = Bypass.open()

          Bypass.stub(target, "POST", "/synthetic-private-location", fn conn ->
            send(parent, :unexpected_redirect)
            json(conn, completion())
          end)

          Bypass.expect_once(source, fn conn ->
            conn
            |> Plug.Conn.put_resp_header(
              "location",
              "http://localhost:#{target.port}/synthetic-private-location"
            )
            |> Plug.Conn.resp(307, "")
          end)

          result =
            apply(AgenticAssistantPlatformVe.Providers.Model, mode, [
              model(),
              [BeamWeaver.Core.Message.user("synthetic-private-prompt")],
              options(source)
            ])

          case result do
            {:ok, stream} when mode == :stream_typed_events ->
              assert [%{event: %BeamWeaver.Stream.Events.Error{}}] = Enum.to_list(stream)

            result ->
              assert match?({:error, _}, result)
          end

          refute_receive :unexpected_redirect
        end
      end)

    refute log =~ "synthetic-private-"

    drain = fn drain ->
      receive do
        {:structured_log, event} ->
          refute inspect(event, limit: :infinity) =~ "synthetic-private-"
          drain.(drain)
      after
        0 -> :ok
      end
    end

    drain.(drain)
  end

  test "a failing cancellation registrar closes its newly created stream process" do
    bypass = Bypass.open()

    Bypass.stub(bypass, "POST", "/v1/chat/completions", fn conn ->
      sse(conn, [frame(%{"content" => "hello"}, "stop")])
    end)

    owner = self()

    register = fn _cancel ->
      {:links, links} = Process.info(self(), :links)

      for pid <- links, is_pid(pid) do
        case Process.info(pid, :dictionary) do
          {:dictionary, dictionary} ->
            if Keyword.get(dictionary, :"$initial_call") == {ReqLLM.StreamServer, :init, 1},
              do: send(owner, {:owned_stream, pid})

          _ ->
            :ok
        end
      end

      raise "synthetic registrar failure"
    end

    opts = Keyword.put(options(bypass), :register_cancel, register)

    {:ok, stream} =
      AgenticAssistantPlatformVe.Providers.Model.stream_typed_events(
        model(),
        [BeamWeaver.Core.Message.user("Hi")],
        opts
      )

    assert [%{event: %BeamWeaver.Stream.Events.Error{}}] = Enum.to_list(stream)
    assert_receive {:owned_stream, pid}
    refute Process.alive?(pid)
  end

  test "actual OTP termination reports are sanitized before structured and rendered handlers" do
    :ok = :logger.add_handler(__MODULE__, Handler, %{config: %{owner: self()}})
    on_exit(fn -> :logger.remove_handler(__MODULE__) end)

    log =
      capture_log(fn ->
        {:ok, pid} =
          GenServer.start(CrashProbe, %ReqLLM.StreamServer{
            canonical_json: %{prompt: "synthetic-private-prompt"},
            headers: [{"authorization", "synthetic-private-key"}]
          })

        assert catch_exit(GenServer.call(pid, :crash))
      end)

    assert log =~ "Provider library diagnostic; payload omitted"
    refute log =~ "synthetic-private-"
    refute log =~ "synthetic-crash-reason"

    assert_receive {:structured_log,
                    %{msg: {:string, "Provider library diagnostic; payload omitted"}} = event}

    refute inspect(event) =~ "synthetic-private-"
    assert Enum.all?(Map.keys(event.meta), &(&1 in [:mfa, :time, :pid, :gl]))
  end
end
