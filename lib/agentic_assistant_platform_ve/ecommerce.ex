defmodule AgenticAssistantPlatformVe.Ecommerce do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Ecommerce.Credentials
  alias AgenticAssistantPlatformVe.Ecommerce.HttpClient
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def health(connection, opts \\ []), do: provider().health(connection, opts)

  def profile(connection, opts \\ []), do: provider().profile(connection, opts)

  def list_products(connection, opts \\ []), do: provider().list_products(connection, opts)

  def get_product(connection, external_id, opts \\ []),
    do: provider().get_product(connection, external_id, opts)

  def list_policies(connection, opts \\ []), do: provider().list_policies(connection, opts)

  def live_facts(connection, products, opts \\ []),
    do: provider().live_facts(connection, products, opts)

  def list_connection_settings(%Scope{} = scope, opts \\ []) do
    ConnectionSetting
    |> where([setting], setting.tenant_id == ^scope.tenant_id)
    |> filter_connection_settings(opts)
    |> order_by([setting], asc: setting.name)
    |> Repo.all()
    |> Enum.map(&ConnectionSetting.redact_credential/1)
  end

  def get_connection_setting(%Scope{} = scope, id) do
    case raw_connection_setting(scope, id) do
      %ConnectionSetting{} = setting -> ConnectionSetting.redact_credential(setting)
      nil -> nil
    end
  end

  def get_active_connection_setting(%Scope{} = scope, id) do
    with %ConnectionSetting{status: "active"} = setting <- raw_connection_setting(scope, id) do
      ConnectionSetting.redact_credential(setting)
    else
      %ConnectionSetting{} -> nil
      nil -> nil
    end
  end

  def resolve_connection_setting_by_source_store(%Scope{} = scope, source, source_store_id) do
    with {:ok, source} <- normalize_source(source),
         {:ok, source_store_id} <- normalize_source_store_id(source_store_id) do
      query =
        ConnectionSetting
        |> where([setting], setting.tenant_id == ^scope.tenant_id)
        |> where([setting], setting.provider == ^source)
        |> where([setting], setting.source_store_id == ^source_store_id)
        |> where([setting], setting.status == "active")
        |> limit(2)

      case Repo.all(query) do
        [setting] -> {:ok, ConnectionSetting.redact_credential(setting)}
        [] -> {:error, :connection_not_found}
        [_first, _second | _rest] -> {:error, :ambiguous_connection}
      end
    end
  end

  def create_connection_setting(%Scope{} = scope, attrs \\ %{}) do
    %ConnectionSetting{tenant_id: scope.tenant_id}
    |> ConnectionSetting.create_changeset(attrs)
    |> Repo.insert()
    |> redact_credential_result()
  end

  def update_connection_setting(%Scope{} = scope, %ConnectionSetting{} = setting, attrs) do
    with :ok <- ensure_setting_tenant(scope, setting),
         %ConnectionSetting{} = setting <- raw_connection_setting(scope, setting.id) do
      setting
      |> ConnectionSetting.update_changeset(attrs)
      |> Repo.update()
      |> redact_credential_result()
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  def disable_connection_setting(%Scope{} = scope, id) do
    case raw_connection_setting(scope, id) do
      %ConnectionSetting{} = setting ->
        setting
        |> ConnectionSetting.lifecycle_changeset(%{status: "disabled"})
        |> Repo.update()
        |> redact_credential_result()

      nil ->
        {:error, :not_found}
    end
  end

  def resolve_connection_token(%Scope{} = scope, %ConnectionSetting{} = setting),
    do: Credentials.resolve(scope, setting)

  def resolve_connection_token(%Scope{} = scope, id), do: Credentials.resolve(scope, id)

  @doc "Resolves one current endpoint/credential snapshot for TLS-only agent content calls."
  def runtime_connection(%Scope{} = scope, id, opts \\ []) do
    with {:ok, setting, token} <- Credentials.registration(scope, id),
         %URI{scheme: "https", host: host, userinfo: nil, query: nil, fragment: nil}
         when is_binary(host) and host != "" <- URI.parse(setting.base_url),
         {:ok, connection} <-
           build_connection(
             scope,
             setting,
             token,
             Keyword.take(opts, [:receive_timeout, :connect_timeout])
           ) do
      {:ok, connection}
    else
      _ -> {:error, :secure_connection_unavailable}
    end
  end

  def connection_credential_configured?(%Scope{} = scope, %ConnectionSetting{} = setting),
    do: Credentials.configured?(scope, setting)

  def connection_credential_configured?(%Scope{} = scope, id),
    do: Credentials.configured?(scope, id)

  def build_connection(%Scope{} = scope, %ConnectionSetting{} = setting, token, opts \\ []) do
    with :ok <- ensure_setting_tenant(scope, setting),
         :ok <- ensure_setting_active(setting) do
      Connection.new(
        scope: scope,
        base_url: setting.base_url,
        token: token,
        receive_timeout: timeout_value(setting, opts, :receive_timeout, 15_000),
        connect_timeout: timeout_value(setting, opts, :connect_timeout, 5_000),
        metadata: %{
          connection_setting_id: setting.id,
          provider: setting.provider
        }
      )
    end
  end

  defp ensure_setting_tenant(%Scope{} = scope, %ConnectionSetting{} = setting) do
    if setting.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp raw_connection_setting(%Scope{} = scope, id) do
    Repo.get_by(ConnectionSetting, id: id, tenant_id: scope.tenant_id)
  end

  defp normalize_source(source) when is_binary(source) do
    source = String.trim(source)

    cond do
      source == "" -> {:error, :missing_source}
      source in ConnectionSetting.providers() -> {:ok, source}
      true -> {:error, :unsupported_source}
    end
  end

  defp normalize_source(_source), do: {:error, :missing_source}

  defp normalize_source_store_id(source_store_id) when is_binary(source_store_id) do
    source_store_id = String.trim(source_store_id)

    if source_store_id == "" do
      {:error, :missing_source_store_id}
    else
      {:ok, source_store_id}
    end
  end

  defp normalize_source_store_id(_source_store_id), do: {:error, :missing_source_store_id}

  defp redact_credential_result({:ok, %ConnectionSetting{} = setting}),
    do: {:ok, ConnectionSetting.redact_credential(setting)}

  defp redact_credential_result(result), do: result

  defp ensure_setting_active(%ConnectionSetting{status: "active"}), do: :ok
  defp ensure_setting_active(%ConnectionSetting{}), do: {:error, :connection_inactive}

  defp timeout_value(%ConnectionSetting{} = setting, opts, key, default) do
    value =
      Keyword.get(opts, key) ||
        Map.get(setting.settings || %{}, to_string(key)) ||
        Map.get(setting.settings || %{}, key) ||
        default

    normalize_timeout(value, default)
  end

  defp normalize_timeout(value, _default) when is_integer(value), do: value

  defp normalize_timeout(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> default
    end
  end

  defp normalize_timeout(_value, default), do: default

  defp filter_connection_settings(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [setting], setting.status == ^status)
      {:provider, provider}, query -> where(query, [setting], setting.provider == ^provider)
      {_key, _value}, query -> query
    end)
  end

  defp provider do
    Application.get_env(:agentic_assistant_platform_ve, :ecommerce_provider, HttpClient)
  end
end
