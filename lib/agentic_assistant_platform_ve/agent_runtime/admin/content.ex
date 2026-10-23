defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Content do
  @moduledoc "Bounded credential-free content before any native graph, message or trace storage."
  @private ~r/(?:api[_-]?key|password|secret|token|credential|authorization|cookie|private_key|signing_key|reasoning|chain_of_thought)/i

  def scrub(value, secrets \\ []), do: scrub(value, secrets, 0)
  defp scrub(_, _, depth) when depth > 16, do: "[TRUNCATED]"

  defp scrub(value, secrets, depth) when is_map(value) and not is_struct(value) do
    value
    |> Enum.take(200)
    |> Map.new(fn {key, nested} ->
      if Regex.match?(@private, to_string(key)),
        do: {key, "[REDACTED]"},
        else: {key, scrub(nested, secrets, depth + 1)}
    end)
  end

  defp scrub(value, secrets, depth) when is_list(value),
    do: value |> Enum.take(100) |> Enum.map(&scrub(&1, secrets, depth + 1))

  defp scrub(value, secrets, _) when is_binary(value) do
    value = if String.valid?(value), do: value, else: "[INVALID]"

    value =
      Enum.reduce(secrets, value, fn
        secret, acc when is_binary(secret) and byte_size(secret) >= 8 ->
          String.replace(acc, secret, "[REDACTED]")

        _, acc ->
          acc
      end)

    value
    |> String.replace(
      ~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}|aapv_(?:wgt|int|adm|ast)_[A-Za-z0-9_-]+/i,
      "[TOKEN]"
    )
    |> String.replace(~r/\b(password|secret|api[_-]?key|token)\s*[:=]\s*[^,\s]+/i, "[REDACTED]")
    |> String.slice(0, 16_000)
  end

  defp scrub(value, _, _) when is_number(value) or is_boolean(value) or is_nil(value), do: value
  defp scrub(_, _, _), do: "[UNSUPPORTED]"
end
