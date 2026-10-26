defmodule AgenticAssistantPlatformVe.Chat.Redactor do
  @email_regex ~r/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i
  @phone_regex ~r/(?:\+?\d[\d\s().-]{7,}\d)/
  @token_regex ~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}|aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+|cvc_[A-Za-z0-9_-]{43}/i
  @secret_assignment_regex ~r/\b(password|secret|api[_-]?key|token)\s*[:=]\s*[^,\s]+/i

  def redact(content) when is_binary(content) do
    {content, redactions} =
      content
      |> replace(:token, @token_regex, "[TOKEN]")
      |> replace(:email, @email_regex, "[EMAIL]")
      |> replace(:phone, @phone_regex, "[PHONE]")
      |> replace_secret_assignments()

    {content, %{"redactions" => redactions}}
  end

  def redact(_content), do: {"", %{"redactions" => %{}}}

  @doc """
  Redacts a complete safe prefix while retaining tokens whose interpretation can
  change with later deltas. The owner must independently cap total input bytes
  and redact the remaining suffix when the stream ends.
  """
  def stream_push(pending, delta) when is_binary(pending) and is_binary(delta) do
    text = pending <> delta

    cut =
      case Regex.scan(~r/[\s,]/u, text, return: :index) |> List.last() do
        [{start, length}] -> start + length
        _ -> 0
      end

    # Open phone runs and assignment/Bearer prefixes can span whitespace. A
    # partial ordinary token is already retained by the delimiter cutoff.
    cut =
      Enum.reduce(
        [
          ~r/\+?\d[\d\s().-]*\z/,
          ~r/\b(?:password|secret|api[_-]?key|token)\s*(?:[:=]\s*)?\z/i,
          ~r/Bearer\s*[A-Za-z0-9._~+\/=-]*\z/i
        ],
        cut,
        fn regex, cut ->
          case Regex.run(regex, text, return: :index) do
            [{start, _} | _] -> min(cut, start)
            _ -> cut
          end
        end
      )

    spans =
      Enum.flat_map(
        [@email_regex, @phone_regex, @token_regex, @secret_assignment_regex],
        fn regex ->
          Enum.map(Regex.scan(regex, text, return: :index), fn [span | _] -> span end)
        end
      )

    cut = whole_match_cut(cut, spans)
    <<prefix::binary-size(cut), suffix::binary>> = text
    {redacted, _} = redact(prefix)
    {redacted, suffix}
  end

  defp whole_match_cut(cut, spans) do
    next =
      Enum.reduce(spans, cut, fn {start, length}, value ->
        if start < value and start + length > value, do: start, else: value
      end)

    if next == cut, do: cut, else: whole_match_cut(next, spans)
  end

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
