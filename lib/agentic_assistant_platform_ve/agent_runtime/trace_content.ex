defmodule AgenticAssistantPlatformVe.AgentRuntime.TraceContent do
  @moduledoc "Encrypted bounded first-party evidence; credentials and private reasoning are removed before persistence."
  use Ecto.Schema
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Content
  alias AgenticAssistantPlatformVe.Chat.Redactor

  schema "agent_trace_contents" do
    field :run_id, Ecto.UUID
    field :event_id, :integer
    field :encrypted_body, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @private ~r/(?:api[_-]?key|password|secret|token|credential|authorization|cookie|private_key|signing_key|reasoning|chain_of_thought)/i

  def prepare(value, secrets \\ []) do
    {body, truncated} = clean(value, secrets, 0)

    if byte_size(Jason.encode!(body)) <= 32_768,
      do: %{body: body, redacted: true, truncated: truncated},
      else: %{body: %{"notice" => "[TRUNCATED: content limit]"}, redacted: true, truncated: true}
  end

  defp clean(_, _, depth) when depth > 8, do: {"[TRUNCATED]", true}

  defp clean(map, secrets, depth) when is_map(map) and not is_struct(map) do
    Enum.take(map, 100)
    |> Enum.reduce({%{}, map_size(map) > 100}, fn {key, value}, {acc, truncated} ->
      # Keys are untrusted content too; never persist a secret in a field name.
      safe_key =
        key
        |> to_string()
        |> Content.scrub(secrets)
        |> Redactor.redact()
        |> elem(0)
        |> String.slice(0, 100)

      {value, cut} =
        if Regex.match?(@private, to_string(key)),
          do: {"[REDACTED]", false},
          else: clean(value, secrets, depth + 1)

      {Map.put(acc, safe_key, value), truncated or cut}
    end)
  end

  defp clean(list, secrets, depth) when is_list(list) do
    {values, flags} =
      list |> Enum.take(80) |> Enum.map(&clean(&1, secrets, depth + 1)) |> Enum.unzip()

    {values, length(list) > 80 or Enum.any?(flags)}
  end

  defp clean(value, secrets, _) when is_binary(value) do
    safe = value |> Content.scrub(secrets) |> Redactor.redact() |> elem(0)
    {String.slice(safe, 0, 4_000), String.length(value) > 4_000}
  end

  defp clean(value, _, _) when is_number(value) or is_boolean(value) or is_nil(value),
    do: {value, false}

  defp clean(_, _, _), do: {"[UNSUPPORTED]", false}
end
