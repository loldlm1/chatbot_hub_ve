defmodule AgenticAssistantPlatformVe.SentryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Sentry, as: AppSentry

  test "conversation capabilities are redacted under headers and unstructured text" do
    capability = "cvc_" <> String.duplicate("a", 43)

    scrubbed =
      AppSentry.scrub(%{headers: %{"x-conversation-capability" => capability}, note: capability})

    refute inspect(scrubbed) =~ capability
    {redacted, _} = AgenticAssistantPlatformVe.Chat.Redactor.redact("Dato " <> capability)
    refute redacted =~ capability
  end

  test "scrub/1 redacts sensitive keys and token-like strings" do
    event =
      AppSentry.scrub(%{
        request: %{headers: %{"authorization" => "Bearer secret-token"}},
        extra: %{
          safe: "ok",
          note: "token aapv_wgt_abc123 should not leak"
        }
      })

    assert event.request.headers["authorization"] == "[REDACTED]"
    assert event.extra.safe == "ok"
    assert event.extra.note =~ "[REDACTED_TOKEN]"
    refute inspect(event) =~ "secret-token"
    refute inspect(event) =~ "aapv_wgt_abc123"
  end

  test "scrub/1 redacts platform token classes and bounds long strings" do
    scrubbed =
      AppSentry.scrub(%{
        safe: "ok",
        note: String.duplicate("a", 1_200),
        transcript: "raw transcript",
        provider_response: %{message: "raw provider response"},
        token_examples: "raw token container should be removed",
        safe_text:
          "widget aapv_wgt_abc admin aapv_adm_def integration aapv_int_ghi Bearer abc.def"
      })

    assert scrubbed.safe == "ok"
    assert String.length(scrubbed.note) == 1_000
    assert scrubbed.transcript == "[REDACTED]"
    assert scrubbed.provider_response == "[REDACTED]"
    assert scrubbed.token_examples == "[REDACTED]"
    assert scrubbed.safe_text =~ "[REDACTED_TOKEN]"
    assert scrubbed.safe_text =~ "Bearer [REDACTED]"
    refute inspect(scrubbed) =~ "aapv_wgt_abc"
    refute inspect(scrubbed) =~ "aapv_adm_def"
    refute inspect(scrubbed) =~ "aapv_int_ghi"
    refute inspect(scrubbed) =~ "abc.def"
  end

  test "before_send/1 preserves Sentry event structs while scrubbing payload fields" do
    event = %Sentry.Event{
      event_id: String.duplicate("a", 32),
      timestamp: "2026-06-29T00:00:00Z",
      request: %Sentry.Interfaces.Request{
        headers: %{"authorization" => "Bearer secret-token", "x-request-id" => "req_123"},
        data: %{prompt: "raw prompt", safe: "kept"}
      },
      extra: %{provider_payload: %{message: "raw provider body"}, safe: "ok"},
      tags: %{debug_session_id: "dbg_20260629_widget_test"}
    }

    scrubbed = AppSentry.before_send(event)

    assert %Sentry.Event{} = scrubbed
    assert %Sentry.Interfaces.Request{} = scrubbed.request
    assert scrubbed.request.headers["authorization"] == "[REDACTED]"
    assert scrubbed.request.headers["x-request-id"] == "req_123"
    assert scrubbed.request.data.prompt == "[REDACTED]"
    assert scrubbed.request.data.safe == "kept"
    assert scrubbed.extra.provider_payload == "[REDACTED]"
    assert scrubbed.extra.safe == "ok"
    assert scrubbed.tags.debug_session_id == "dbg_20260629_widget_test"
  end
end
