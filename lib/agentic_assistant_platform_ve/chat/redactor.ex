defmodule AgenticAssistantPlatformVe.Chat.Redactor do
  @email_regex ~r/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i
  @phone_regex ~r/(?:\+?\d[\d\s().-]{7,}\d)/
  @token_regex ~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}|aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i
  @secret_assignment_regex ~r/\b(password|secret|api[_-]?key|token)\s*[:=]\s*[^,\s]+/i

  def redact(content) when is_binary(content) do
    {content, redactions} =
      content
      |> replace(:email, @email_regex, "[EMAIL]")
      |> replace(:phone, @phone_regex, "[PHONE]")
      |> replace(:token, @token_regex, "[TOKEN]")
      |> replace_secret_assignments()

    {content, %{"redactions" => redactions}}
  end

  def redact(_content), do: {"", %{"redactions" => %{}}}

  def redact_preview(content, opts \\ []) do
    max_chars = Keyword.get(opts, :max_chars, 4_000)
    {redacted, metadata} = redact(content)
    redacted = String.trim(redacted)
    truncated? = String.length(redacted) > max_chars

    {
      String.slice(redacted, 0, max_chars),
      Map.merge(metadata, %{"max_chars" => max_chars, "truncated" => truncated?})
    }
  end

  defp replace({content, redactions}, type, regex, replacement) do
    count = regex |> Regex.scan(content) |> length()
    content = Regex.replace(regex, content, replacement)
    {content, increment_redactions(redactions, type, count)}
  end

  defp replace(content, type, regex, replacement) when is_binary(content) do
    replace({content, %{}}, type, regex, replacement)
  end

  defp replace_secret_assignments({content, redactions}) do
    count = @secret_assignment_regex |> Regex.scan(content) |> length()

    content =
      Regex.replace(@secret_assignment_regex, content, fn _match, key ->
        "#{key}: [REDACTED]"
      end)

    {content, increment_redactions(redactions, :secret, count)}
  end

  defp increment_redactions(redactions, _type, 0), do: redactions

  defp increment_redactions(redactions, type, count) do
    Map.update(redactions, Atom.to_string(type), count, &(&1 + count))
  end
end
