defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthHTTPTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthHTTP

  test "code exchange uses the issued public client and exact resource without a client secret" do
    assert Code.ensure_loaded?(OAuthHTTP)

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.scheme == :https
      assert conn.host == "auth.openai.com"
      assert conn.request_path == "/api/accounts/oauth/token"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      form = URI.decode_query(body)
      assert form["client_id"] == "oaiapp_test"
      assert form["resource"] == "https://api.openai.com/v1"
      assert form["code_verifier"] == "private-verifier"
      assert form["redirect_uri"] == "http://127.0.0.1:1455/auth/callback"
      refute Map.has_key?(form, "client_secret")

      Req.Test.json(conn, %{
        access_token: "SYNTHETIC",
        scope: "resource.invoke chatgpt.tokens.use.direct"
      })
    end)

    claim = %{
      client_id: "oaiapp_test",
      code: "code",
      authorization: %{
        verifier: "private-verifier",
        redirect_uri: "http://127.0.0.1:1455/auth/callback"
      }
    }

    assert {:ok, %{"access_token" => "SYNTHETIC"}} =
             OAuthHTTP.exchange(claim, plug: {Req.Test, __MODULE__})
  end

  test "provider errors are bounded and never contain the raw response" do
    assert Code.ensure_loaded?(OAuthHTTP)

    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.send_resp(conn, 401, "SECRET PROVIDER BODY")
    end)

    claim = %{
      client_id: "oaiapp_test",
      code: "code",
      authorization: %{
        verifier: "private-verifier",
        redirect_uri: "http://127.0.0.1:1455/auth/callback"
      }
    }

    assert {:error, :reauthorization_required} =
             OAuthHTTP.exchange(claim, plug: {Req.Test, __MODULE__})
  end
end
