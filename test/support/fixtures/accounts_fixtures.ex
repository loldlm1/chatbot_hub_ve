defmodule ChatbotHubVe.AccountsFixtures do
  alias ChatbotHubVe.Accounts

  def unique_operator_email do
    "operator#{System.unique_integer([:positive])}@example.com"
  end

  def valid_operator_password, do: "valid-password-123"

  def valid_operator_attrs(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_operator_email(),
      password: valid_operator_password(),
      role: "owner",
      status: "active"
    })
  end

  def operator_fixture(attrs \\ %{}) do
    {:ok, operator} =
      attrs
      |> valid_operator_attrs()
      |> Accounts.create_user()

    operator
  end

  def admin_operator_fixture(attrs \\ %{}) do
    operator_fixture(Enum.into(attrs, %{role: "admin"}))
  end

  def viewer_operator_fixture(attrs \\ %{}) do
    operator_fixture(Enum.into(attrs, %{role: "viewer"}))
  end
end
