defmodule AgenticAssistantPlatformVe.AgentRuntime.TransportTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Transport

  test "advertised HTTPS alone cannot enable credentials over an HTTP listener" do
    advertised = [url: [scheme: "https", host: "localhost", port: 4443]]

    assert {:error, :insecure_endpoint} =
             Transport.native_endpoint(advertised ++ [http: [port: 4000]])

    assert {:error, :insecure_endpoint} = Transport.native_endpoint(advertised ++ [http: false])

    assert {:error, :insecure_endpoint} =
             Transport.native_endpoint(advertised ++ [http: [port: 4000], https: [port: 4443]])

    assert :ok = Transport.native_endpoint(advertised ++ [http: false, https: [port: 4443]])
  end

  test "content endpoints require HTTPS without embedded credentials or fragments" do
    assert Code.ensure_loaded?(Transport)
    assert :ok = Transport.validate_url("https://api.openai.com/v1/responses")

    for url <- [
          "http://127.0.0.1:1455/chat",
          "http://localhost/mcp",
          "https://user:secret@example.com/mcp",
          "https://example.com/#secret",
          "//example.com"
        ] do
      assert {:error, :insecure_endpoint} = Transport.validate_url(url)
    end
  end

  test "native TLS configuration disables the HTTP listener and binds explicit origins" do
    assert Code.ensure_loaded?(Transport)

    assert {:ok, config} =
             Transport.endpoint_config(%{
               "ASSISTANT_TLS_CERT" => "/private/cert.pem",
               "ASSISTANT_TLS_KEY" => "/private/key.pem",
               "ASSISTANT_PUBLIC_ORIGIN" => "https://localhost:4443",
               "PORT" => "4443"
             })

    assert config[:http] == false
    assert config[:https][:port] == 4443
    assert config[:https][:certfile] == "/private/cert.pem"
    assert config[:check_origin] == ["https://localhost:4443"]
    assert config[:url] == [scheme: "https", host: "localhost", port: 4443]
  end

  test "partial or insecure TLS configuration fails closed" do
    assert Code.ensure_loaded?(Transport)

    assert {:error, :invalid_tls_config} =
             Transport.endpoint_config(%{"ASSISTANT_TLS_CERT" => "cert"})

    assert {:error, :invalid_tls_config} =
             Transport.endpoint_config(%{
               "ASSISTANT_TLS_CERT" => "cert",
               "ASSISTANT_TLS_KEY" => "key",
               "ASSISTANT_PUBLIC_ORIGIN" => "http://localhost"
             })
  end
end
