defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.TokenGrant do
  @moduledoc false
  @derive {Inspect, only: [:expires_at]}
  defstruct [:credentials, :id_token, :expires_at]

  def normalize(payload, client, previous \\ %{})

  def normalize(payload, client, previous)
      when is_map(payload) and is_binary(client) and is_map(previous) do
    refresh = Map.get(payload, "refresh_token", previous["refresh_token"])
    scope = Map.get(payload, "scope", previous["scope"])
    expiry = payload["expires_in"]

    with true <- safe_token?(payload["access_token"]),
         true <- safe_token?(refresh),
         true <- is_binary(scope) and byte_size(scope) <= 4096,
         scopes = String.split(scope, " ", trim: true),
         true <- "resource.invoke" in scopes and "chatgpt.tokens.use.direct" in scopes,
         true <- payload["token_type"] in ["Bearer", "bearer"],
         true <- is_integer(expiry) and expiry in 1..86_400,
         true <- safe_identity?(payload["id_token"], previous) do
      credentials = %{
        "access_token" => payload["access_token"],
        "refresh_token" => refresh,
        "client_id" => client,
        "scope" => Enum.join(scopes, " "),
        "subject" => previous["subject"]
      }

      {:ok,
       %__MODULE__{
         credentials: credentials,
         id_token: payload["id_token"],
         expires_at: DateTime.add(DateTime.utc_now(:second), expiry)
       }}
    else
      _ -> {:error, :invalid_oauth_grant}
    end
  end

  def normalize(_, _, _), do: {:error, :invalid_oauth_grant}

  defp safe_token?(token) when is_binary(token) and byte_size(token) in 1..32_768,
    do: String.valid?(token) and not Regex.match?(~r/[\x00-\x20\x7F]/u, token)

  defp safe_token?(_), do: false
  defp safe_identity?(nil, %{"subject" => subject}) when is_binary(subject), do: subject != ""
  defp safe_identity?(token, _), do: safe_token?(token)
end
