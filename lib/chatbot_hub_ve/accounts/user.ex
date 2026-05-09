defmodule ChatbotHubVe.Accounts.User do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Accounts.UserToken

  @roles ~w(owner admin viewer)
  @statuses ~w(active disabled)

  @derive {Inspect, except: [:hashed_password]}
  schema "accounts_users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :role, :string, default: "viewer"
    field :status, :string, default: "active"
    field :activated_at, :utc_datetime
    field :last_login_at, :utc_datetime

    has_many :tokens, UserToken, foreign_key: :accounts_user_id

    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles
  def statuses, do: @statuses

  def create_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :password, :role, :status, :activated_at])
    |> validate_email()
    |> validate_password()
    |> validate_role_status()
    |> put_default_activated_at()
    |> maybe_hash_password()
  end

  def update_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :role, :status, :activated_at, :last_login_at])
    |> validate_email()
    |> validate_role_status()
  end

  def password_changeset(user, attrs) do
    user
    |> cast(attrs, [:password])
    |> validate_password()
    |> maybe_hash_password()
  end

  def last_login_changeset(user, attrs) do
    user
    |> cast(attrs, [:last_login_at])
    |> validate_required([:last_login_at])
  end

  def active?(%__MODULE__{status: "active"}), do: true
  def active?(%__MODULE__{}), do: false

  def can_mutate?(%__MODULE__{role: role}) when role in ["owner", "admin"], do: true
  def can_mutate?(%__MODULE__{}), do: false

  def owner?(%__MODULE__{role: "owner"}), do: true
  def owner?(%__MODULE__{}), do: false

  def valid_password?(%__MODULE__{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_user, _password) do
    Bcrypt.no_user_verify()
    false
  end

  defp validate_email(changeset) do
    changeset
    |> validate_required([:email])
    |> update_change(:email, fn email ->
      email
      |> String.trim()
      |> String.downcase()
    end)
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+$/)
    |> validate_length(:email, max: 160)
    |> unique_constraint(:email)
  end

  defp validate_password(changeset) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 128)
  end

  defp validate_role_status(changeset) do
    changeset
    |> validate_required([:role, :status])
    |> validate_inclusion(:role, @roles)
    |> validate_inclusion(:status, @statuses)
    |> check_constraint(:role, name: :accounts_users_role_check)
    |> check_constraint(:status, name: :accounts_users_status_check)
  end

  defp put_default_activated_at(changeset) do
    if get_field(changeset, :activated_at) do
      changeset
    else
      put_change(changeset, :activated_at, DateTime.utc_now(:second))
    end
  end

  defp maybe_hash_password(changeset) do
    case get_change(changeset, :password) do
      password when is_binary(password) ->
        changeset
        |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
        |> delete_change(:password)

      _other ->
        changeset
    end
  end
end
