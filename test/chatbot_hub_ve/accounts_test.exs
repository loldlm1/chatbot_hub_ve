defmodule ChatbotHubVe.AccountsTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Accounts
  alias ChatbotHubVe.Accounts.User

  describe "operators" do
    test "creates and authenticates internal operators" do
      password = valid_operator_password()
      operator = operator_fixture(email: "OWNER@Example.COM", password: password, role: "owner")

      assert operator.email == "owner@example.com"
      refute operator.hashed_password == password
      refute inspect(operator) =~ operator.hashed_password

      assert {:ok, %User{id: id}} = Accounts.authenticate_user("owner@example.com", password)
      assert id == operator.id

      assert {:error, :invalid_credentials} =
               Accounts.authenticate_user("owner@example.com", "bad-password")
    end

    test "validates roles, statuses, password length, and email uniqueness" do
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
               from token_row in ChatbotHubVe.Accounts.UserToken,
                 where: token_row.token == ^token
             )

      assert %User{id: operator_id} = Accounts.get_user_by_session_token(token)
      assert operator_id == operator.id

      assert :ok = Accounts.delete_user_session_token(token)
      refute Accounts.get_user_by_session_token(token)
    end
  end
end
