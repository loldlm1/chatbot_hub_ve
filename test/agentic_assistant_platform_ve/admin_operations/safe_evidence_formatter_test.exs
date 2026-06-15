defmodule AgenticAssistantPlatformVe.AdminOperations.SafeEvidenceFormatterTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.SafeEvidenceFormatter

  test "formats deterministic safe JSON and removes recursive raw fields" do
    formatted =
      SafeEvidenceFormatter.json(%{
        "zeta" => 2,
        "alpha" => %{
          "content_sha256" => String.duplicate("a", 64),
          "raw_prompt" => "PRIVATE_PROMPT",
          "token" => "secret-token",
          "nested" => [%{"provider_response_body" => "PRIVATE_BODY", "safe" => "ok"}]
        }
      })

    assert formatted.state == :available
    assert formatted.unavailable_reason == "Unsafe or unsupported fields were omitted."
    assert formatted.content =~ "\"alpha\""
    assert formatted.content =~ "  \"zeta\": 2"
    assert formatted.content =~ "\"content_sha256\""
    assert formatted.content =~ "unsafe_field_omitted"
    refute formatted.content =~ "PRIVATE_PROMPT"
    refute formatted.content =~ "PRIVATE_BODY"
    refute formatted.content =~ "secret-token"
  end

  test "formats XML only from safe structures and escapes scalar content" do
    formatted =
      SafeEvidenceFormatter.xml(
        %{"layer" => %{"name" => "workflow_state", "value" => "<safe & escaped>"}},
        root: "prompt_evidence"
      )

    assert formatted.label == "XML"
    assert formatted.content =~ "<prompt_evidence>"
    assert formatted.content =~ "  <layer>"
    assert formatted.content =~ "&lt;safe &amp; escaped&gt;"

    unavailable = SafeEvidenceFormatter.xml("<raw_prompt>do not parse</raw_prompt>")

    assert unavailable.state == :unavailable
    assert unavailable.content =~ "requires a safe map or list structure"
  end

  test "bounds oversized values with explicit truncation" do
    formatted =
      SafeEvidenceFormatter.json(
        %{"items" => Enum.to_list(1..5), "text" => String.duplicate("a", 50)},
        max_list_items: 2,
        max_string_chars: 10,
        max_output_chars: 1_000
      )

    assert formatted.state == :truncated
    assert formatted.truncated? == true
    assert formatted.content =~ "list_item_limit"
    assert formatted.content =~ " ... [truncated]"
  end

  test "normalizes safe text and markdown without exposing credentials" do
    text =
      SafeEvidenceFormatter.text(%{
        "safe" => " line one\r\nline two ",
        "authorization" => "Bearer PRIVATE_TOKEN"
      })

    markdown = SafeEvidenceFormatter.markdown(%{"safe" => "hello", "api_key" => "PRIVATE"})

    assert text.content =~ "safe: line one\nline two"
    assert text.content =~ "unsafe_field_omitted"
    refute text.content =~ "PRIVATE_TOKEN"
    assert markdown.content =~ "- safe: hello"
    refute markdown.content =~ "PRIVATE"
  end
end
