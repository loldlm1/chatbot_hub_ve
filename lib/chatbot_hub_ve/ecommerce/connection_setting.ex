defmodule ChatbotHubVe.Ecommerce.ConnectionSetting do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.Tenants.Tenant

  @statuses ~w(active disabled error)
  @auth_strategies ~w(bearer)
  @providers ~w(custom spree_store_ve)

  schema "ecommerce_connection_settings" do
    field :name, :string
    field :provider, :string, default: "custom"
    field :base_url, :string
    field :status, :string, default: "active"
    field :auth_strategy, :string, default: "bearer"
    field :credential_hint, :string
    field :settings, :map, default: %{}
    field :metadata, :map, default: %{}
    field :last_checked_at, :utc_datetime

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses
  def auth_strategies, do: @auth_strategies
  def providers, do: @providers

  def create_changeset(connection_setting, attrs) do
    connection_setting
    |> cast(attrs, [
      :name,
      :provider,
      :base_url,
      :status,
      :auth_strategy,
      :credential_hint,
      :settings,
      :metadata,
      :last_checked_at
    ])
    |> normalize_base_url()
    |> validate_common()
  end

  def update_changeset(connection_setting, attrs) do
    connection_setting
    |> cast(attrs, [
      :name,
      :provider,
      :base_url,
      :status,
      :auth_strategy,
      :credential_hint,
      :settings,
      :metadata,
      :last_checked_at
    ])
    |> normalize_base_url()
    |> validate_common()
  end

  def lifecycle_changeset(connection_setting, attrs) do
    connection_setting
    |> cast(attrs, [:status, :last_checked_at, :metadata])
    |> validate_inclusion(:status, @statuses)
    |> check_constraint(:status, name: :ecommerce_connection_settings_status_check)
  end

  defp validate_common(changeset) do
    changeset
    |> validate_required([:tenant_id, :name, :provider, :base_url, :status, :auth_strategy])
    |> validate_length(:name, min: 2, max: 160)
    |> validate_length(:base_url, max: 2_048)
    |> validate_length(:credential_hint, max: 160)
    |> validate_inclusion(:provider, @providers)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:auth_strategy, @auth_strategies)
    |> validate_base_url()
    |> validate_metadata_map(:settings)
    |> validate_metadata_map(:metadata)
    |> validate_no_sensitive_keys(:settings)
    |> validate_no_sensitive_keys(:metadata)
    |> foreign_key_constraint(:tenant_id)
    |> unique_constraint(:name, name: :ecommerce_connection_settings_active_name_index)
    |> check_constraint(:status, name: :ecommerce_connection_settings_status_check)
    |> check_constraint(:auth_strategy, name: :ecommerce_connection_settings_auth_strategy_check)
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

  defp sensitive_key?(key) do
    key
    |> to_string()
    |> String.downcase()
    |> then(&Regex.match?(~r/(token|secret|password|api[_-]?key|credential)/, &1))
  end
end

defimpl Inspect, for: ChatbotHubVe.Ecommerce.ConnectionSetting do
  import Inspect.Algebra

  def inspect(setting, opts) do
    concat([
      "#ChatbotHubVe.Ecommerce.ConnectionSetting<",
      to_doc(
        [
          id: setting.id,
          tenant_id: setting.tenant_id,
          name: setting.name,
          provider: setting.provider,
          base_url: setting.base_url,
          status: setting.status,
          auth_strategy: setting.auth_strategy,
          credential_hint: setting.credential_hint,
          settings: "[REDACTED]",
          metadata: "[REDACTED]"
        ],
        opts
      ),
      ">"
    ])
  end
end
