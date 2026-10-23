defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderPrivacyTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog

  test "non-debug provider failures cannot log provider bodies or headers" do
    error =
      ReqLLM.Streaming.Failure.api_error(
        401,
        %{"error" => %{"message" => "PRIVATE-PROMPT", "code" => "PRIVATE-CODE"}},
        [{"authorization", "Bearer PRIVATE-TOKEN"}]
      )

    log =
      capture_log(fn ->
        assert {:api, 401, "PRIVATE-CODE", false} = ReqLLM.Streaming.Failure.log(error)
      end)

    refute log =~ "PRIVATE"
    assert Application.get_env(:req_llm, :debug) == false
  end
end
