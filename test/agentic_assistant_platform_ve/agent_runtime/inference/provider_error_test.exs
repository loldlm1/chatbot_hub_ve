defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderErrorTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderError

  test "real ReqLLM stream wrappers preserve bounded fallback and stop categories" do
    for {status, expected} <- [
          {429, :provider_quota},
          {503, :provider_unavailable},
          {401, :provider_authentication},
          {403, :provider_permission}
        ] do
      error =
        ReqLLM.Error.API.Stream.exception(
          reason: "PRIVATE",
          cause: ReqLLM.Error.API.Request.exception(status: status, reason: "PRIVATE")
        )

      assert ProviderError.classify(error) == expected
    end

    timeout =
      ReqLLM.Error.API.Stream.exception(
        reason: "PRIVATE",
        cause: ReqLLM.Error.API.Timeout.exception(kind: :receive, timeout: 100)
      )

    assert ProviderError.classify(timeout) == :provider_timeout

    assert ProviderError.classify(
             ReqLLM.Error.API.Stream.exception(reason: "PRIVATE", cause: :timeout)
           ) == :provider_timeout

    assert ProviderError.classify(%{cause: %{status: 429}}) == :provider_ineligible
  end
end
