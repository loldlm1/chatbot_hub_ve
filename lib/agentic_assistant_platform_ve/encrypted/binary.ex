defmodule AgenticAssistantPlatformVe.Encrypted.Binary do
  @moduledoc "Ecto binary type for authenticated, server-side credential encryption."
  use Ecto.Type
  alias AgenticAssistantPlatformVe.Vault

  @impl true
  def type, do: :binary

  @impl true
  def cast(nil), do: {:ok, nil}
  def cast(value) when is_binary(value), do: {:ok, value}
  def cast(_other), do: :error

  @impl true
  def dump(nil), do: {:ok, nil}
  def dump(value), do: Vault.encrypt(value)

  @impl true
  def load(nil), do: {:ok, nil}
  def load(value), do: Vault.decrypt(value)

  @impl true
  def embed_as(_format), do: :self

  @impl true
  def equal?(left, right), do: left == right
end
