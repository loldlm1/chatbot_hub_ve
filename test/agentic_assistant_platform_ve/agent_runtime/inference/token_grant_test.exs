defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.TokenGrantTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.TokenGrant

  test "login alone, malformed bearer values and unbounded expiry never grant inference" do
    base = %{
      "access_token" => "PRIVATE",
      "refresh_token" => "ROTATING",
      "id_token" => "SIGNED",
      "token_type" => "Bearer",
      "expires_in" => 3600,
      "scope" => "openid resource.invoke chatgpt.tokens.use.direct"
    }

    assert {:ok, grant} = TokenGrant.normalize(base, "oaiapp_test")
    refute inspect(grant) =~ "PRIVATE"
    refute inspect(grant) =~ "ROTATING"
    assert grant.credentials["client_id"] == "oaiapp_test"

    for extra <- [
          %{"scope" => "openid profile"},
          %{"access_token" => "PRIVATE\r\nInjected"},
          %{"expires_in" => 0},
          %{"expires_in" => 999_999_999},
          %{"token_type" => "MAC"},
          %{"refresh_token" => nil}
        ] do
      assert {:error, :invalid_oauth_grant} =
               TokenGrant.normalize(Map.merge(base, extra), "oaiapp_test")
    end
  end

  test "refresh can retain omitted scopes and token but cannot broaden identity" do
    previous = %{
      "client_id" => "oaiapp_test",
      "refresh_token" => "OLD",
      "scope" => "resource.invoke chatgpt.tokens.use.direct",
      "subject" => "account-one"
    }

    assert {:ok, grant} =
             TokenGrant.normalize(
               %{"access_token" => "NEW", "token_type" => "Bearer", "expires_in" => 3600},
               "oaiapp_test",
               previous
             )

    assert grant.credentials["refresh_token"] == "OLD"
    assert grant.credentials["subject"] == "account-one"

    assert {:ok, grant} =
             TokenGrant.normalize(
               %{
                 "access_token" => "NEW",
                 "refresh_token" => "ROTATED",
                 "token_type" => "Bearer",
                 "expires_in" => 3600
               },
               "oaiapp_test",
               previous
             )

    assert grant.credentials["refresh_token"] == "ROTATED"
  end
end
