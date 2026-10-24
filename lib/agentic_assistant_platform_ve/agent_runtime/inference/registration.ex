defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Registration do
  @moduledoc "Official token exchange and serialized refresh; network work stays outside transactions."
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    OAuthHTTP,
    OpenAIOAuth,
    TokenGrant
  }

  def complete(params, client \\ OAuthHTTP) do
    with {:ok, claim} <- Connections.claim_oauth_callback(params) do
      result = exchange(claim, client)

      case result do
        {:ok, grant, identity} ->
          Connections.finish_oauth(claim, grant, identity)

        {:error, _} = error ->
          Connections.reject_oauth(claim)
          error
      end
    end
  end

  def refresh(scope, client \\ OAuthHTTP) do
    with {:ok, claim} <- Connections.claim_refresh(scope) do
      finish_refresh(claim, client)
    end
  end

  @doc "Refreshes only the exact registration explicitly requested by a current owner."
  def refresh(ref, scope, id, version, client \\ OAuthHTTP, opts \\ []) do
    with {:ok, claim} <- Connections.claim_refresh(ref, scope, id, version) do
      finish_refresh(%{claim | job_id: Keyword.get(opts, :job_id)}, client)
    end
  end

  defp finish_refresh(claim, client) do
    result = refresh_grant(claim.credentials, client)

    case Connections.finish_refresh(claim, result) do
      {:ok, :reauthorization_required} -> {:error, :reauthorization_required}
      other -> other
    end
  end

  defp exchange(claim, client) do
    with {:ok, payload} <- client.exchange(claim),
         {:ok, grant} <- TokenGrant.normalize(payload, claim.client_id),
         {:ok, jwks} <- client.jwks(),
         {:ok, identity} <-
           OpenAIOAuth.verify_id_token(grant.id_token, jwks, %{
             client_id: claim.client_id,
             nonce: claim.authorization.nonce
           }) do
      {:ok, grant, identity}
    end
  rescue
    _ -> {:error, :oauth_unavailable}
  catch
    :exit, _ -> {:error, :oauth_unavailable}
  end

  defp refresh_grant(previous, client) do
    with {:ok, payload} <- client.refresh(previous),
         {:ok, grant} <- TokenGrant.normalize(payload, previous["client_id"], previous),
         :ok <- refresh_identity(grant, previous, client) do
      {:ok, grant}
    end
  rescue
    _ -> {:error, :oauth_unavailable}
  catch
    :exit, _ -> {:error, :oauth_unavailable}
  end

  defp refresh_identity(%{id_token: nil}, _previous, _client), do: :ok

  defp refresh_identity(grant, previous, client) do
    with {:ok, jwks} <- client.jwks(),
         {:ok, _identity} <-
           OpenAIOAuth.verify_id_token(grant.id_token, jwks, %{
             client_id: previous["client_id"],
             subject: previous["subject"]
           }),
         do: :ok
  end
end
