defmodule AgenticAssistantPlatformVe.Ecommerce.Credentials do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @doc false
  def registration(%Scope{} = scope, id) do
    with {:ok, setting} <- fetch_scoped_setting(scope, id),
         :ok <- ensure_active(setting),
         {:ok, token} <- resolve_token(setting) do
      {:ok, setting, token}
    end
  end

  def resolve(%Scope{} = scope, %ConnectionSetting{} = setting) do
    with {:ok, setting} <- load_scoped_setting(scope, setting),
         :ok <- ensure_active(setting),
         {:ok, token} <- resolve_token(setting) do
      {:ok, token}
    end
  end

  def resolve(%Scope{} = scope, id) when is_binary(id) or is_integer(id) do
    with {:ok, setting} <- fetch_scoped_setting(scope, id),
         :ok <- ensure_active(setting),
         {:ok, token} <- resolve_token(setting) do
      {:ok, token}
    end
  end

  def configured?(%Scope{} = scope, %ConnectionSetting{} = setting) do
    case load_scoped_setting(scope, setting) do
      {:ok, setting} -> ConnectionSetting.credential_configured?(setting)
      {:error, _reason} -> false
    end
  end

  def configured?(%Scope{} = scope, id) when is_binary(id) or is_integer(id) do
    case fetch_scoped_setting(scope, id) do
      {:ok, setting} -> ConnectionSetting.credential_configured?(setting)
      {:error, _reason} -> false
    end
  end

  defp load_scoped_setting(%Scope{} = scope, %ConnectionSetting{id: id}) when not is_nil(id) do
    fetch_scoped_setting(scope, id)
  end

  defp load_scoped_setting(_scope, _setting), do: {:error, :not_found}

  defp fetch_scoped_setting(%Scope{} = scope, id) do
    query =
      from setting in ConnectionSetting,
        where: setting.id == ^id and setting.tenant_id == ^scope.tenant_id

    case Repo.one(query) do
      %ConnectionSetting{} = setting -> {:ok, setting}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_active(%ConnectionSetting{status: "active"}), do: :ok
  defp ensure_active(%ConnectionSetting{}), do: {:error, :connection_inactive}

  defp resolve_token(%ConnectionSetting{} = setting) do
    cond do
      present?(setting.encrypted_credential) ->
        {:ok, setting.encrypted_credential}

      runtime_env_var = ConnectionSetting.runtime_env_var(setting) ->
        resolve_env_token(runtime_env_var)

      true ->
        {:error, :missing_credential}
    end
  end

  defp resolve_env_token(runtime_env_var) do
    case System.get_env(runtime_env_var) do
      token when is_binary(token) ->
        token = String.trim(token)
        if token == "", do: {:error, :missing_credential}, else: {:ok, token}

      _other ->
        {:error, :missing_credential}
    end
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
