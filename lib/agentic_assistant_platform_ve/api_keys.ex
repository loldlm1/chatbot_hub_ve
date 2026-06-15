defmodule AgenticAssistantPlatformVe.ApiKeys do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.ApiKeys.TokenCrypto
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.TenantOrigin
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings, as: WidgetSettings

  @key_collision_attempts 3
  @widget_scopes ["widget:chat"]

  def list_keys(%Scope{} = scope, opts \\ []) do
    ApiKey
    |> where([key], key.tenant_id == ^scope.tenant_id)
    |> filter_keys(opts)
    |> order_by([key], asc: key.name)
    |> Repo.all()
  end

  def get_key(%Scope{} = scope, id) do
    Repo.get_by(ApiKey, id: id, tenant_id: scope.tenant_id)
  end

  def create_key(%Scope{} = scope, token_type, attrs \\ %{}) do
    with {:ok, token_type} <- TokenCrypto.normalize_token_type(token_type) do
      attrs = attrs_with_default_scopes(attrs, token_type)
      do_create_key(scope.tenant_id, token_type, attrs, @key_collision_attempts)
    end
  end

  def verify_token(raw_token, expected_type, required_scopes \\ []) do
    with {:ok, expected_type} <- TokenCrypto.normalize_token_type(expected_type),
         {:ok, parsed_type} <- TokenCrypto.parse_token_type(raw_token),
         :ok <- ensure_token_type(parsed_type, expected_type),
         token_digest <- TokenCrypto.digest_token(raw_token),
         {:ok, api_key} <- fetch_key_by_digest(token_digest),
         :ok <- compare_digest(api_key, token_digest),
         :ok <- ensure_key_usable(api_key),
         :ok <- ensure_scopes(api_key, required_scopes),
         {:ok, scope} <- scope_for_key(api_key),
         {:ok, updated_key} <- touch_last_used(api_key) do
      {:ok, %{api_key: updated_key, scope: scope}}
    end
  end

  def verify_widget_token(tenant_public_id, raw_token, origin, required_scopes \\ ["widget:chat"]) do
    with {:ok, expected_scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         {:ok, expected_scope} <- Tenants.ensure_active_scope(expected_scope),
         :ok <- ensure_origin_allowed(expected_scope, origin),
         {:ok, %{api_key: api_key, scope: token_scope}} <-
           verify_token(raw_token, "widget", required_scopes),
         :ok <- ensure_same_tenant(expected_scope, token_scope) do
      {:ok, %{api_key: api_key, scope: token_scope}}
    end
  end

  def diagnose_widget_token(
        tenant_public_id,
        raw_token,
        origin,
        required_scopes \\ @widget_scopes
      ) do
    required_scopes =
      required_scopes
      |> List.wrap()
      |> Enum.map(&to_string/1)

    {tenant_check, expected_scope} = diagnose_tenant(tenant_public_id)
    origin_check = diagnose_origin(expected_scope, origin)
    widget_settings_check = diagnose_widget_settings(expected_scope)
    {format_check, parsed_type} = diagnose_token_format(raw_token)
    {lookup_check, api_key} = diagnose_token_lookup(raw_token, format_check.status)
    type_check = diagnose_token_type(parsed_type, api_key, lookup_check.status)
    usability_check = diagnose_token_usability(api_key, lookup_check.status)
    scope_check = diagnose_token_scopes(api_key, lookup_check.status, required_scopes)
    tenant_match_check = diagnose_token_tenant(expected_scope, api_key, lookup_check.status)

    checks = [
      tenant_check,
      origin_check,
      widget_settings_check,
      format_check,
      lookup_check,
      type_check,
      usability_check,
      scope_check,
      tenant_match_check
    ]

    valid? = Enum.all?(checks, &(&1.status == "ok"))
    reason = checks |> Enum.find(&(&1.status == "error")) |> check_reason(valid?)

    %{
      valid?: valid?,
      status: if(valid?, do: "valid", else: "invalid"),
      reason: reason,
      tenant_public_id: tenant_public_id,
      normalized_origin: normalized_origin(origin),
      token_prefix: token_prefix(api_key, raw_token),
      token_type: token_type(api_key, parsed_type),
      checks: checks
    }
  end

  def revoke_key(%Scope{} = scope, id) do
    case get_key(scope, id) do
      %ApiKey{} = api_key ->
        api_key
        |> ApiKey.lifecycle_changeset(%{status: "revoked", revoked_at: utc_now()})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def rotate_key(%Scope{} = scope, id, attrs \\ %{}) do
    case get_key(scope, id) do
      %ApiKey{} = api_key -> rotate_existing_key(api_key, attrs)
      nil -> {:error, :not_found}
    end
  end

  def default_scopes(token_type) do
    with {:ok, token_type} <- TokenCrypto.normalize_token_type(token_type) do
      {:ok, ApiKey.allowed_scopes(token_type)}
    end
  end

  defp rotate_existing_key(%ApiKey{} = api_key, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> Map.put_new(:name, api_key.name <> " replacement")
      |> Map.put_new(:scopes, api_key.scopes)
      |> Map.put_new(:expires_at, api_key.expires_at)
      |> Map.put_new(:metadata, api_key.metadata || %{})

    with {:ok, token_data} <- TokenCrypto.generate_token(api_key.token_type) do
      replacement_changeset =
        %ApiKey{
          tenant_id: api_key.tenant_id,
          token_type: api_key.token_type,
          token_prefix: token_data.token_prefix,
          token_digest: token_data.token_digest,
          status: "active"
        }
        |> ApiKey.create_changeset(attrs)

      Repo.transaction(fn ->
        with {:ok, replacement} <- Repo.insert(replacement_changeset),
             {:ok, rotated_key} <-
               api_key
               |> ApiKey.lifecycle_changeset(%{
                 rotated_at: utc_now(),
                 replaced_by_id: replacement.id
               })
               |> Repo.update() do
          %{replacement: replacement, rotated_key: rotated_key}
        else
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
      |> case do
        {:ok, %{replacement: replacement, rotated_key: rotated_key}} ->
          {:ok,
           %{api_key: replacement, raw_token: token_data.raw_token, replaced_key: rotated_key}}

        {:error, value} ->
          {:error, value}
      end
    end
  end

  defp do_create_key(_tenant_id, _token_type, _attrs, 0), do: {:error, :token_collision}

  defp do_create_key(tenant_id, token_type, attrs, attempts) do
    with {:ok, token_data} <- TokenCrypto.generate_token(token_type) do
      %ApiKey{
        tenant_id: tenant_id,
        token_type: token_type,
        token_prefix: token_data.token_prefix,
        token_digest: token_data.token_digest,
        status: "active"
      }
      |> ApiKey.create_changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, api_key} ->
          {:ok, %{api_key: api_key, raw_token: token_data.raw_token}}

        {:error, changeset} = error ->
          if token_collision?(changeset) and attempts > 1 do
            do_create_key(tenant_id, token_type, attrs, attempts - 1)
          else
            error
          end
      end
    end
  end

  defp attrs_with_default_scopes(attrs, token_type) do
    attrs = Map.new(attrs)

    if Map.has_key?(attrs, :scopes) or Map.has_key?(attrs, "scopes") do
      attrs
    else
      Map.put(attrs, :scopes, ApiKey.allowed_scopes(token_type))
    end
  end

  defp fetch_key_by_digest(token_digest) do
    case Repo.get_by(ApiKey, token_digest: token_digest) do
      %ApiKey{} = api_key -> {:ok, Repo.preload(api_key, :tenant)}
      nil -> {:error, :invalid_token}
    end
  end

  defp diagnose_tenant(tenant_public_id) do
    case Tenants.fetch_scope_by_public_id(tenant_public_id) do
      {:ok, scope} ->
        case Tenants.ensure_active_scope(scope) do
          {:ok, scope} ->
            {diagnostic_check("tenant", "Tenant public id", "ok", "Tenant is active."), scope}

          {:error, :tenant_inactive} ->
            {diagnostic_check("tenant", "Tenant public id", "error", "Tenant is disabled."),
             scope}
        end

      {:error, :not_found} ->
        {diagnostic_check("tenant", "Tenant public id", "error", "Tenant was not found."), nil}
    end
  end

  defp diagnose_origin(%Scope{} = scope, origin) do
    case TenantOrigin.normalize_origin(origin) do
      {:ok, normalized} ->
        if Tenants.origin_allowed?(scope, normalized) do
          diagnostic_check("origin", "Storefront origin", "ok", "Origin is allowed.")
        else
          diagnostic_check(
            "origin",
            "Storefront origin",
            "error",
            "Origin is not active for this tenant."
          )
        end

      :error ->
        diagnostic_check(
          "origin",
          "Storefront origin",
          "error",
          "Origin must be an http or https origin without a path."
        )
    end
  end

  defp diagnose_origin(nil, _origin) do
    diagnostic_check("origin", "Storefront origin", "skipped", "Tenant must be valid first.")
  end

  defp diagnose_widget_settings(%Scope{} = scope) do
    case Widget.get_settings(scope) do
      %WidgetSettings{enabled: true} ->
        diagnostic_check("widget_settings", "Widget settings", "ok", "Widget is enabled.")

      %WidgetSettings{enabled: false} ->
        diagnostic_check(
          "widget_settings",
          "Widget settings",
          "error",
          "Widget is disabled for this tenant."
        )

      nil ->
        diagnostic_check(
          "widget_settings",
          "Widget settings",
          "ok",
          "Widget settings use enabled defaults."
        )
    end
  end

  defp diagnose_widget_settings(nil) do
    diagnostic_check(
      "widget_settings",
      "Widget settings",
      "skipped",
      "Tenant must be valid first."
    )
  end

  defp diagnose_token_format(raw_token) do
    case TokenCrypto.parse_token_type(raw_token) do
      {:ok, token_type} ->
        {diagnostic_check("token_format", "Token format", "ok", "Token prefix is recognized."),
         token_type}

      {:error, :invalid_token} ->
        {diagnostic_check(
           "token_format",
           "Token format",
           "error",
           "Token must use a known Agentic Assistant Platform prefix."
         ), nil}
    end
  end

  defp diagnose_token_lookup(raw_token, "ok") do
    raw_token
    |> TokenCrypto.digest_token()
    |> fetch_key_by_digest()
    |> case do
      {:ok, %ApiKey{} = api_key} ->
        {diagnostic_check("token_lookup", "Token lookup", "ok", "Token digest exists."), api_key}

      {:error, :invalid_token} ->
        {diagnostic_check(
           "token_lookup",
           "Token lookup",
           "error",
           "Token digest was not found."
         ), nil}
    end
  end

  defp diagnose_token_lookup(_raw_token, _status) do
    {diagnostic_check(
       "token_lookup",
       "Token lookup",
       "skipped",
       "Token format must be valid first."
     ), nil}
  end

  defp diagnose_token_type(_parsed_type, %ApiKey{token_type: "widget"}, "ok") do
    diagnostic_check("token_type", "Token type", "ok", "Token is a widget token.")
  end

  defp diagnose_token_type(_parsed_type, %ApiKey{}, "ok") do
    diagnostic_check("token_type", "Token type", "error", "Token is not a widget token.")
  end

  defp diagnose_token_type("widget", _api_key, _status) do
    diagnostic_check("token_type", "Token type", "skipped", "Token lookup must succeed first.")
  end

  defp diagnose_token_type(_parsed_type, _api_key, _status) do
    diagnostic_check("token_type", "Token type", "error", "Token is not a widget token.")
  end

  defp diagnose_token_usability(%ApiKey{} = api_key, "ok") do
    case ensure_key_usable(api_key) do
      :ok ->
        diagnostic_check("token_status", "Token status", "ok", "Token is active.")

      {:error, :revoked} ->
        diagnostic_check("token_status", "Token status", "error", "Token is revoked.")

      {:error, :expired} ->
        diagnostic_check("token_status", "Token status", "error", "Token is expired.")

      {:error, _reason} ->
        diagnostic_check("token_status", "Token status", "error", "Token is not usable.")
    end
  end

  defp diagnose_token_usability(_api_key, _status) do
    diagnostic_check(
      "token_status",
      "Token status",
      "skipped",
      "Token lookup must succeed first."
    )
  end

  defp diagnose_token_scopes(%ApiKey{} = api_key, "ok", required_scopes) do
    case ensure_scopes(api_key, required_scopes) do
      :ok ->
        diagnostic_check(
          "token_scopes",
          "Token scopes",
          "ok",
          "Required widget scopes are present."
        )

      {:error, :insufficient_scope} ->
        diagnostic_check(
          "token_scopes",
          "Token scopes",
          "error",
          "Token is missing required widget scopes."
        )
    end
  end

  defp diagnose_token_scopes(_api_key, _status, _required_scopes) do
    diagnostic_check(
      "token_scopes",
      "Token scopes",
      "skipped",
      "Token lookup must succeed first."
    )
  end

  defp diagnose_token_tenant(%Scope{} = expected_scope, %ApiKey{} = api_key, "ok") do
    case scope_for_key(api_key) do
      {:ok, token_scope} ->
        if expected_scope.tenant_id == token_scope.tenant_id do
          diagnostic_check("tenant_match", "Token tenant", "ok", "Token belongs to this tenant.")
        else
          diagnostic_check(
            "tenant_match",
            "Token tenant",
            "error",
            "Token belongs to a different tenant."
          )
        end

      {:error, :tenant_inactive} ->
        diagnostic_check("tenant_match", "Token tenant", "error", "Token tenant is disabled.")
    end
  end

  defp diagnose_token_tenant(nil, _api_key, _status) do
    diagnostic_check("tenant_match", "Token tenant", "skipped", "Tenant must be valid first.")
  end

  defp diagnose_token_tenant(_expected_scope, _api_key, _status) do
    diagnostic_check(
      "tenant_match",
      "Token tenant",
      "skipped",
      "Token lookup must succeed first."
    )
  end

  defp diagnostic_check(key, label, status, detail) do
    %{key: key, label: label, status: status, detail: detail}
  end

  defp check_reason(nil, true), do: nil
  defp check_reason(%{key: key}, _valid?), do: key

  defp normalized_origin(origin) do
    case TenantOrigin.normalize_origin(origin) do
      {:ok, normalized} -> normalized
      :error -> nil
    end
  end

  defp token_prefix(%ApiKey{token_prefix: token_prefix}, _raw_token), do: token_prefix
  defp token_prefix(_api_key, _raw_token), do: nil

  defp token_type(%ApiKey{token_type: token_type}, _parsed_type), do: token_type
  defp token_type(_api_key, parsed_type), do: parsed_type

  defp compare_digest(%ApiKey{} = api_key, token_digest) do
    if TokenCrypto.secure_compare(api_key.token_digest, token_digest) do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp ensure_token_type(type, type), do: :ok
  defp ensure_token_type(_parsed_type, _expected_type), do: {:error, :wrong_type}

  defp ensure_key_usable(%ApiKey{status: "revoked"}), do: {:error, :revoked}

  defp ensure_key_usable(%ApiKey{expires_at: %DateTime{} = expires_at}) do
    if DateTime.compare(expires_at, utc_now()) == :gt do
      :ok
    else
      {:error, :expired}
    end
  end

  defp ensure_key_usable(%ApiKey{status: "active"}), do: :ok
  defp ensure_key_usable(_api_key), do: {:error, :invalid_token}

  defp ensure_scopes(%ApiKey{} = api_key, required_scopes) do
    required_scopes =
      required_scopes
      |> List.wrap()
      |> Enum.map(&to_string/1)

    if MapSet.subset?(MapSet.new(required_scopes), MapSet.new(api_key.scopes)) do
      :ok
    else
      {:error, :insufficient_scope}
    end
  end

  defp scope_for_key(%ApiKey{tenant: tenant}) do
    tenant
    |> Tenants.scope_for_tenant()
    |> Tenants.ensure_active_scope()
  end

  defp ensure_origin_allowed(_scope, origin) when origin in [nil, ""],
    do: {:error, :origin_not_allowed}

  defp ensure_origin_allowed(%Scope{} = scope, origin) do
    if Tenants.origin_allowed?(scope, origin) do
      :ok
    else
      {:error, :origin_not_allowed}
    end
  end

  defp ensure_same_tenant(%Scope{} = expected_scope, %Scope{} = token_scope) do
    if expected_scope.tenant_id == token_scope.tenant_id do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp touch_last_used(%ApiKey{} = api_key) do
    api_key
    |> ApiKey.lifecycle_changeset(%{last_used_at: utc_now()})
    |> Repo.update()
  end

  defp filter_keys(query, opts) do
    Enum.reduce(opts, query, fn
      {:token_type, token_type}, query -> where(query, [key], key.token_type == ^token_type)
      {:status, status}, query -> where(query, [key], key.status == ^status)
      {_key, _value}, query -> query
    end)
  end

  defp token_collision?(changeset), do: Keyword.has_key?(changeset.errors, :token_digest)

  defp utc_now, do: DateTime.utc_now(:second)
end
