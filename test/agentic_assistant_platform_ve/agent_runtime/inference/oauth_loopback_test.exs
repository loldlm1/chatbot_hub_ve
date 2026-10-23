defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthLoopbackTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  import Plug.Test
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthLoopback

  test "HTTP exception serves only the exact local OAuth callback, never content routes" do
    for {method, url} <- [
          {:get, "http://127.0.0.1/chat"},
          {:post, "http://127.0.0.1/auth/callback"},
          {:get, "http://localhost/auth/callback"},
          {:get, "http://evil.example/auth/callback"}
        ] do
      response =
        conn(method, url) |> Map.put(:remote_ip, {127, 0, 0, 1}) |> OAuthLoopback.call([])

      assert response.status == 404
    end

    response =
      conn(:get, "http://127.0.0.1/auth/callback?state=unknown&code=PRIVATE")
      |> Map.put(:remote_ip, {127, 0, 0, 1})
      |> OAuthLoopback.call([])

    assert response.status == 400
    assert Plug.Conn.get_resp_header(response, "cache-control") == ["no-store"]
    assert Plug.Conn.get_resp_header(response, "referrer-policy") == ["no-referrer"]
    refute response.resp_body =~ "PRIVATE"
  end
end
