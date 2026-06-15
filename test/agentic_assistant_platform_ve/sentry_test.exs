defmodule AgenticAssistantPlatformVe.SentryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Sentry

  test "scrub/1 redacts sensitive keys and token-like strings" do
    event =
      Sentry.scrub(%{
        request: %{headers: %{"authorization" => "Bearer secret-token"}},
        extra: %{
          safe: "ok",
          note: "token aapv_wgt_abc123 should not leak"
        }
      })

    assert event.request == "[REDACTED]"
    assert event.extra.safe == "ok"
    assert event.extra.note =~ "[REDACTED_TOKEN]"
    refute inspect(event) =~ "secret-token"
    refute inspect(event) =~ "aapv_wgt_abc123"
  end
end
