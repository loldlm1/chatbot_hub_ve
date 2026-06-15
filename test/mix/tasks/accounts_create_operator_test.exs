defmodule Mix.Tasks.Accounts.CreateOperatorTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Accounts

  setup do
    previous_role = System.get_env("ADMIN_ROLE")
    System.delete_env("ADMIN_ROLE")

    on_exit(fn ->
      if previous_role do
        System.put_env("ADMIN_ROLE", previous_role)
      else
        System.delete_env("ADMIN_ROLE")
      end
    end)
  end

  test "creates and updates owner operators" do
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

    refute output =~ "rotated-password-123"
  end

  test "rejects deprecated role configuration" do
    assert_raise Mix.Error, ~r/roles are owner-only/, fn ->
      Mix.Tasks.Accounts.CreateOperator.run([
        "--email",
        "owner-only@example.com",
        "--password",
        "valid-password-123",
        "--role",
        "admin"
      ])
    end
  end
end
