defmodule Mix.Tasks.Accounts.CreateOperatorTest do
  use ChatbotHubVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias ChatbotHubVe.Accounts

  test "creates first operator as owner by default and updates existing operators" do
    email = "first-owner@example.com"

    output =
      capture_io(fn ->
        Mix.Tasks.Accounts.CreateOperator.run([
          "--email",
          email,
          "--password",
          "valid-password-123"
        ])
      end)

    assert output =~ "Created owner operator"
    assert {:ok, operator} = Accounts.authenticate_user(email, "valid-password-123")
    assert operator.role == "owner"

    output =
      capture_io(fn ->
        Mix.Tasks.Accounts.CreateOperator.run([
          "--email",
          email,
          "--password",
          "rotated-password-123"
        ])
      end)

    assert output =~ "Updated owner operator"
    assert {:ok, operator} = Accounts.authenticate_user(email, "rotated-password-123")
    assert operator.role == "owner"

    output =
      capture_io(fn ->
        Mix.Tasks.Accounts.CreateOperator.run([
          "--email",
          email,
          "--password",
          "another-password-123",
          "--role",
          "admin"
        ])
      end)

    assert output =~ "Updated admin operator"
    assert {:ok, operator} = Accounts.authenticate_user(email, "another-password-123")
    assert operator.role == "admin"
    refute output =~ "another-password-123"
  end
end
