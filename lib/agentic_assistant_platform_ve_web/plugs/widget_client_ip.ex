defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetClientIP do
  @moduledoc "Socket identity by default; forwarded chains require explicitly trusted proxy CIDRs."
  import Bitwise
  import Plug.Conn, only: [get_req_header: 2]

  def address(conn) do
    proxies = configured_proxies()
    peer = normalize(conn.remote_ip)

    address =
      if trusted?(peer, proxies) do
        case get_req_header(conn, "x-forwarded-for") do
          [value] when byte_size(value) <= 1024 ->
            pieces = String.split(value, ",")
            parsed = Enum.map(pieces, &parse_address(String.trim(&1)))

            if length(parsed) in 1..10 and Enum.all?(parsed, &match?({:ok, _}, &1)) do
              chain = Enum.map(parsed, fn {:ok, ip} -> normalize(ip) end)
              Enum.find(Enum.reverse(chain), &(not trusted?(&1, proxies))) || List.first(chain)
            else
              peer
            end

          _ ->
            peer
        end
      else
        peer
      end

    address |> :inet.ntoa() |> to_string()
  end

  def validate_config! do
    values = Application.get_env(:agentic_assistant_platform_ve, :widget_trusted_proxies, [])

    unless is_list(values) and length(values) <= 64 and
             Enum.all?(values, &match?({:ok, _}, parse_cidr(&1))),
           do: raise("widget trusted proxies require valid server-owned IP/CIDR entries")

    :ok
  end

  defp configured_proxies do
    Application.get_env(:agentic_assistant_platform_ve, :widget_trusted_proxies, [])
    |> Enum.flat_map(fn value ->
      case parse_cidr(value) do
        {:ok, cidr} -> [cidr]
        _ -> []
      end
    end)
  end

  defp parse_cidr(value) when is_binary(value) do
    [address | rest] = String.split(value, "/", parts: 2)

    with {:ok, ip} <- parse_address(address),
         ip = normalize(ip),
         bits = if(tuple_size(ip) == 4, do: 32, else: 128),
         {prefix, ""} <- if(rest == [], do: {bits, ""}, else: Integer.parse(hd(rest))),
         true <- prefix in 0..bits do
      {:ok, {ip, bits, prefix}}
    else
      _ -> :error
    end
  end

  defp parse_cidr(_), do: :error

  defp parse_address(value) do
    if String.valid?(value),
      do: :inet.parse_strict_address(String.to_charlist(value)),
      else: :error
  end

  defp normalize({0, 0, 0, 0, 0, 65535, a, b}), do: {a >>> 8, a &&& 255, b >>> 8, b &&& 255}
  defp normalize(ip), do: ip

  defp trusted?(address, proxies) do
    Enum.any?(proxies, fn {network, bits, prefix} ->
      tuple_size(address) == tuple_size(network) and
        integer(address) >>> (bits - prefix) == integer(network) >>> (bits - prefix)
    end)
  end

  defp integer(ip) do
    shift = if tuple_size(ip) == 4, do: 8, else: 16
    ip |> Tuple.to_list() |> Enum.reduce(0, fn part, acc -> (acc <<< shift) + part end)
  end
end
