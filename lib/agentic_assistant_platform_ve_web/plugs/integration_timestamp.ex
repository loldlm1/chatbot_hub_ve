defmodule AgenticAssistantPlatformVeWeb.Plugs.IntegrationTimestamp do
  import Plug.Conn

  alias AgenticAssistantPlatformVeWeb.Api.V1.Integrations.ErrorHelpers

  @header "x-agentic-assistant-platform-timestamp"
  @default_tolerance_seconds 300

  def init(opts), do: opts

  def call(conn, opts) do
    tolerance_seconds = tolerance_seconds(opts)

    with {:ok, raw_timestamp} <- timestamp_header(conn),
         {:ok, timestamp} <- parse_timestamp(raw_timestamp),
         :ok <- ensure_fresh(timestamp, tolerance_seconds) do
      assign(conn, :integration_request_timestamp, timestamp)
    else
      {:error, :missing_timestamp} ->
        ErrorHelpers.send_error(conn, 400, "missing_timestamp", "Timestamp header is required")

      {:error, :invalid_timestamp} ->
        ErrorHelpers.send_error(conn, 400, "invalid_timestamp", "Timestamp header is invalid")

      {:error, :stale_timestamp} ->
        ErrorHelpers.send_error(
          conn,
          401,
          "stale_timestamp",
          "Timestamp is outside the allowed window"
        )
    end
  end

  defp timestamp_header(conn) do
    case get_req_header(conn, @header) do
      [value] when value != "" -> {:ok, value}
      _other -> {:error, :missing_timestamp}
    end
  end

  defp parse_timestamp(value) when is_binary(value) do
    value = String.trim(value)

    case DateTime.from_iso8601(value) do
      {:ok, timestamp, _offset} ->
        {:ok, DateTime.truncate(timestamp, :second)}

      {:error, _reason} ->
        parse_unix_timestamp(value)
    end
  end

  defp parse_unix_timestamp(value) do
    case Integer.parse(value) do
      {unix, ""} -> DateTime.from_unix(unix)
      _other -> {:error, :invalid_timestamp}
    end
  end

  defp ensure_fresh(%DateTime{} = timestamp, tolerance_seconds) do
    diff = DateTime.diff(timestamp, DateTime.utc_now(:second), :second)

    if abs(diff) <= tolerance_seconds do
      :ok
    else
      {:error, :stale_timestamp}
    end
  end

  defp tolerance_seconds(opts) do
    opts[:tolerance_seconds] ||
      :agentic_assistant_platform_ve
      |> Application.get_env(:integration_webhooks, [])
      |> Keyword.get(:timestamp_tolerance_seconds, @default_tolerance_seconds)
  end
end
