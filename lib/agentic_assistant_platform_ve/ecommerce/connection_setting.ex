defmodule AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @statuses ~w(active disabled error)
  @auth_strategies ~w(bearer)
  @providers ~w(custom spree_store_ve)
  @credential_sources ~w(none encrypted runtime_env_var)
  @credential_statuses ~w(missing configured)

  @derive_inspect_for_redacted_fields false
  schema "ecommerce_connection_settings" do
    field :name, :string
    field :provider, :string, default: "custom"
    field :source_store_id, :string
    field :base_url, :string
    field :status, :string, default: "active"
    field :auth_strategy, :string, default: "bearer"
    field :credential_hint, :string
    field :encrypted_credential, AgenticAssistantPlatformVe.Encrypted.Binary, redact: true
    field :credential_source, :string, default: "none"
    field :credential_status, :string, default: "missing"
    field :credential_last_rotated_at, :utc_datetime
    field :settings, :map, default: %{}
    field :metadata, :map, default: %{}
    field :last_checked_at, :utc_datetime
    field :raw_credential, :string, virtual: true, redact: true

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def auth_strategies, do: @auth_strategies
  def providers, do: @providers
  def credential_sources, do: @credential_sources
  def credential_statuses, do: @credential_statuses

  def create_changeset(connection_setting, attrs) do
    attrs = normalize_credential_aliases(attrs)

    connection_setting
    |> cast(attrs, [
      :name,
      :provider,
      :source_store_id,
      :base_url,
      :status,
      :auth_strategy,
      :credential_hint,
      :settings,
      :metadata,
      :last_checked_at,
      :raw_credential
    ])
    |> normalize_raw_credential()
    |> normalize_base_url()
    |> validate_common()
    |> put_credential_from_raw()
    |> put_runtime_env_fallback_state()
    |> validate_credential_configured()
  end

  def update_changeset(connection_setting, attrs) do
    attrs = normalize_credential_aliases(attrs)

    connection_setting
    |> cast(attrs, [
      :name,
      :provider,
      :source_store_id,
      :base_url,
      :status,
      :auth_strategy,
      :credential_hint,
      :settings,
      :metadata,
      :last_checked_at,
      :raw_credential
    ])
    |> normalize_raw_credential()
    |> normalize_base_url()
    |> validate_common()
    |> put_credential_from_raw()
    |> put_runtime_env_fallback_state()
    |> validate_credential_configured()
  end

  def lifecycle_changeset(connection_setting, attrs) do
    connection_setting
    |> cast(attrs, [:status, :last_checked_at, :metadata])
    |> validate_inclusion(:status, @statuses)
    |> check_constraint(:status, name: :ecommerce_connection_settings_status_check)
  end

  def credential_configured?(%__MODULE__{} = setting) do
    present?(setting.encrypted_credential) or runtime_env_var(setting) != nil
  end

  def runtime_env_var(%__MODULE__{} = setting) do
    case get_in(setting.settings || %{}, ["runtime_env_var"]) do
      value when is_binary(value) ->
        value = String.trim(value)
        if value == "", do: nil, else: value

      _other ->
        nil
    end
  end

  def redact_credential_changes(%Ecto.Changeset{} = changeset) do
    changeset
    |> Map.update!(:changes, &Map.drop(&1, [:raw_credential, :encrypted_credential]))
    |> put_change(:raw_credential, nil)
  end

  def redact_credential(%__MODULE__{} = setting) do
    %{setting | encrypted_credential: nil, raw_credential: nil}
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:tenant_id, :name, :provider, :base_url, :status, :auth_strategy])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_length(:source_store_id, max: 255)
    |> validate_length(:base_url, max: 2_048)
    |> validate_length(:credential_hint, max: 160)
    |> validate_length(:raw_credential, min: 24, max: 4_096)
    |> validate_inclusion(:provider, @providers)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:auth_strategy, @auth_strategies)
    |> validate_inclusion(:credential_source, @credential_sources)
    |> validate_inclusion(:credential_status, @credential_statuses)
    |> normalize_source_store_id()
    |> validate_base_url()
    |> validate_metadata_map(:settings)
    |> validate_metadata_map(:metadata)
    |> validate_no_sensitive_keys(:settings)
    |> validate_no_sensitive_keys(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(:name, name: :ecommerce_connection_settings_active_name_index)
    |> unique_constraint(:source_store_id,
      name: :ecommerce_connection_settings_active_source_store_index
    )
    |> check_constraint(:status, name: :ecommerce_connection_settings_status_check)
    |> check_constraint(:auth_strategy, name: :ecommerce_connection_settings_auth_strategy_check)
    |> check_constraint(:credential_source,
      name: :ecommerce_connection_settings_credential_source_check
    )
    |> check_constraint(:credential_status,
      name: :ecommerce_connection_settings_credential_status_check
    )
  end

  defp normalize_credential_aliases(attrs) when is_map(attrs) do
    raw_credential =
      Map.get(attrs, "raw_credential") ||
        Map.get(attrs, :raw_credential) ||
        Map.get(attrs, "bearer_token") ||
        Map.get(attrs, :bearer_token)

    if is_nil(raw_credential) do
      attrs
    else
      key =
        if Enum.any?(Map.keys(attrs), &is_binary/1), do: "raw_credential", else: :raw_credential

      Map.put(attrs, key, raw_credential)
    end
  end

  defp normalize_credential_aliases(attrs), do: attrs

  defp normalize_raw_credential(changeset) do
    changeset =
      update_change(changeset, :raw_credential, fn
        raw_credential when is_binary(raw_credential) ->
          raw_credential
          |> String.trim()
          |> empty_to_nil()

        value ->
          value
      end)

    changeset
  end

  defp put_credential_from_raw(changeset) do
    case get_change(changeset, :raw_credential) do
      raw_credential when is_binary(raw_credential) and raw_credential != "" ->
        changeset
        |> put_change(:encrypted_credential, raw_credential)
        |> put_change(:credential_source, "encrypted")
        |> put_change(:credential_status, "configured")
        |> put_change(:credential_last_rotated_at, DateTime.utc_now(:second))

      _other ->
        changeset
    end
  end

  defp put_runtime_env_fallback_state(changeset) do
    cond do
      get_change(changeset, :encrypted_credential) ->
        changeset

      runtime_env_var_from_changeset(changeset) != nil ->
        changeset
        |> put_change(:credential_source, "runtime_env_var")
        |> put_change(:credential_status, "configured")

      get_field(changeset, :encrypted_credential) != nil ->
        changeset
        |> put_change(:credential_source, "encrypted")
        |> put_change(:credential_status, "configured")

      true ->
        changeset
        |> put_change(:credential_source, "none")
        |> put_change(:credential_status, "missing")
    end
  end

  defp validate_credential_configured(changeset) do
    if get_field(changeset, :status) == "active" and
         not credential_configured_in_changeset?(changeset) do
      add_error(changeset, :raw_credential, "is required for active e-commerce connections")
    else
      changeset
    end
  end

  defp credential_configured_in_changeset?(changeset) do
    present?(get_field(changeset, :encrypted_credential)) or
      runtime_env_var_from_changeset(changeset) != nil
  end

  defp runtime_env_var_from_changeset(changeset) do
    case get_field(changeset, :settings) do
      settings when is_map(settings) ->
        case Map.get(settings, "runtime_env_var") || Map.get(settings, :runtime_env_var) do
          value when is_binary(value) ->
            value = String.trim(value)
            if value == "", do: nil, else: value

          _other ->
            nil
        end

      _other ->
        nil
    end
  end

  defp normalize_base_url(changeset) do
    update_change(changeset, :base_url, fn
      base_url when is_binary(base_url) ->
        base_url
        |> String.trim()
        |> String.trim_trailing("/")

      value ->
        value
    end)
  end

  defp normalize_source_store_id(changeset) do
    update_change(changeset, :source_store_id, fn
      source_store_id when is_binary(source_store_id) ->
        source_store_id
        |> String.trim()
        |> empty_to_nil()

      value ->
        value
    end)
  end

  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value

  defp validate_base_url(changeset) do
    validate_change(changeset, :base_url, fn :base_url, base_url ->
      uri = URI.parse(base_url || "")

      if uri.scheme in ~w(http https) and is_binary(uri.host) and uri.host != "" do
        []
      else
        [base_url: "must be an absolute http or https URL"]
      end
    end)
  end

  defp validate_metadata_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end

  defp validate_no_sensitive_keys(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if contains_sensitive_key?(value) do
        [{field, "must not contain raw credentials or secrets"}]
      else
        []
      end
    end)
  end

  defp contains_sensitive_key?(%{} = value) do
    Enum.any?(value, fn {key, nested_value} ->
      sensitive_key?(key) or contains_sensitive_key?(nested_value)
    end)
  end

  defp contains_sensitive_key?(value) when is_list(value),
    do: Enum.any?(value, &contains_sensitive_key?/1)

  defp contains_sensitive_key?(_value), do: false

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp sensitive_key?(key) do
    key
    |> to_string()
    |> String.downcase()
    |> then(&Regex.match?(~r/(token|secret|password|api[_-]?key|credential)/, &1))
  end
end

defimpl Inspect, for: AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting do
  import Inspect.Algebra

  def inspect(setting, opts) do
    concat([
      "#AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting<",
      to_doc(
        [
          id: setting.id,
          tenant_id: setting.tenant_id,
          name: setting.name,
          provider: setting.provider,
          source_store_id: setting.source_store_id,
          base_url: setting.base_url,
          status: setting.status,
          auth_strategy: setting.auth_strategy,
          credential_hint: setting.credential_hint,
          encrypted_credential: "[REDACTED]",
          credential_source: setting.credential_source,
          credential_status: setting.credential_status,
          credential_last_rotated_at: setting.credential_last_rotated_at,
          settings: "[REDACTED]",
          metadata: "[REDACTED]"
        ],
        opts
      ),
      ">"
    ])
  end
end
