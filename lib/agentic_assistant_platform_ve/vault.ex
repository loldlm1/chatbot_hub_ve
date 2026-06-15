defmodule AgenticAssistantPlatformVe.Vault do
  use Cloak.Vault, otp_app: :agentic_assistant_platform_ve

  @impl GenServer
  def init(config) do
    key =
      config
      |> Keyword.fetch!(:key)
      |> decode_key!()

    config =
      Keyword.put(config, :ciphers,
        default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: key, iv_length: 12}
      )

    {:ok, config}
  end

  defp decode_key!(key) when is_binary(key) do
    with {:ok, decoded_key} <- Base.decode64(key),
         32 <- byte_size(decoded_key) do
      decoded_key
    else
      _other ->
        raise ArgumentError,
              "AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY must be a base64-encoded 32-byte key"
    end
  end

  defp decode_key!(_key) do
    raise ArgumentError, "AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY is missing"
  end
end
