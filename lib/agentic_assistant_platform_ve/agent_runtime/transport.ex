defmodule AgenticAssistantPlatformVe.AgentRuntime.Transport do
  @moduledoc "TLS boundaries for assistant content; OAuth loopback is handled separately."

  @doc "Accepts HTTPS endpoints without URL credentials or fragments."
  def validate_url(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{scheme: "https", host: host, userinfo: nil, fragment: nil, port: port}
      when is_binary(host) and host != "" and port in 1..65535 ->
        :ok

      _other ->
        {:error, :insecure_endpoint}
    end
  end

  def validate_url(_other), do: {:error, :insecure_endpoint}

  @doc "Requires native TLS and a disabled HTTP listener before accepting credentials."
  def native_endpoint(config) do
    url = Keyword.get(config, :url, [])

    if Keyword.get(config, :http) == false and is_list(config[:https]) and
         config[:https] != [] and url[:scheme] == "https" do
      :ok
    else
      {:error, :insecure_endpoint}
    end
  end

  @doc "Builds native HTTPS endpoint options with the HTTP listener disabled."
  def endpoint_config(env) do
    with cert when is_binary(cert) and cert != "" <- env["ASSISTANT_TLS_CERT"],
         key when is_binary(key) and key != "" <- env["ASSISTANT_TLS_KEY"],
         origin when is_binary(origin) <- env["ASSISTANT_PUBLIC_ORIGIN"],
         :ok <- validate_url(origin),
         %URI{host: host, port: origin_port, path: path, query: nil} <- URI.parse(origin),
         true <- path in [nil, "", "/"],
         {port, ""} when port in 1..65535 <- Integer.parse(env["PORT"] || "4443") do
      {:ok,
       [
         http: false,
         https: [ip: {127, 0, 0, 1}, port: port, certfile: cert, keyfile: key],
         url: [scheme: "https", host: host, port: origin_port],
         check_origin: [String.trim_trailing(origin, "/")]
       ]}
    else
      _other -> {:error, :invalid_tls_config}
    end
  end
end
