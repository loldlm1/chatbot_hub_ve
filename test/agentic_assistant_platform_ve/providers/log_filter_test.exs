defmodule AgenticAssistantPlatformVe.Providers.LogFilterTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Providers.LogFilter

  test "library diagnostics discard structured messages and untrusted metadata" do
    for module <- [
          ReqLLM.Streaming.Failure,
          BeamWeaver.Core.ChatModel,
          Finch.HTTP2.Pool,
          Req.Finch,
          Mint.HTTP2,
          Bandit.Pipeline,
          ThousandIsland.Handler
        ] do
      event = %{
        level: :warning,
        msg: {:report, %{body: "private-body", headers: [authorization: "private-key"]}},
        meta: %{mfa: {module, :invoke, 3}, nested: %{token: "private-token"}, time: 123}
      }

      filtered = LogFilter.filter(event, nil)
      assert is_map(filtered)
      assert filtered.msg == {:string, "Provider library diagnostic; payload omitted"}
      assert filtered.meta == %{mfa: {module, :invoke, 3}, time: 123}
      refute inspect(filtered) =~ "private-"
    end
  end

  test "unrelated application diagnostics retain their content" do
    event = %{
      level: :info,
      msg: {:string, "catalog sync finished"},
      meta: %{mfa: {__MODULE__, :test, 0}}
    }

    assert LogFilter.filter(event, nil) == :ignore
  end

  test "OTP termination reports identify provider state and callback stack frames" do
    for report <- [
          %{
            label: {:gen_server, :terminate},
            state: %ReqLLM.StreamServer{canonical_json: %{prompt: "private-prompt"}}
          },
          [
            error_info: {:error, :badarg, [{ReqLLM.StreamServer, :handle_call, 3, []}]},
            message: "private-event"
          ],
          [
            error_info: {:error, "private-error", [{Bandit.HTTP2.Handler, :handle_data, 3, []}]},
            messages: ["private-request"]
          ],
          [
            initial_call: {ThousandIsland.Handler, :init, 1},
            dictionary: ["private-response"]
          ]
        ] do
      event = %{
        level: :error,
        msg: {:report, report},
        meta: %{mfa: {:gen_server, :error_info, 7}, sensitive: "private-key"}
      }

      filtered = LogFilter.filter(event, nil)
      assert filtered.msg == {:string, "Provider library diagnostic; payload omitted"}
      refute inspect(filtered) =~ "private-"
    end

    unrelated = %{
      level: :error,
      msg: {:report, %{state: %{context: :catalog}, reason: :badarg}},
      meta: %{}
    }

    assert LogFilter.filter(unrelated, nil) == :ignore
  end
end
