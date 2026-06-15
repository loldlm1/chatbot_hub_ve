defmodule AgenticAssistantPlatformVe.ApiKeys.TokenCrypto do
  @token_bytes 32
  @token_prefixes %{
    "widget" => "aapv_wgt",
    "integration" => "aapv_int",
    "admin" => "aapv_adm"
  }
  @token_hint_length 16

  def token_prefixes, do: @token_prefixes

  def generate_token(token_type) do
    with {:ok, normalized_type} <- normalize_token_type(token_type),
         {:ok, prefix} <- prefix_for(normalized_type) do
      random =
        @token_bytes
        |> :crypto.strong_rand_bytes()
        |> Base.url_encode64(padding: false)

      raw_token = prefix <> "_" <> random

      {:ok,
       %{
         raw_token: raw_token,
         token_digest: digest_token(raw_token),
         token_prefix: token_hint(raw_token),
         token_type: normalized_type
       }}
    end
  end

  def digest_token(raw_token) when is_binary(raw_token) do
    :crypto.mac(:hmac, :sha256, token_digest_secret!(), raw_token)
  end

  def secure_compare(left, right) when is_binary(left) and is_binary(right) do
    byte_size(left) == byte_size(right) and Plug.Crypto.secure_compare(left, right)
  end

  def secure_compare(_left, _right), do: false

  def parse_token_type(raw_token) when is_binary(raw_token) do
    Enum.find_value(@token_prefixes, {:error, :invalid_token}, fn {token_type, prefix} ->
      if String.starts_with?(raw_token, prefix <> "_") do
        {:ok, token_type}
      end
    end)
  end

  def parse_token_type(_raw_token), do: {:error, :invalid_token}

  def normalize_token_type(token_type) when is_atom(token_type) do
    token_type
    |> Atom.to_string()
    |> normalize_token_type()
  end

  def normalize_token_type(token_type) when is_binary(token_type) do
    if Map.has_key?(@token_prefixes, token_type) do
      {:ok, token_type}
    else
      {:error, :invalid_token_type}
    end
  end

  def normalize_token_type(_token_type), do: {:error, :invalid_token_type}

  def token_hint(raw_token) when is_binary(raw_token) do
    String.slice(raw_token, 0, @token_hint_length)
  end

  defp prefix_for(token_type) do
    case Map.fetch(@token_prefixes, token_type) do
      {:ok, prefix} -> {:ok, prefix}
      :error -> {:error, :invalid_token_type}
    end
  end

  defp token_digest_secret! do
    case Application.get_env(:agentic_assistant_platform_ve, :token_digest_secret) do
      secret when is_binary(secret) and byte_size(secret) > 0 ->
        secret

      _ ->
        raise """
        TOKEN_DIGEST_SECRET is missing.
        Generate one with: mix phx.gen.secret
        """
    end
  end
end
