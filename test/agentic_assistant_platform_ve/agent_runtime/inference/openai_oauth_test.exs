defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OpenAIOAuthTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.OpenAIOAuth

  test "dynamic registration uses a fresh PKCE attempt and the exact approved loopback callback" do
    assert Code.ensure_loaded?(OpenAIOAuth)
    host = "urn:uuid:" <> Ecto.UUID.generate()

    assert {:ok, attempt} =
             OpenAIOAuth.authorization_request(host, "http://127.0.0.1:1455/auth/callback")

    params = URI.decode_query(URI.parse(attempt.url).query)
    assert params["client_id"] == "dynamic_agent_client"
    assert params["ext_agent_host_id"] == host
    assert params["redirect_uri"] == "http://127.0.0.1:1455/auth/callback"
    assert params["resource"] == "https://api.openai.com/v1"
    assert params["code_challenge_method"] == "S256"

    assert params["code_challenge"] ==
             Base.url_encode64(:crypto.hash(:sha256, attempt.verifier), padding: false)

    assert String.contains?(params["scope"], "chatgpt.tokens.use.direct")
    {:ok, other} = OpenAIOAuth.authorization_request(host, "http://127.0.0.1:1455/auth/callback")
    refute attempt.state == other.state

    for bad <- [
          "http://localhost:1455/auth/callback",
          "http://127.0.0.1:1455/callback",
          "https://evil.example/auth/callback"
        ] do
      assert {:error, :invalid_callback_uri} = OpenAIOAuth.authorization_request(host, bad)
    end
  end

  test "callback state and issued registration identity cannot be substituted" do
    assert Code.ensure_loaded?(OpenAIOAuth)

    {:ok, attempt} =
      OpenAIOAuth.authorization_request(
        "urn:uuid:" <> Ecto.UUID.generate(),
        "http://127.0.0.1:1455/auth/callback",
        client_id: "oaiapp_saved"
      )

    assert {:error, :invalid_oauth_callback} =
             OpenAIOAuth.validate_callback(attempt, %{"state" => "wrong", "code" => "secret"})

    assert {:error, :invalid_oauth_callback} =
             OpenAIOAuth.validate_callback(attempt, %{
               "state" => attempt.state,
               "code" => "secret",
               "client_id" => "oaiapp_other"
             })

    assert {:ok, "oaiapp_saved", "secret"} =
             OpenAIOAuth.validate_callback(attempt, %{
               "state" => attempt.state,
               "code" => "secret"
             })

    assert {:error, :oauth_denied} =
             OpenAIOAuth.validate_callback(attempt, %{
               "state" => attempt.state,
               "error" => "access_denied"
             })
  end
end
