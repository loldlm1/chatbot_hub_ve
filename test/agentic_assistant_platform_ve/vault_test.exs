defmodule AgenticAssistantPlatformVe.VaultTest do
  use ExUnit.Case, async: false
  alias AgenticAssistantPlatformVe.Vault
  alias AgenticAssistantPlatformVe.Encrypted.Binary

  # Fixed fixture produced by the previously configured Cloak1.1.4 GCM cipher:
  # tag AES.GCM.V1, twelve-byte IV, sixteen-byte authentication tag, same AAD.
  test "decrypts the existing authenticated envelope without changing persisted bytes" do
    legacy_fixture =
      Base.decode64!("AQpBRVMuR0NNLlYx7Qj+531P55jNTMqcAGqEUWKSR+PCP49gu61F1RLWE4mR1rtYxTs=")

    assert {:ok, "legacy-key"} = Vault.decrypt(legacy_fixture)
    iv = <<0::96>>

    {body, tag} =
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        <<0::256>>,
        iv,
        "legacy-key",
        "AES256GCM",
        16,
        true
      )

    legacy = <<1, 10, "AES.GCM.V1", iv::binary, tag::binary, body::binary>>
    assert {:ok, "legacy-key"} = Vault.decrypt(legacy)
    assert {:ok, "legacy-key"} = Binary.load(legacy)
  end

  test "tampered, truncated, unknown and malformed ciphertext never becomes plaintext" do
    {:ok, encrypted} = Vault.encrypt("private-key")
    <<head::binary-size(byte_size(encrypted) - 1), last>> = encrypted
    assert :error = Vault.decrypt(head <> <<Bitwise.bxor(last, 1)>>)

    for invalid <- [
          <<>>,
          <<1>>,
          <<1, 255>>,
          <<1, 3, "bad", 0::224>>,
          binary_part(encrypted, 0, 14)
        ] do
      assert :error = Vault.decrypt(invalid)
      assert :error = Binary.load(invalid)
    end
  end

  test "new envelopes randomize nonces and Ecto casts only binaries or nil" do
    {:ok, first} = Binary.dump("private-key")
    {:ok, second} = Binary.dump("private-key")
    refute first == second
    assert {:ok, "private-key"} = Binary.load(first)
    assert {:ok, nil} = Binary.load(nil)
    assert {:ok, nil} = Binary.dump(nil)
    assert :error = Binary.cast(%{"raw" => "key"})
  end

  test "every envelope component authenticates and arbitrary binaries round trip" do
    for plaintext <- ["", <<0, 255, 128>>, "private-key"] do
      assert {:ok, encrypted} = Vault.encrypt(plaintext)
      assert {:ok, ^plaintext} = Vault.decrypt(encrypted)
      <<1, 10, "AES.GCM.V1", iv::binary-size(12), tag::binary-size(16), body::binary>> = encrypted

      assert :crypto.crypto_one_time_aead(
               :aes_256_gcm,
               <<0::256>>,
               iv,
               body,
               "AES256GCM",
               tag,
               false
             ) == plaintext

      for offset <- [0, 3, 12, 24, byte_size(encrypted) - 1] do
        <<before::binary-size(offset), byte, after_bytes::binary>> = encrypted
        assert :error = Vault.decrypt(before <> <<Bitwise.bxor(byte, 1)>> <> after_bytes)
      end
    end

    iv = <<0::96>>

    {body, tag} =
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        <<1::256>>,
        iv,
        "wrong-key",
        "AES256GCM",
        16,
        true
      )

    assert :error = Vault.decrypt(<<1, 10, "AES.GCM.V1", iv::binary, tag::binary, body::binary>>)
  end

  test "the supervised owner can restart without exposing its key or accepting stale state" do
    owner = Process.whereis(Vault)
    assert {:error, {:already_started, ^owner}} = Vault.start_link(key: "invalid")
    assert :sys.get_state(owner) == :ready
    refute inspect(:sys.get_status(owner)) =~ "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    {:ok, encrypted} = Vault.encrypt("restart")
    :ok = Supervisor.terminate_child(AgenticAssistantPlatformVe.Supervisor, Vault)
    on_exit(fn -> Supervisor.restart_child(AgenticAssistantPlatformVe.Supervisor, Vault) end)
    assert :error = Vault.encrypt("closed")
    assert :error = Vault.decrypt(encrypted)

    assert {:ok, restarted} =
             Supervisor.restart_child(AgenticAssistantPlatformVe.Supervisor, Vault)

    refute restarted == owner
    assert {:ok, "restart"} = Vault.decrypt(encrypted)
  end
end
