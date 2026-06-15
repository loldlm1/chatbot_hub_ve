defmodule AgenticAssistantPlatformVe.Accounts.UserToken do
  use Ecto.Schema

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Accounts.User

  @session_validity_days 14
  @rand_size 32

  schema "accounts_user_tokens" do
    field :token, :binary
    field :context, :string
    field :expires_at, :utc_datetime

    belongs_to :user, User, foreign_key: :accounts_user_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def build_session_token(%User{} = user) do
    token = :crypto.strong_rand_bytes(@rand_size)
    hashed_token = hash_token(token)

    {Base.url_encode64(token, padding: false),
     %__MODULE__{
       token: hashed_token,
       context: "session",
       accounts_user_id: user.id,
       expires_at: DateTime.add(DateTime.utc_now(:second), @session_validity_days, :day)
     }}
  end

  def verify_session_token_query(token) when is_binary(token) do
    with {:ok, decoded_token} <- Base.url_decode64(token, padding: false) do
      hashed_token = hash_token(decoded_token)

      query =
        from token in by_token_and_context_query(hashed_token, "session"),
          join: user in assoc(token, :user),
          where: token.expires_at > ^DateTime.utc_now(:second),
          where: user.status == "active",
          where: user.role == "owner",
          select: user

      {:ok, query}
    else
      :error -> :error
    end
  end

  def verify_session_token_query(_token), do: :error

  def by_token_and_context_query(token, context) do
    from __MODULE__,
      where: [token: ^token, context: ^context]
  end

  def user_and_contexts_query(%User{id: user_id}, contexts) do
    from token in __MODULE__,
      where: token.accounts_user_id == ^user_id and token.context in ^List.wrap(contexts)
  end

  def hash_token(token), do: :crypto.hash(:sha256, token)
end
