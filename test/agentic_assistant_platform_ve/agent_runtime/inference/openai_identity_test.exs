defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OpenAIIdentityTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.OpenAIOAuth

  setup_all do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    key = %{key | fields: Map.put(key.fields, "kid", "trusted")}
    {_, public} = JOSE.JWK.to_public_map(key)
    %{key: key, jwks: %{"keys" => [public]}}
  end

  defp claims,
    do: %{
      "iss" => "https://auth.openai.com",
      "aud" => "oaiapp_test",
      "sub" => "account-1",
      "exp" => System.system_time(:second) + 300,
      "iat" => System.system_time(:second),
      "nonce" => "attempt-nonce"
    }

  defp signed(key, claims),
    do:
      key
      |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "trusted"}, claims)
      |> JOSE.JWS.compact()
      |> elem(1)

  test "identity is accepted only after signature and registration-bound claims validate", ctx do
    expected = %{client_id: "oaiapp_test", nonce: "attempt-nonce"}

    assert {:ok, %{subject: "account-1"}} =
             OpenAIOAuth.verify_id_token(signed(ctx.key, claims()), ctx.jwks, expected)

    for invalid <- [
          %{"iss" => "https://evil.example"},
          %{"aud" => "oaiapp_other"},
          %{"nonce" => "other"},
          %{"exp" => 1},
          %{"sub" => ""},
          %{"nbf" => System.system_time(:second) + 600}
        ] do
      assert {:error, :invalid_openai_identity} =
               OpenAIOAuth.verify_id_token(
                 signed(ctx.key, Map.merge(claims(), invalid)),
                 ctx.jwks,
                 expected
               )
    end

    assert {:error, :invalid_openai_identity} =
             OpenAIOAuth.verify_id_token(signed(ctx.key, claims()), %{"keys" => []}, expected)

    assert {:error, :invalid_openai_identity} =
             OpenAIOAuth.verify_id_token("invalid", ctx.jwks, expected)
  end

  test "returning registrations cannot switch their previously verified account", ctx do
    expected = %{client_id: "oaiapp_test", nonce: "attempt-nonce", subject: "different-account"}

    assert {:error, :invalid_openai_identity} =
             OpenAIOAuth.verify_id_token(signed(ctx.key, claims()), ctx.jwks, expected)
  end
end
