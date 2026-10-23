defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthHTTP do
  @moduledoc "Official OpenAI public-client endpoints over certificate-verified HTTPS."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Inference.OAuthClient
  @token_url "https://auth.openai.com/api/accounts/oauth/token"
  @resource "https://api.openai.com/v1"

  @impl true
  def exchange(claim, opts \\ []) do
    form = [
      grant_type: "authorization_code",
      code: claim.code,
      client_id: claim.client_id,
      code_verifier: claim.authorization.verifier,
      redirect_uri: claim.authorization.redirect_uri,
      resource: @resource
    ]

    request(:post, @token_url, Keyword.put(opts, :form, form))
  end

  @impl true
  def refresh(credentials, opts \\ []) do
    form = [
      grant_type: "refresh_token",
      client_id: credentials["client_id"],
      refresh_token: credentials["refresh_token"],
      resource: @resource
    ]

    request(:post, @token_url, Keyword.put(opts, :form, form))
  end

  @impl true
  def jwks(opts \\ []), do: request(:get, "https://auth.openai.com/.well-known/jwks.json", opts)

  @impl true
  def models(credentials, opts \\ []) do
    token = credentials["access_token"] || credentials["api_key"]

    case request(
           :get,
           "https://api.openai.com/v1/models",
           Keyword.put(opts, :auth, {:bearer, token})
         ) do
      {:ok, %{"models" => models}} when is_list(models) ->
        {:ok, models}

      {:ok, %{"data" => models}} when is_list(models) ->
        {:ok, Enum.map(models, &Map.put(&1, "slug", &1["id"]))}

      {:ok, _other} ->
        {:error, :invalid_model_catalog}

      error ->
        error
    end
  end

  defp request(method, url, opts) do
    # Test plug injection is a server-owned argument; callers never supply URLs,
    # redirect policy, TLS verification settings or an automatic retry policy.
    options =
      Keyword.take(opts, [:form, :auth, :plug]) ++
        [
          method: method,
          url: url,
          retry: false,
          redirect: false,
          receive_timeout: 15_000,
          connect_options: [timeout: 5_000]
        ]

    case Req.request(options) do
      {:ok, %{status: status, body: body}} when status in 200..299 and is_map(body) -> {:ok, body}
      {:ok, %{status: status}} when status in [401, 403] -> {:error, :reauthorization_required}
      {:ok, %{status: 429}} -> {:error, :provider_limited}
      {:ok, _response} -> {:error, :oauth_provider_error}
      {:error, _reason} -> {:error, :oauth_unavailable}
    end
  end
end
