defmodule AgenticAssistantPlatformVe.ReleaseTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Release
  alias AgenticAssistantPlatformVe.Tenants.Tenant
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Widget.Settings

  setup do
    admin_env = %{
      "ADMIN_EMAIL" => System.get_env("ADMIN_EMAIL"),
      "ADMIN_PASSWORD" => System.get_env("ADMIN_PASSWORD"),
      "ADMIN_STATUS" => System.get_env("ADMIN_STATUS"),
      "ADMIN_ROLE" => System.get_env("ADMIN_ROLE")
    }

    System.delete_env("ADMIN_EMAIL")
    System.delete_env("ADMIN_PASSWORD")
    System.delete_env("ADMIN_STATUS")
    System.delete_env("ADMIN_ROLE")

    on_exit(fn ->
      Enum.each(admin_env, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)
  end

  test "create_operator_from_env creates and updates an owner without seed data" do
    email = "release-owner@example.com"
    password = "valid-password-123"
    rotated_password = "rotated-password-123"

    System.put_env("ADMIN_EMAIL", email)
    System.put_env("ADMIN_PASSWORD", password)

    output = capture_io(fn -> Release.create_operator_from_env() end)

    assert output =~ "Created owner operator #{email}."
    refute output =~ password
    assert {:ok, operator} = Accounts.authenticate_user(email, password)
    assert operator.role == "owner"
    assert operator.status == "active"
    assert Repo.aggregate(User, :count) == 1
    assert Repo.aggregate(Tenant, :count) == 0
    assert Repo.aggregate(TenantOrigin, :count) == 0
    assert Repo.aggregate(ApiKey, :count) == 0
    assert Repo.aggregate(Settings, :count) == 0
    assert Repo.aggregate(ConnectionSetting, :count) == 0

    System.put_env("ADMIN_PASSWORD", rotated_password)

    output = capture_io(fn -> Release.create_operator_from_env() end)

    assert output =~ "Updated owner operator #{email}."
    refute output =~ rotated_password
    assert {:ok, operator} = Accounts.authenticate_user(email, rotated_password)
    assert operator.role == "owner"
    assert Repo.aggregate(User, :count) == 1
  end

  test "create_operator_from_env fails when admin credentials are missing" do
    System.put_env("ADMIN_EMAIL", "release-owner@example.com")

    assert_raise RuntimeError, "Missing ADMIN_PASSWORD.", fn ->
      Release.create_operator_from_env()
    end
  end

  test "create_operator_from_env rejects deprecated role configuration" do
    System.put_env("ADMIN_EMAIL", "release-owner@example.com")
    System.put_env("ADMIN_PASSWORD", "valid-password-123")
    System.put_env("ADMIN_ROLE", "admin")

    assert_raise RuntimeError, ~r/roles are owner-only/, fn ->
      Release.create_operator_from_env()
    end
  end
end
