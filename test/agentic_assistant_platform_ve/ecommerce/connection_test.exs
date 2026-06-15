defmodule AgenticAssistantPlatformVe.Ecommerce.ConnectionTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Tenants.Scope

  test "new/1 builds a runtime connection and redacts the token from inspect output" do
    raw_token = "aapv_int_super_secret"

    assert {:ok, connection} =
             Connection.new(
               scope: scope(),
               base_url: " https://store.example.com/ ",
               token: raw_token,
               receive_timeout: 1_000,
               connect_timeout: 500
             )

    assert connection.base_url == "https://store.example.com"
    assert connection.token == raw_token
    assert connection.receive_timeout == 1_000
    assert connection.connect_timeout == 500

    inspected = inspect(connection)

    assert inspected =~ "[REDACTED]"
    assert inspected =~ "ten_abc123"
    refute inspected =~ raw_token
  end

  test "new/1 rejects invalid connection inputs" do
    assert {:error, :invalid_scope} =
             Connection.new(base_url: "https://store.example.com", token: "aapv_int_secret")

    assert {:error, {:missing, :base_url}} =
             Connection.new(scope: scope(), base_url: "", token: "aapv_int_secret")

    assert {:error, {:invalid_timeout, :receive_timeout}} =
             Connection.new(
               scope: scope(),
               base_url: "https://store.example.com",
               token: "aapv_int_secret",
               receive_timeout: 0
             )
  end

  defp scope do
    %Scope{
      tenant_id: 123,
      tenant_public_id: "ten_abc123",
      status: "active",
      tier: "starter"
    }
  end
end
