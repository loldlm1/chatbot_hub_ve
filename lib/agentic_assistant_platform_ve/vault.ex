defmodule AgenticAssistantPlatformVe.Vault do
  @moduledoc """
  Authenticated encryption for server credentials using OTP AES-256-GCM.

  The envelope remains compatible with existing AES.GCM.V1 records. Callers
  perform encryption without serializing credential traffic through a mailbox.
  A dead owner's key is never admitted for new operations. Keys are stable for
  the process lifetime; changing the key requires an explicit data migration.
  """
  use GenServer

  @entry {__MODULE__, :key}
  @header <<1, 10, "AES.GCM.V1">>
  @aad "AES256GCM"

  @doc false
  def start_link(opts \\ []) do
    config = Application.get_env(:agentic_assistant_platform_ve, __MODULE__, [])
    GenServer.start_link(__MODULE__, Keyword.merge(config, opts), name: __MODULE__)
  end

  @impl true
  def init(config) do
    key = decode_key!(Keyword.get(config, :key))
    Process.flag(:trap_exit, true)
    :persistent_term.put(@entry, {self(), key})
    {:ok, :ready}
  end

  @impl true
  def terminate(_reason, _state) do
    case :persistent_term.get(@entry, nil) do
      {owner, _key} when owner == self() -> :persistent_term.erase(@entry)
      _other -> :ok
    end
  end

  @doc "Encrypts a binary with a fresh 96-bit nonce."
  def encrypt(plaintext) when is_binary(plaintext) do
    with {:ok, key} <- current_key() do
      iv = :crypto.strong_rand_bytes(12)
      {body, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plaintext, @aad, 16, true)
      {:ok, <<@header, iv::binary, tag::binary, body::binary>>}
    end
  end

  def encrypt(_other), do: :error

  @doc "Authenticates the complete envelope before returning plaintext."
  def decrypt(<<@header, iv::binary-size(12), tag::binary-size(16), body::binary>>) do
    with {:ok, key} <- current_key(),
         plaintext when is_binary(plaintext) <-
           :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, body, @aad, tag, false) do
      {:ok, plaintext}
    else
      _other -> :error
    end
  end

  def decrypt(_other), do: :error

  @doc "Reports whether the active key differs from the public development fixture."
  def private_key? do
    case current_key() do
      {:ok, key} -> key != <<0::256>>
      :error -> false
    end
  end

  @doc "Encrypts a binary, raising a bounded error on failure."
  def encrypt!(plaintext), do: unwrap!(encrypt(plaintext))

  @doc "Decrypts a binary, raising a bounded error on failure."
  def decrypt!(ciphertext), do: unwrap!(decrypt(ciphertext))

  defp unwrap!({:ok, value}), do: value
  defp unwrap!(:error), do: raise(ArgumentError, "credential encryption operation failed")

  defp current_key do
    case :persistent_term.get(@entry, nil) do
      {owner, key} ->
        if Process.alive?(owner) and Process.whereis(__MODULE__) == owner,
          do: {:ok, key},
          else: :error

      nil ->
        :error
    end
  end

  defp decode_key!(key) when is_binary(key) do
    with {:ok, decoded_key} <- Base.decode64(key),
         32 <- byte_size(decoded_key) do
      decoded_key
    else
      _other ->
        raise ArgumentError,
              "credentials key must be a base64-encoded 32-byte key"
    end
  end

  defp decode_key!(_key) do
    raise ArgumentError, "credentials key is missing"
  end
end
