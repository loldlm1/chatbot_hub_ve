defmodule AgenticAssistantPlatformVe.Providers.CredentialsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Providers.Credentials

  @secret "synthetic-vault-provider-secret"

  test "authenticated envelope binds ciphertext to tenant connection role mode and generation" do
    identity = identity()
    assert {:ok, ciphertext} = Credentials.encrypt(identity, %{api_key: @secret})
    assert {:ok, %{"api_key" => @secret}} = Credentials.decrypt(identity, ciphertext)

    for changed <- [
          %{tenant_id: identity.tenant_id + 1},
          %{id: Ecto.UUID.generate()},
          %{role: "fallback"},
          %{auth_mode: "oauth"},
          %{generation: 2}
        ] do
      assert {:error, :invalid_credentials} =
               Credentials.decrypt(Map.merge(identity, changed), ciphertext)
    end
  end

  test "tampered and malformed authenticated-decryption results fail closed" do
    identity = identity()
    assert {:ok, ciphertext} = Credentials.encrypt(identity, %{api_key: @secret})
    size = byte_size(ciphertext) - 1
    <<prefix::binary-size(size), last>> = ciphertext
    corrupted = prefix <> <<Bitwise.bxor(last, 1)>>
    assert {:error, :invalid_credentials} = Credentials.decrypt(identity, corrupted)
    assert {:error, :invalid_credentials} = Credentials.decrypt(identity, "invalid")
    assert {:error, :invalid_credentials} = Credentials.encrypt(identity, %{api_key: ""})

    assert {:error, :invalid_credentials} =
             Credentials.encrypt(identity, %{api_key: @secret, unknown: @secret})
  end

  defp identity do
    %{
      id: Ecto.UUID.generate(),
      tenant_id: scope_fixture().tenant_id,
      role: "primary",
      provider: "openai",
      auth_mode: "api_key",
      generation: 1
    }
  end
end
