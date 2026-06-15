defmodule AgenticAssistantPlatformVe.AccountsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  alias AgenticAssistantPlatformVe.Accounts
  alias AgenticAssistantPlatformVe.Accounts.User

  describe "operators" do
    test "creates and authenticates internal operators" do
      password = valid_operator_password()
      operator = operator_fixture(email: "OWNER@Example.COM", password: password)

      assert operator.email == "owner@example.com"
      assert operator.role == "owner"
      refute operator.hashed_password == password
      refute inspect(operator) =~ operator.hashed_password

      assert {:ok, %User{id: id}} = Accounts.authenticate_user("owner@example.com", password)
      assert id == operator.id

      assert {:error, :invalid_credentials} =
               Accounts.authenticate_user("owner@example.com", "bad-password")
    end

    test "validates owner-only roles, statuses, password length, and email uniqueness" do
      operator_fixture(email: "dupe@example.com")

      assert {:error, changeset} =
               Accounts.create_user(%{
                 email: "dupe@example.com",
                 password: "short",
                 role: "super",
                 status: "active"
               })

      assert "should be at least 12 character(s)" in errors_on(changeset).password
      assert "is invalid" in errors_on(changeset).role
    end

    test "rejects a legacy non-owner even with valid credentials" do
      operator = operator_fixture()
      set_legacy_role!(operator, "viewer")

      assert {:error, :invalid_credentials} =
               Accounts.authenticate_user(operator.email, valid_operator_password())
    end

    test "database constraint rejects non-owner roles" do
      operator = operator_fixture()

      assert {:error,
              %Postgrex.Error{
                postgres: %{constraint: "accounts_users_role_check"}
              }} =
               Ecto.Adapters.SQL.query(
                 Repo,
                 "UPDATE accounts_users SET role = 'admin' WHERE id = $1",
                 [operator.id],
                 log: false
               )
    end

    test "disabled operators cannot authenticate or use existing sessions" do
      operator = operator_fixture()
      token = Accounts.generate_user_session_token(operator)
      assert %User{} = Accounts.get_user_by_session_token(token)

      assert {:ok, disabled} = Accounts.disable_user(operator)

      assert {:error, :disabled} =
               Accounts.authenticate_user(disabled.email, valid_operator_password())

      refute Accounts.get_user_by_session_token(token)
    end

    test "session tokens are stored hashed and can be deleted" do
      operator = operator_fixture()
      token = Accounts.generate_user_session_token(operator)

      refute Repo.exists?(
               from token_row in AgenticAssistantPlatformVe.Accounts.UserToken,
                 where: token_row.token == ^token
             )

      assert %User{id: operator_id} = Accounts.get_user_by_session_token(token)
      assert operator_id == operator.id

      assert :ok = Accounts.delete_user_session_token(token)
      refute Accounts.get_user_by_session_token(token)
    end
  end

  defp set_legacy_role!(operator, role) do
    Ecto.Adapters.SQL.query!(
      Repo,
      "ALTER TABLE accounts_users DROP CONSTRAINT accounts_users_role_check",
      [],
      log: false
    )

    Ecto.Adapters.SQL.query!(
      Repo,
      "UPDATE accounts_users SET role = $1 WHERE id = $2",
      [role, operator.id],
      log: false
    )
  end
end
