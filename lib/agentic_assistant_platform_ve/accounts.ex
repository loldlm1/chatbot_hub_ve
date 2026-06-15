defmodule AgenticAssistantPlatformVe.Accounts do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.Accounts.UserToken
  alias AgenticAssistantPlatformVe.Repo

  def list_users(opts \\ []) do
    User
    |> filter_users(opts)
    |> order_by([user], asc: user.email)
    |> Repo.all()
  end

  def get_user(id), do: Repo.get(User, id)
  def get_user!(id), do: Repo.get!(User, id)

  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: normalize_email(email))
  end

  def get_user_by_email(_email), do: nil

  def create_user(attrs) do
    %User{}
    |> User.create_changeset(attrs)
    |> Repo.insert(log: false)
  end

  def update_user(%User{} = user, attrs) do
    user
    |> User.update_changeset(attrs)
    |> Repo.update()
  end

  def update_user_password(%User{} = user, password) do
    user
    |> User.password_changeset(%{password: password})
    |> Repo.update(log: false)
  end

  def disable_user(%User{} = user), do: update_user(user, %{status: "disabled"})

  def authenticate_user(email, password) when is_binary(email) and is_binary(password) do
    case get_user_by_email(email) do
      %User{} = user ->
        cond do
          not User.active?(user) ->
            Bcrypt.no_user_verify()
            {:error, :disabled}

          not User.owner?(user) ->
            Bcrypt.no_user_verify()
            {:error, :invalid_credentials}

          User.valid_password?(user, password) ->
            {:ok, user}

          true ->
            {:error, :invalid_credentials}
        end

      nil ->
        Bcrypt.no_user_verify()
        {:error, :invalid_credentials}
    end
  end

  def authenticate_user(_email, _password) do
    Bcrypt.no_user_verify()
    {:error, :invalid_credentials}
  end

  def generate_user_session_token(%User{} = user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token, log: false)
    token
  end

  def get_user_by_session_token(token) do
    with {:ok, query} <- UserToken.verify_session_token_query(token) do
      Repo.one(query, log: false)
    else
      :error -> nil
    end
  end

  def delete_user_session_token(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token || "", padding: false) do
      decoded_token
      |> UserToken.hash_token()
      |> UserToken.by_token_and_context_query("session")
      |> Repo.delete_all(log: false)

      :ok
    else
      :error -> :ok
    end
  end

  def touch_last_login(%User{} = user) do
    user
    |> User.last_login_changeset(%{last_login_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end

  defp filter_users(query, opts) do
    Enum.reduce(opts, query, fn
      {:role, role}, query -> where(query, [user], user.role == ^role)
      {:status, status}, query -> where(query, [user], user.status == ^status)
      {_key, _value}, query -> query
    end)
  end

  defp normalize_email(email) do
    email
    |> String.trim()
    |> String.downcase()
  end
end
