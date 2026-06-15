defmodule AgenticAssistantPlatformVe.OrganizationWidget do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys.TokenCrypto
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.Organizations.WidgetKey
  alias AgenticAssistantPlatformVe.Organizations.WidgetSettings
  alias AgenticAssistantPlatformVe.Repo

  @key_collision_attempts 3
  @raw_token_prefix "aap_org_wgt"
  @token_bytes 32
  @widget_scopes ["organization_widget:chat"]

  def default_scopes, do: @widget_scopes

  def get_settings(%Organization{} = organization) do
    Repo.get_by(WidgetSettings, organization_id: organization.id)
  end

  def get_or_create_settings(%Organization{} = organization) do
    case get_settings(organization) do
      %WidgetSettings{} = settings -> {:ok, Repo.preload(settings, :assistant)}
      nil -> create_default_settings(organization)
    end
  end

  def change_settings(%WidgetSettings{} = settings, attrs \\ %{}) do
    WidgetSettings.changeset(settings, attrs)
  end

  def update_settings(%Organization{} = organization, %WidgetSettings{} = settings, attrs) do
    with :ok <- ensure_settings_organization(organization, settings),
         {:ok, attrs} <- normalize_settings_attrs(organization, attrs) do
      settings
      |> WidgetSettings.changeset(attrs)
      |> Repo.update()
      |> case do
        {:ok, settings} -> {:ok, Repo.preload(settings, :assistant)}
        error -> error
      end
    end
  end

  def update_settings(%Organization{} = organization, attrs) do
    with {:ok, %WidgetSettings{} = settings} <- get_or_create_settings(organization) do
      update_settings(organization, settings, attrs)
    end
  end

  def public_config(%Organization{} = organization) do
    with {:ok, %WidgetSettings{} = settings} <- get_or_create_settings(organization) do
      {:ok, public_config(settings)}
    end
  end

  def public_config(%WidgetSettings{} = settings) do
    settings = Repo.preload(settings, :assistant)

    %{
      enabled: settings.enabled,
      position: settings.position,
      primary_color: settings.primary_color,
      launcher_label: settings.launcher_label,
      welcome_message: settings.welcome_message,
      input_placeholder: settings.input_placeholder,
      suggested_prompts: settings.suggested_prompts || [],
      locale: settings.locale,
      tone: settings.tone,
      avatar_url: settings.avatar_url,
      assistant_public_id: settings.assistant && settings.assistant.public_id,
      assistant_role: settings.assistant && settings.assistant.role
    }
  end

  def list_keys(%Organization{} = organization, opts \\ []) do
    WidgetKey
    |> where([key], key.organization_id == ^organization.id)
    |> filter_keys(opts)
    |> order_by([key], asc: key.name, asc: key.id)
    |> preload(:assistant)
    |> Repo.all()
  end

  def get_key(%Organization{} = organization, id) do
    Repo.get_by(WidgetKey, id: id, organization_id: organization.id)
  end

  def create_key(%Organization{} = organization, attrs \\ %{}) do
    with {:ok, organization} <- ensure_active_organization(organization),
         {:ok, %WidgetSettings{} = settings} <- get_or_create_settings(organization),
         {:ok, %Assistant{} = assistant} <- active_settings_assistant(organization, settings) do
      attrs = attrs_with_default_scopes(attrs)
      do_create_key(organization.id, assistant.id, attrs, @key_collision_attempts)
    end
  end

  def revoke_key(%Organization{} = organization, id) do
    case get_key(organization, id) do
      %WidgetKey{} = widget_key ->
        widget_key
        |> WidgetKey.lifecycle_changeset(%{status: "revoked", revoked_at: utc_now()})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def rotate_key(%Organization{} = organization, id, attrs \\ %{}) do
    case get_key(organization, id) do
      %WidgetKey{} = widget_key -> rotate_existing_key(organization, widget_key, attrs)
      nil -> {:error, :not_found}
    end
  end

  def verify_token(
        organization_public_id,
        raw_token,
        origin,
        required_scopes \\ @widget_scopes
      ) do
    with {:ok, organization} <- fetch_active_organization_by_public_id(organization_public_id),
         :ok <- ensure_origin_allowed(organization, origin),
         {:ok, settings} <- enabled_settings(organization),
         {:ok, assistant} <- active_settings_assistant(organization, settings),
         {:ok, token_digest} <- org_token_digest(raw_token),
         {:ok, widget_key} <- fetch_key_by_digest(token_digest),
         :ok <- compare_digest(widget_key, token_digest),
         :ok <- ensure_same_organization(organization, widget_key),
         :ok <- ensure_key_matches_assistant(widget_key, assistant),
         :ok <- ensure_key_usable(widget_key),
         :ok <- ensure_scopes(widget_key, required_scopes),
         {:ok, runtime_scope} <- RuntimeScope.from_organization_assistant(assistant),
         {:ok, updated_key} <- touch_last_used(widget_key) do
      {:ok,
       %{
         widget_key: updated_key,
         runtime_scope: runtime_scope,
         organization: organization,
         settings: settings
       }}
    end
  end

  def diagnose_install(%Organization{} = organization, attrs \\ %{}) do
    attrs = Map.new(attrs || %{})
    organization_public_id = string_param(attrs, :organization_public_id)
    origin = string_param(attrs, :origin)
    raw_token = string_param(attrs, :token)
    token_digest = diagnostic_token_digest(raw_token)
    widget_key = diagnostic_widget_key(token_digest)
    settings = get_settings(organization)
    assistant = diagnostic_assistant(settings)

    checks = [
      organization_public_id_check(organization, organization_public_id),
      origin_check(organization, origin),
      token_format_check(raw_token, token_digest),
      token_lookup_check(organization, widget_key),
      token_status_check(widget_key),
      token_scope_check(widget_key),
      widget_settings_check(settings),
      assistant_status_check(organization, assistant)
    ]

    %{
      status: diagnostic_status(checks),
      organization_public_id: organization.public_id,
      origin: origin,
      checks: checks
    }
  end

  defp create_default_settings(%Organization{} = organization) do
    with {:ok, organization} <- ensure_active_organization(organization),
         {:ok, assistant} <- Assistants.ensure_default_organization_assistant(organization) do
      %WidgetSettings{
        organization_id: organization.id,
        assistant_id: assistant.id
      }
      |> WidgetSettings.changeset(WidgetSettings.default_attrs())
      |> Repo.insert()
      |> case do
        {:ok, settings} ->
          {:ok, Repo.preload(settings, :assistant)}

        {:error, changeset} = error ->
          if organization_unique_error?(changeset) do
            case get_settings(organization) do
              %WidgetSettings{} = settings -> {:ok, Repo.preload(settings, :assistant)}
              nil -> error
            end
          else
            error
          end
      end
    end
  end

  defp normalize_settings_attrs(%Organization{} = organization, attrs) do
    attrs = Map.new(attrs || %{})

    assistant_id = attrs[:assistant_id] || attrs["assistant_id"]

    if assistant_id in [nil, ""] do
      {:ok, attrs}
    else
      with {:ok, assistant_id} <- parse_id(assistant_id),
           %Assistant{} = assistant <- Assistants.get_assistant(assistant_id),
           :ok <- ensure_assistant_belongs_to_organization(assistant, organization),
           :ok <- ensure_assistant_active(assistant) do
        {:ok, put_param(attrs, :assistant_id, assistant.id)}
      else
        nil -> {:error, :assistant_not_found}
        {:error, _reason} = error -> error
      end
    end
  end

  defp rotate_existing_key(%Organization{} = organization, %WidgetKey{} = widget_key, attrs) do
    attrs =
      attrs
      |> Map.new()
      |> put_new_param(:name, widget_key.name <> " replacement")
      |> put_new_param(:scopes, widget_key.scopes)
      |> put_new_param(:expires_at, widget_key.expires_at)
      |> put_new_param(:metadata, widget_key.metadata || %{})

    with {:ok, organization} <- ensure_active_organization(organization),
         {:ok, %WidgetSettings{} = settings} <- get_or_create_settings(organization),
         {:ok, %Assistant{} = assistant} <- active_settings_assistant(organization, settings),
         token_data <- generate_token() do
      replacement_changeset =
        %WidgetKey{
          organization_id: organization.id,
          assistant_id: assistant.id,
          token_prefix: token_data.token_prefix,
          token_digest: token_data.token_digest,
          status: "active"
        }
        |> WidgetKey.create_changeset(attrs)

      Repo.transaction(fn ->
        with {:ok, replacement} <- Repo.insert(replacement_changeset),
             {:ok, rotated_key} <-
               widget_key
               |> WidgetKey.lifecycle_changeset(%{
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
           %{widget_key: replacement, raw_token: token_data.raw_token, replaced_key: rotated_key}}

        {:error, value} ->
          {:error, value}
      end
    end
  end

  defp do_create_key(_organization_id, _assistant_id, _attrs, 0), do: {:error, :token_collision}

  defp do_create_key(organization_id, assistant_id, attrs, attempts) do
    token_data = generate_token()

    %WidgetKey{
      organization_id: organization_id,
      assistant_id: assistant_id,
      token_prefix: token_data.token_prefix,
      token_digest: token_data.token_digest,
      status: "active"
    }
    |> WidgetKey.create_changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, widget_key} ->
        {:ok, %{widget_key: widget_key, raw_token: token_data.raw_token}}

      {:error, changeset} = error ->
        if token_collision?(changeset) and attempts > 1 do
          do_create_key(organization_id, assistant_id, attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp attrs_with_default_scopes(attrs) do
    attrs = Map.new(attrs || %{})

    attrs =
      if Map.has_key?(attrs, :scopes) or Map.has_key?(attrs, "scopes") do
        attrs
      else
        put_param(attrs, :scopes, @widget_scopes)
      end

    put_new_param(attrs, :name, "Organization widget")
  end

  defp put_param(attrs, key, value) do
    if string_keyed?(attrs) do
      Map.put(attrs, Atom.to_string(key), value)
    else
      Map.put(attrs, key, value)
    end
  end

  defp put_new_param(attrs, key, value) do
    if string_keyed?(attrs) do
      Map.put_new(attrs, Atom.to_string(key), value)
    else
      Map.put_new(attrs, key, value)
    end
  end

  defp string_keyed?(attrs), do: Enum.any?(Map.keys(attrs), &is_binary/1)

  defp fetch_active_organization_by_public_id(public_id) when is_binary(public_id) do
    case Organizations.get_organization_by_public_id(public_id) do
      %Organization{} = organization -> ensure_active_organization(organization)
      nil -> {:error, :organization_not_found}
    end
  end

  defp fetch_active_organization_by_public_id(_public_id), do: {:error, :organization_not_found}

  defp ensure_active_organization(%Organization{status: "active"} = organization),
    do: {:ok, organization}

  defp ensure_active_organization(%Organization{}), do: {:error, :organization_inactive}

  defp ensure_origin_allowed(_organization, origin) when origin in [nil, ""],
    do: {:error, :origin_not_allowed}

  defp ensure_origin_allowed(%Organization{} = organization, origin) do
    if Organizations.origin_allowed?(organization, origin) do
      :ok
    else
      {:error, :origin_not_allowed}
    end
  end

  defp enabled_settings(%Organization{} = organization) do
    case get_settings(organization) do
      %WidgetSettings{enabled: true} = settings -> {:ok, Repo.preload(settings, :assistant)}
      %WidgetSettings{} -> {:error, :widget_disabled}
      nil -> {:error, :widget_disabled}
    end
  end

  defp active_settings_assistant(%Organization{} = organization, %WidgetSettings{} = settings) do
    settings = Repo.preload(settings, :assistant)

    with %Assistant{} = assistant <- settings.assistant,
         :ok <- ensure_assistant_belongs_to_organization(assistant, organization),
         :ok <- ensure_assistant_active(assistant) do
      {:ok, assistant}
    else
      %Ecto.Association.NotLoaded{} -> {:error, :assistant_not_found}
      nil -> {:error, :assistant_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_assistant_belongs_to_organization(
         %Assistant{scope_type: "organization", organization_id: organization_id},
         %Organization{id: organization_id}
       ),
       do: :ok

  defp ensure_assistant_belongs_to_organization(%Assistant{}, %Organization{}),
    do: {:error, :assistant_not_found}

  defp ensure_assistant_active(%Assistant{status: "active"}), do: :ok
  defp ensure_assistant_active(%Assistant{}), do: {:error, :assistant_inactive}

  defp fetch_key_by_digest(token_digest) do
    case Repo.get_by(WidgetKey, token_digest: token_digest) do
      %WidgetKey{} = widget_key -> {:ok, Repo.preload(widget_key, [:organization, :assistant])}
      nil -> {:error, :invalid_token}
    end
  end

  defp compare_digest(%WidgetKey{} = widget_key, token_digest) do
    if TokenCrypto.secure_compare(widget_key.token_digest, token_digest) do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp ensure_same_organization(%Organization{} = organization, %WidgetKey{} = widget_key) do
    if widget_key.organization_id == organization.id do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp ensure_key_matches_assistant(%WidgetKey{} = widget_key, %Assistant{} = assistant) do
    if widget_key.assistant_id == assistant.id do
      :ok
    else
      {:error, :invalid_token}
    end
  end

  defp ensure_key_usable(%WidgetKey{status: "revoked"}), do: {:error, :revoked}

  defp ensure_key_usable(%WidgetKey{expires_at: %DateTime{} = expires_at}) do
    if DateTime.compare(expires_at, utc_now()) == :gt do
      :ok
    else
      {:error, :expired}
    end
  end

  defp ensure_key_usable(%WidgetKey{status: "active"}), do: :ok
  defp ensure_key_usable(_widget_key), do: {:error, :invalid_token}

  defp ensure_scopes(%WidgetKey{} = widget_key, required_scopes) do
    required_scopes =
      required_scopes
      |> List.wrap()
      |> Enum.map(&to_string/1)

    if MapSet.subset?(MapSet.new(required_scopes), MapSet.new(widget_key.scopes)) do
      :ok
    else
      {:error, :insufficient_scope}
    end
  end

  defp touch_last_used(%WidgetKey{} = widget_key) do
    widget_key
    |> WidgetKey.lifecycle_changeset(%{last_used_at: utc_now()})
    |> Repo.update()
  end

  defp org_token_digest(raw_token) when is_binary(raw_token) do
    if String.starts_with?(raw_token, @raw_token_prefix <> "_") do
      {:ok, TokenCrypto.digest_token(raw_token)}
    else
      {:error, :invalid_token}
    end
  end

  defp org_token_digest(_raw_token), do: {:error, :invalid_token}

  defp diagnostic_token_digest(raw_token) when is_binary(raw_token) and raw_token != "" do
    case org_token_digest(raw_token) do
      {:ok, digest} -> digest
      {:error, _reason} -> nil
    end
  end

  defp diagnostic_token_digest(_raw_token), do: nil

  defp diagnostic_widget_key(nil), do: nil

  defp diagnostic_widget_key(token_digest) do
    WidgetKey
    |> Repo.get_by(token_digest: token_digest)
    |> case do
      %WidgetKey{} = widget_key -> Repo.preload(widget_key, [:organization, :assistant])
      nil -> nil
    end
  end

  defp diagnostic_assistant(nil), do: nil

  defp diagnostic_assistant(%WidgetSettings{} = settings) do
    settings = Repo.preload(settings, :assistant)
    settings.assistant
  end

  defp organization_public_id_check(%Organization{} = organization, public_id) do
    cond do
      public_id in [nil, ""] ->
        diagnostic_check(:organization_public_id, "Organization public ID", "error", "Missing")

      public_id == organization.public_id ->
        diagnostic_check(
          :organization_public_id,
          "Organization public ID",
          "ok",
          "Matches this organization"
        )

      true ->
        diagnostic_check(
          :organization_public_id,
          "Organization public ID",
          "error",
          "Does not match this organization"
        )
    end
  end

  defp origin_check(%Organization{} = organization, origin) do
    cond do
      origin in [nil, ""] ->
        diagnostic_check(:origin, "Origin", "error", "Missing")

      Organizations.origin_allowed?(organization, origin) ->
        diagnostic_check(:origin, "Origin", "ok", "Allowed origin")

      true ->
        diagnostic_check(:origin, "Origin", "error", "Origin is not allowed")
    end
  end

  defp token_format_check(raw_token, token_digest) do
    cond do
      raw_token in [nil, ""] ->
        diagnostic_check(:token_format, "Token format", "error", "Missing token")

      is_binary(token_digest) ->
        diagnostic_check(
          :token_format,
          "Token format",
          "ok",
          "Organization widget token prefix is valid"
        )

      true ->
        diagnostic_check(:token_format, "Token format", "error", "Token prefix is invalid")
    end
  end

  defp token_lookup_check(_organization, nil) do
    diagnostic_check(
      :token_lookup,
      "Token lookup",
      "error",
      "No matching organization widget token"
    )
  end

  defp token_lookup_check(%Organization{} = organization, %WidgetKey{} = widget_key) do
    if widget_key.organization_id == organization.id do
      diagnostic_check(
        :token_lookup,
        "Token lookup",
        "ok",
        "Token prefix #{widget_key.token_prefix}"
      )
    else
      diagnostic_check(
        :token_lookup,
        "Token lookup",
        "error",
        "Token belongs to another organization"
      )
    end
  end

  defp token_status_check(nil) do
    diagnostic_check(:token_status, "Token status", "error", "Token was not found")
  end

  defp token_status_check(%WidgetKey{} = widget_key) do
    cond do
      widget_key.status == "revoked" ->
        diagnostic_check(:token_status, "Token status", "error", "Token is revoked")

      expired_key?(widget_key) ->
        diagnostic_check(:token_status, "Token status", "error", "Token is expired")

      widget_key.status == "active" ->
        diagnostic_check(:token_status, "Token status", "ok", "Token is active")

      true ->
        diagnostic_check(:token_status, "Token status", "error", "Token is not usable")
    end
  end

  defp token_scope_check(nil) do
    diagnostic_check(:token_scope, "Token scope", "error", "Token was not found")
  end

  defp token_scope_check(%WidgetKey{} = widget_key) do
    if MapSet.subset?(MapSet.new(@widget_scopes), MapSet.new(widget_key.scopes || [])) do
      diagnostic_check(
        :token_scope,
        "Token scope",
        "ok",
        "Organization widget chat scope is present"
      )
    else
      diagnostic_check(
        :token_scope,
        "Token scope",
        "error",
        "Required organization widget scope is missing"
      )
    end
  end

  defp widget_settings_check(nil) do
    diagnostic_check(:widget_settings, "Widget settings", "error", "Settings are not configured")
  end

  defp widget_settings_check(%WidgetSettings{enabled: true}) do
    diagnostic_check(:widget_settings, "Widget settings", "ok", "Widget is enabled")
  end

  defp widget_settings_check(%WidgetSettings{}) do
    diagnostic_check(:widget_settings, "Widget settings", "warning", "Widget is disabled")
  end

  defp assistant_status_check(_organization, nil) do
    diagnostic_check(:assistant_status, "Assistant status", "error", "Assistant is missing")
  end

  defp assistant_status_check(%Organization{} = organization, %Assistant{} = assistant) do
    cond do
      assistant.scope_type != "organization" or assistant.organization_id != organization.id ->
        diagnostic_check(
          :assistant_status,
          "Assistant status",
          "error",
          "Assistant does not belong to this organization"
        )

      assistant.status == "active" ->
        diagnostic_check(:assistant_status, "Assistant status", "ok", "Assistant is active")

      true ->
        diagnostic_check(:assistant_status, "Assistant status", "error", "Assistant is disabled")
    end
  end

  defp diagnostic_check(key, label, status, message) do
    %{
      key: key,
      label: label,
      status: status,
      message: message
    }
  end

  defp diagnostic_status(checks) do
    cond do
      Enum.any?(checks, &(&1.status == "error")) -> "error"
      Enum.any?(checks, &(&1.status == "warning")) -> "warning"
      true -> "ok"
    end
  end

  defp expired_key?(%WidgetKey{expires_at: %DateTime{} = expires_at}) do
    DateTime.compare(expires_at, utc_now()) != :gt
  end

  defp expired_key?(%WidgetKey{}), do: false

  defp string_param(attrs, key) do
    value = attrs[key] || attrs[Atom.to_string(key)]

    if is_binary(value) do
      String.trim(value)
    else
      nil
    end
  end

  defp generate_token do
    random =
      @token_bytes
      |> :crypto.strong_rand_bytes()
      |> Base.url_encode64(padding: false)

    raw_token = @raw_token_prefix <> "_" <> random

    %{
      raw_token: raw_token,
      token_digest: TokenCrypto.digest_token(raw_token),
      token_prefix: TokenCrypto.token_hint(raw_token)
    }
  end

  defp filter_keys(query, opts) do
    Enum.reduce(opts, query, fn
      {:status, status}, query -> where(query, [key], key.status == ^status)
      {_key, _value}, query -> query
    end)
  end

  defp ensure_settings_organization(%Organization{} = organization, %WidgetSettings{} = settings) do
    if settings.organization_id == organization.id, do: :ok, else: {:error, :not_found}
  end

  defp organization_unique_error?(changeset),
    do: Keyword.has_key?(changeset.errors, :organization_id)

  defp token_collision?(changeset), do: Keyword.has_key?(changeset.errors, :token_digest)

  defp parse_id(value) when is_integer(value), do: {:ok, value}

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> {:ok, integer}
      _other -> {:error, :invalid_id}
    end
  end

  defp parse_id(_value), do: {:error, :invalid_id}

  defp utc_now, do: DateTime.utc_now(:second)
end
