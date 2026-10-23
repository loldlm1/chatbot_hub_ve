defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Delegation do
  @moduledoc "Verifies short-lived Rails assertions against a pinned integration trust binding."
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration

  def verify(%Integration{} = integration, token, nonce)
      when is_binary(token) and byte_size(token) <= 16_384 and is_binary(nonce) and
             byte_size(nonce) in 32..128 do
    with [protected, _, _] <- String.split(token, "."),
         {:ok, header} <- Base.url_decode64(protected, padding: false),
         {:ok, %{"alg" => "RS256", "kid" => kid}} <- Jason.decode(header),
         true <- kid == integration.key_id,
         {true, jwt, _} <-
           JOSE.JWT.verify_strict(JOSE.JWK.from_pem(integration.public_key), ["RS256"], token),
         true <- valid?(jwt.fields, integration, nonce) do
      {:ok, jwt.fields}
    else
      _ -> {:error, :invalid_bootstrap}
    end
  rescue
    _ -> {:error, :invalid_bootstrap}
  end

  def verify(_, _, _), do: {:error, :invalid_bootstrap}

  defp valid?(c, i, nonce) do
    now = System.system_time(:second)

    c["iss"] == i.issuer and c["aud"] == i.audience and c["origin"] == i.issuer and
      c["surface"] == "spree_admin" and c["tenant"] == i.binding_id and
      c["store"] == i.store_id and c["client_id"] == i.client_id and
      secure?(c["nonce"], nonce) and is_integer(c["iat"]) and c["iat"] <= now + 5 and
      c["iat"] >= now - 60 and is_integer(c["exp"]) and c["exp"] > now and
      c["exp"] <= c["iat"] + 60 and uuid?(c["delegation_id"]) and uuid?(c["jti"]) and
      is_binary(c["sub"]) and byte_size(c["sub"]) in 1..200
  end

  defp uuid?(value), do: match?({:ok, _}, Ecto.UUID.cast(value))
  defp secure?(a, b) when is_binary(a) and is_binary(b), do: Plug.Crypto.secure_compare(a, b)
  defp secure?(_, _), do: false
end
