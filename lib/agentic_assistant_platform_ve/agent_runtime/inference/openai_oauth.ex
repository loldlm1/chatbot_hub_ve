defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OpenAIOAuth do
  @moduledoc "Official SIWC public-client registration; pending secrets stay server-side."

  defmodule Authorization do
    @moduledoc false
    @derive {Inspect, only: [:client_id, :redirect_uri, :expires_at]}
    defstruct [:url, :state, :nonce, :verifier, :client_id, :redirect_uri, :expires_at]
  end

  @authorize "https://auth.openai.com/api/accounts/authorize"
  @resource "https://api.openai.com/v1"
  @scopes "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

  @doc "Builds a fresh local authorization attempt; callers persist it encrypted."
  def authorization_request(host_id, redirect_uri, opts \\ []) do
    with :ok <- valid_callback(redirect_uri),
         "urn:uuid:" <> uuid <- host_id,
         {:ok, _uuid} <- Ecto.UUID.cast(uuid) do
      state = random()
      nonce = random()
      verifier = random()
      client_id = Keyword.get(opts, :client_id, "dynamic_agent_client")

      params = %{
        "client_id" => client_id,
        "ext_agent_host_id" => host_id,
        "response_type" => "code",
        "redirect_uri" => redirect_uri,
        "scope" => @scopes,
        "resource" => @resource,
        "state" => state,
        "nonce" => nonce,
        "code_challenge_method" => "S256",
        "code_challenge" => Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)
      }

      params =
        if client_id == "dynamic_agent_client",
          do: Map.put(params, "agent_name_hint", "Agentic Assistant Platform VE"),
          else: params

      {:ok,
       %Authorization{
         url: @authorize <> "?" <> URI.encode_query(params),
         state: state,
         nonce: nonce,
         verifier: verifier,
         client_id: client_id,
         redirect_uri: redirect_uri,
         expires_at: DateTime.add(DateTime.utc_now(:second), 300)
       }}
    else
      {:error, :invalid_callback_uri} = error -> error
      _ -> {:error, :invalid_oauth_host}
    end
  end

  @doc "Validates callback identity before any code exchange; storage owns single use."
  def validate_callback(%Authorization{} = attempt, params) when is_map(params) do
    with true <- DateTime.compare(attempt.expires_at, DateTime.utc_now(:second)) == :gt,
         true <- secure_equal?(attempt.state, params["state"]),
         :ok <- callback_error(params),
         {:ok, client_id} <- issued_client(attempt.client_id, params["client_id"]),
         code when is_binary(code) and byte_size(code) in 1..4096 <- params["code"] do
      {:ok, client_id, code}
    else
      {:error, :oauth_denied} = error -> error
      _ -> {:error, :invalid_oauth_callback}
    end
  end

  def validate_callback(_, _), do: {:error, :invalid_oauth_callback}

  @doc "Verifies an ID token against trusted issuer keys and the issued registration."
  def verify_id_token(token, %{"keys" => keys}, expected)
      when is_binary(token) and byte_size(token) <= 32_768 and is_list(keys) and
             length(keys) <= 100 do
    with [protected, _, _] <- String.split(token, "."),
         {:ok, header_bytes} <- Base.url_decode64(protected, padding: false),
         {:ok, %{"alg" => "RS256", "kid" => kid}} <- Jason.decode(header_bytes),
         true <- is_binary(kid) and byte_size(kid) in 1..256,
         [jwk] <- Enum.filter(keys, &trusted_key?(&1, kid)),
         {true, jwt, _signature} <-
           JOSE.JWT.verify_strict(JOSE.JWK.from_map(jwk), ["RS256"], token),
         true <- valid_claims?(jwt.fields, expected) do
      {:ok, %{issuer: "https://auth.openai.com", subject: jwt.fields["sub"]}}
    else
      _other -> {:error, :invalid_openai_identity}
    end
  rescue
    _exception -> {:error, :invalid_openai_identity}
  catch
    :exit, _ -> {:error, :invalid_openai_identity}
  end

  def verify_id_token(_, _, _), do: {:error, :invalid_openai_identity}

  defp trusted_key?(%{"kid" => kid, "kty" => "RSA"} = key, kid),
    do: key["use"] in [nil, "sig"] and key["alg"] in [nil, "RS256"]

  defp trusted_key?(_, _), do: false

  defp valid_claims?(claims, expected) do
    now = System.system_time(:second)
    client = expected[:client_id]
    audiences = List.wrap(claims["aud"])
    subject = claims["sub"]

    claims["iss"] == "https://auth.openai.com" and is_binary(client) and client in audiences and
      (claims["azp"] == client or (length(audiences) == 1 and is_nil(claims["azp"]))) and
      is_integer(claims["exp"]) and claims["exp"] > now and
      is_integer(claims["iat"]) and claims["iat"] <= now + 60 and
      (is_nil(claims["nbf"]) or (is_integer(claims["nbf"]) and claims["nbf"] <= now + 60)) and
      is_binary(subject) and byte_size(subject) in 1..512 and
      (is_nil(expected[:subject]) or secure_equal?(subject, expected[:subject])) and
      valid_nonce?(claims, expected)
  end

  defp valid_nonce?(claims, %{nonce: nonce}) when is_binary(nonce) and nonce != "",
    do: secure_equal?(claims["nonce"], nonce)

  # Refresh may omit a new nonce, but must retain the previously verified account.
  defp valid_nonce?(_claims, %{subject: subject}) when is_binary(subject) and subject != "",
    do: true

  defp valid_nonce?(_, _), do: false

  defp callback_error(%{"error" => _}), do: {:error, :oauth_denied}
  defp callback_error(_), do: :ok

  defp issued_client("dynamic_agent_client", issued) when is_binary(issued) do
    if Regex.match?(~r/\Aoaiapp_[A-Za-z0-9_-]{1,180}\z/, issued),
      do: {:ok, issued},
      else: {:error, :invalid_registration}
  end

  defp issued_client(saved, nil) when saved != "dynamic_agent_client", do: {:ok, saved}
  defp issued_client(saved, saved) when saved != "dynamic_agent_client", do: {:ok, saved}
  defp issued_client(_, _), do: {:error, :invalid_registration}

  defp valid_callback(uri) when is_binary(uri) do
    case URI.parse(uri) do
      %URI{
        scheme: "http",
        host: "127.0.0.1",
        path: "/auth/callback",
        port: port,
        userinfo: nil,
        query: nil,
        fragment: nil
      }
      when port in 1024..65535 ->
        :ok

      _ ->
        {:error, :invalid_callback_uri}
    end
  end

  defp valid_callback(_), do: {:error, :invalid_callback_uri}

  defp secure_equal?(a, b) when is_binary(a) and is_binary(b),
    do: Plug.Crypto.secure_compare(a, b)

  defp secure_equal?(_, _), do: false
  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
end
