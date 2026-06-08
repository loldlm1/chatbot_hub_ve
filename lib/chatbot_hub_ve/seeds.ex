defmodule ChatbotHubVe.Seeds do
  @moduledoc """
  Idempotent production-like seed baseline for staging resets and first deploys.

  The seed intentionally creates operational baseline data only. It does not
  create conversations, chat messages, transcripts, usage events, or synthetic
  dashboard history.
  """

  import Ecto.Query

  alias ChatbotHubVe.Accounts
  alias ChatbotHubVe.ApiKeys
  alias ChatbotHubVe.ApiKeys.ApiKey
  alias ChatbotHubVe.ApiKeys.TokenCrypto
  alias ChatbotHubVe.Catalog
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.Ecommerce.ConnectionSetting
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.OpenRouterCatalog
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Tenant
  alias ChatbotHubVe.Tenants.TenantOrigin
  alias ChatbotHubVe.Widget

  @app :chatbot_hub_ve
  @seed_contract "phase51_sprint16"

  @owner_email_env "ADMIN_EMAIL"
  @owner_password_env "ADMIN_PASSWORD"
  @owner_status_env "ADMIN_STATUS"
  @owner_role_env "ADMIN_ROLE"

  @tenant_public_id_envs ["SEED_TENANT_PUBLIC_ID", "OPENROUTER_VALIDATION_TENANT_PUBLIC_ID"]
  @tenant_name_env "SEED_TENANT_NAME"
  @tenant_tier_env "SEED_TENANT_TIER"

  @origin_envs ["SEED_STOREFRONT_ORIGIN", "WIDGET_ORIGIN", "STOREFRONT_URL"]

  @connection_name_env "SEED_ECOMMERCE_CONNECTION_NAME"
  @connection_provider_env "SEED_ECOMMERCE_PROVIDER"
  @connection_source_store_id_env "SEED_ECOMMERCE_SOURCE_STORE_ID"
  @connection_base_url_envs [
    "SEED_ECOMMERCE_BASE_URL",
    "SEED_STOREFRONT_ORIGIN",
    "STOREFRONT_URL"
  ]
  @connection_token_env_name_env "SEED_ECOMMERCE_TOKEN_ENV"

  @widget_token_env "SEED_WIDGET_TOKEN"
  @widget_key_name_env "SEED_WIDGET_KEY_NAME"
  @widget_llm_mode_env "SEED_WIDGET_LLM_MODE"
  @widget_prompt_budget_mode_env "SEED_PROMPT_BUDGET_MODE"
  @widget_provider_strategy_env "SEED_OPENROUTER_PROVIDER_STRATEGY"
  @widget_daily_limit_envs [
    "SEED_LIVE_DAILY_ATTEMPT_LIMIT",
    "OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS"
  ]
  @widget_retry_budget_env "SEED_LLM_RESPONSE_RETRY_BUDGET"
  @widget_routes_env "SEED_LIVE_ROUTES"

  @catalog_sync_env "SEED_SYNC_CATALOG"
  @catalog_sync_max_pages_env "SEED_SYNC_MAX_PAGES"

  @default_tenant_name "Spree Store VE"
  @default_tenant_tier "starter"
  @default_connection_name "Spree Store VE"
  @default_connection_provider "spree_store_ve"
  @default_connection_source_store_id "spree-main-ve"
  @default_connection_token_env_name "SPREE_STORE_TOKEN"
  @default_widget_key_name "Staging storefront widget"
  @default_widget_llm_mode "live_openrouter"
  @default_prompt_budget_mode "8k"
  @default_llm_response_retry_budget 1
  @default_catalog_sync_max_pages 100

  def run(opts \\ []) do
    opts = Keyword.new(opts)
    {:ok, _started} = Application.ensure_all_started(@app)

    with {:ok, summary} <- run_base_seed(opts) do
      maybe_sync_catalog(summary, opts)
    end
  end

  def run!(opts \\ []) do
    case run(opts) do
      {:ok, summary} -> summary
      {:error, reason} -> raise format_error(reason)
    end
  end

  def print_summary({:ok, summary}), do: print_summary(summary)

  def print_summary(%{} = summary) do
    IO.puts("Seed summary:")
    IO.puts("  owner: #{summary.owner.status}")
    IO.puts("  tenant: #{summary.tenant.public_id}")
    IO.puts("  origin: #{summary.origin.status}")
    IO.puts("  widget_routes: #{Enum.join(summary.widget_settings.live_llm_routes, ",")}")
    IO.puts("  widget_key: #{summary.widget_api_key.status}")
    IO.puts("  ecommerce_connection: #{summary.ecommerce_connection.status}")
    IO.puts("  catalog_sync: #{summary.catalog_sync.status}")

    case get_in(summary, [:raw_tokens, :widget]) do
      token when is_binary(token) and token != "" ->
        IO.puts("ONE_TIME_WIDGET_TOKEN=#{token}")

      _other ->
        :ok
    end

    :ok
  end

  defp run_base_seed(opts) do
    Repo.transaction(fn ->
      with {:ok, owner_summary} <- ensure_owner(opts),
           {:ok, tenant_summary, tenant} <- ensure_tenant(opts),
           scope = Tenants.scope_for_tenant(tenant),
           {:ok, origin_summary} <- ensure_origin(scope, opts),
           {:ok, _profile} <- Tenants.get_or_create_assistant_profile(scope),
           {:ok, widget_settings_summary} <- ensure_widget_settings(scope),
           {:ok, widget_api_key_summary, raw_tokens} <- ensure_widget_api_key(scope),
           {:ok, connection_summary, connection} <- ensure_connection(scope, opts) do
        %{
          owner: owner_summary,
          tenant: tenant_summary,
          origin: origin_summary,
          widget_settings: widget_settings_summary,
          widget_api_key: widget_api_key_summary,
          ecommerce_connection: connection_summary,
          catalog_sync: %{status: "skipped"},
          raw_tokens: raw_tokens,
          private: %{
            tenant_scope: scope,
            ecommerce_connection: connection
          }
        }
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, summary} -> {:ok, summary}
      {:error, reason} -> {:error, reason}
    end
  end

  defp ensure_owner(opts) do
    email = env(@owner_email_env)
    password = env(@owner_password_env)
    status = env(@owner_status_env, "active")
    require_owner? = Keyword.get(opts, :require_owner?, false)

    cond do
      blank?(email) and blank?(password) and not require_owner? ->
        {:ok, %{status: "skipped"}}

      blank?(email) ->
        {:error, {:missing_env, @owner_email_env}}

      blank?(password) ->
        {:error, {:missing_env, @owner_password_env}}

      present?(System.get_env(@owner_role_env)) ->
        {:error, {:unsupported_env, @owner_role_env}}

      true ->
        upsert_owner(email, password, status)
    end
  end

  defp upsert_owner(email, password, status) do
    case Accounts.get_user_by_email(email) do
      nil ->
        %{email: email, password: password, role: "owner", status: status}
        |> Accounts.create_user()
        |> case do
          {:ok, owner} -> {:ok, %{status: "created", email: owner.email}}
          {:error, changeset} -> {:error, changeset}
        end

      owner ->
        attrs = %{email: email, role: "owner", status: status}

        with {:ok, owner} <- Accounts.update_user(owner, attrs),
             {:ok, owner} <- Accounts.update_user_password(owner, password) do
          {:ok, %{status: "updated", email: owner.email}}
        else
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp ensure_tenant(opts) do
    public_id = env(@tenant_public_id_envs)
    name = env(@tenant_name_env, @default_tenant_name)
    tier = env(@tenant_tier_env, @default_tenant_tier)

    cond do
      blank?(public_id) and Keyword.get(opts, :require_tenant_public_id?, false) ->
        {:error, {:missing_env, hd(@tenant_public_id_envs)}}

      present?(public_id) ->
        upsert_tenant_by_public_id(public_id, name, tier)

      true ->
        upsert_tenant_by_name(name, tier)
    end
  end

  defp upsert_tenant_by_public_id(public_id, name, tier) do
    case Tenants.get_tenant_by_public_id(public_id) do
      %Tenant{} = tenant ->
        attrs = tenant_attrs(name, public_id, tier, tenant.settings)

        tenant
        |> Tenant.system_changeset(attrs)
        |> Repo.update()
        |> case do
          {:ok, tenant} -> {:ok, tenant_summary("updated", tenant), tenant}
          {:error, changeset} -> {:error, changeset}
        end

      nil ->
        attrs = tenant_attrs(name, public_id, tier)

        %Tenant{}
        |> Tenant.system_changeset(attrs)
        |> Repo.insert()
        |> case do
          {:ok, tenant} -> {:ok, tenant_summary("created", tenant), tenant}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp upsert_tenant_by_name(name, tier) do
    case Repo.one(from tenant in Tenant, where: tenant.name == ^name, limit: 1) do
      %Tenant{} = tenant ->
        attrs = tenant_attrs(name, tenant.public_id, tier, tenant.settings)

        tenant
        |> Tenant.system_changeset(attrs)
        |> Repo.update()
        |> case do
          {:ok, tenant} -> {:ok, tenant_summary("updated", tenant), tenant}
          {:error, changeset} -> {:error, changeset}
        end

      nil ->
        Tenants.create_tenant(tenant_attrs(name, nil, tier))
        |> case do
          {:ok, tenant} -> {:ok, tenant_summary("created", tenant), tenant}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp tenant_attrs(name, public_id, tier, existing_settings \\ %{}) do
    %{
      name: name,
      public_id: public_id,
      tier: tier,
      status: "active",
      settings: merged_metadata(existing_settings, seed_metadata())
    }
    |> reject_nil_values()
  end

  defp tenant_summary(status, %Tenant{} = tenant) do
    %{status: status, id: tenant.id, public_id: tenant.public_id, name: tenant.name}
  end

  defp ensure_origin(scope, opts) do
    origin = env(@origin_envs)

    cond do
      blank?(origin) and Keyword.get(opts, :require_origin?, false) ->
        {:error, {:missing_env, hd(@origin_envs)}}

      blank?(origin) ->
        {:ok, %{status: "skipped"}}

      true ->
        upsert_origin(scope, origin)
    end
  end

  defp upsert_origin(scope, origin) do
    with {:ok, normalized_origin} <- normalize_origin(origin) do
      case Repo.get_by(TenantOrigin, tenant_id: scope.tenant_id, origin: normalized_origin) do
        %TenantOrigin{status: "active"} = tenant_origin ->
          {:ok, %{status: "existing", origin: tenant_origin.origin}}

        %TenantOrigin{} = tenant_origin ->
          tenant_origin
          |> TenantOrigin.changeset(%{origin: normalized_origin, status: "active"})
          |> Repo.update()
          |> case do
            {:ok, tenant_origin} -> {:ok, %{status: "updated", origin: tenant_origin.origin}}
            {:error, changeset} -> {:error, changeset}
          end

        nil ->
          scope
          |> Tenants.add_origin(%{origin: normalized_origin, status: "active"})
          |> case do
            {:ok, tenant_origin} -> {:ok, %{status: "created", origin: tenant_origin.origin}}
            {:error, changeset} -> {:error, changeset}
          end
      end
    end
  end

  defp normalize_origin(origin) do
    case TenantOrigin.normalize_origin(origin) do
      {:ok, normalized_origin} -> {:ok, normalized_origin}
      :error -> {:error, {:invalid_env, hd(@origin_envs)}}
    end
  end

  defp ensure_widget_settings(scope) do
    with {:ok, routes} <- seeded_live_routes() do
      attrs = %{
        llm_mode: env(@widget_llm_mode_env, @default_widget_llm_mode),
        workflow_contract: "planned_tool_answer",
        prompt_budget_mode: env(@widget_prompt_budget_mode_env, @default_prompt_budget_mode),
        openrouter_provider_strategy: seeded_provider_strategy(),
        live_llm_routes: routes,
        live_llm_daily_attempt_limit: seeded_daily_attempt_limit(),
        llm_response_retry_budget:
          integer_env(@widget_retry_budget_env, @default_llm_response_retry_budget),
        metadata: seed_metadata()
      }

      with {:ok, settings} <- Widget.update_settings(scope, attrs) do
        {:ok,
         %{
           status: "upserted",
           llm_mode: settings.llm_mode,
           workflow_contract: settings.workflow_contract,
           live_llm_routes: settings.live_llm_routes,
           live_llm_daily_attempt_limit: settings.live_llm_daily_attempt_limit
         }}
      else
        {:error, changeset} -> {:error, changeset}
      end
    end
  end

  defp seeded_live_routes do
    allowed_routes = OpenRouterCatalog.tenant_selectable_route_ids()

    routes =
      @widget_routes_env
      |> env()
      |> parse_csv()
      |> case do
        [] -> runtime_openrouter_routes()
        routes -> routes
      end
      |> normalize_route_ids()
      |> Enum.filter(&(&1 in allowed_routes))
      |> Enum.uniq()
      |> Enum.take(ChatbotHubVe.Widget.Settings.live_llm_routes_max())

    routes =
      if routes == [] do
        OpenRouterCatalog.default_route_ids()
        |> Enum.filter(&(&1 in allowed_routes))
        |> Enum.take(ChatbotHubVe.Widget.Settings.live_llm_routes_max())
      else
        routes
      end

    if routes == [] do
      {:error, :no_selectable_openrouter_routes}
    else
      {:ok, routes}
    end
  end

  defp runtime_openrouter_routes do
    @app
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:models, [])
    |> List.wrap()
  end

  defp normalize_route_ids(route_or_model_ids) do
    route_or_model_ids
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(fn
      "openrouter/" <> _rest = route_id -> route_id
      model_id -> "openrouter/" <> model_id
    end)
  end

  defp seeded_provider_strategy do
    default_strategy = List.last(LiveOpenRouter.provider_strategies())

    case env(@widget_provider_strategy_env) || runtime_openrouter_provider_profile() ||
           default_strategy do
      "capability_only" -> "none"
      "capability_throughput_price" -> "weighted"
      value when value in ["none", "weighted"] -> value
      _other -> "weighted"
    end
  end

  defp runtime_openrouter_provider_profile do
    @app
    |> Application.get_env(:llm, [])
    |> Keyword.get(:openrouter, [])
    |> Keyword.get(:provider, %{})
    |> provider_value(:profile)
  end

  defp seeded_daily_attempt_limit do
    @widget_daily_limit_envs
    |> env()
    |> integer_or_nil()
    |> case do
      value when is_integer(value) ->
        value

      _other ->
        LiveOpenRouter.default_daily_attempt_limit()
    end
    |> min(LiveOpenRouter.max_daily_attempt_limit())
    |> max(1)
  end

  defp ensure_widget_api_key(scope) do
    raw_token = env(@widget_token_env)
    name = env(@widget_key_name_env, @default_widget_key_name)

    if present?(raw_token) do
      upsert_supplied_widget_key(scope, name, raw_token)
    else
      ensure_generated_widget_key(scope, name)
    end
  end

  defp upsert_supplied_widget_key(scope, name, raw_token) do
    with {:ok, "widget"} <- TokenCrypto.parse_token_type(raw_token) do
      digest = TokenCrypto.digest_token(raw_token)
      token_prefix = TokenCrypto.token_hint(raw_token)
      metadata = seed_metadata()

      case Repo.get_by(ApiKey, token_digest: digest) do
        %ApiKey{token_type: token_type} when token_type != "widget" ->
          {:error, :invalid_widget_token_type}

        %ApiKey{tenant_id: tenant_id} when tenant_id != scope.tenant_id ->
          {:error, :widget_token_belongs_to_other_tenant}

        %ApiKey{} = api_key ->
          api_key
          |> update_supplied_widget_key(name, token_prefix, digest, metadata)
          |> case do
            {:ok, api_key} -> {:ok, widget_key_summary("updated_from_env", api_key), %{}}
            {:error, changeset} -> {:error, changeset}
          end

        nil ->
          revoke_seeded_widget_keys(scope, name)

          scope
          |> insert_supplied_widget_key(name, token_prefix, digest, metadata)
          |> case do
            {:ok, api_key} -> {:ok, widget_key_summary("created_from_env", api_key), %{}}
            {:error, changeset} -> {:error, changeset}
          end
      end
    else
      {:ok, _other_type} -> {:error, :invalid_widget_token_type}
      {:error, reason} -> {:error, reason}
    end
  end

  defp update_supplied_widget_key(api_key, name, token_prefix, digest, metadata) do
    api_key
    |> Ecto.Changeset.change(%{
      name: name,
      token_prefix: token_prefix,
      token_digest: digest,
      scopes: ["widget:chat"],
      status: "active",
      revoked_at: nil,
      metadata: merged_metadata(api_key.metadata, metadata)
    })
    |> Ecto.Changeset.validate_length(:name, min: 2, max: 160)
    |> Ecto.Changeset.validate_length(:token_prefix, min: 8, max: 32)
    |> Ecto.Changeset.unique_constraint(:token_digest)
    |> Repo.update()
  end

  defp insert_supplied_widget_key(scope, name, token_prefix, digest, metadata) do
    %ApiKey{
      tenant_id: scope.tenant_id,
      token_type: "widget",
      token_prefix: token_prefix,
      token_digest: digest,
      status: "active"
    }
    |> ApiKey.create_changeset(%{
      name: name,
      scopes: ["widget:chat"],
      metadata: metadata
    })
    |> Repo.insert()
  end

  defp revoke_seeded_widget_keys(scope, name) do
    now = utc_now()

    ApiKey
    |> where([key], key.tenant_id == ^scope.tenant_id)
    |> where([key], key.token_type == "widget")
    |> where([key], key.name == ^name)
    |> where([key], key.status == "active")
    |> Repo.update_all(
      set: [
        status: "revoked",
        revoked_at: now,
        updated_at: now
      ]
    )

    :ok
  end

  defp ensure_generated_widget_key(scope, name) do
    case active_widget_key_by_name(scope, name) do
      %ApiKey{} = api_key ->
        {:ok, widget_key_summary("existing", api_key), %{}}

      nil ->
        scope
        |> ApiKeys.create_key("widget", %{
          name: name,
          scopes: ["widget:chat"],
          metadata: seed_metadata()
        })
        |> case do
          {:ok, %{api_key: api_key, raw_token: raw_token}} ->
            {:ok, widget_key_summary("generated", api_key), %{widget: raw_token}}

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  defp active_widget_key_by_name(scope, name) do
    Repo.one(
      from key in ApiKey,
        where: key.tenant_id == ^scope.tenant_id,
        where: key.token_type == "widget",
        where: key.name == ^name,
        where: key.status == "active",
        order_by: [asc: key.id],
        limit: 1
    )
  end

  defp widget_key_summary(status, %ApiKey{} = api_key) do
    %{status: status, id: api_key.id, name: api_key.name, token_prefix: api_key.token_prefix}
  end

  defp ensure_connection(scope, opts) do
    base_url = env(@connection_base_url_envs)

    cond do
      blank?(base_url) and Keyword.get(opts, :require_origin?, false) ->
        {:error, {:missing_env, hd(@connection_base_url_envs)}}

      blank?(base_url) ->
        {:ok, %{status: "skipped"}, nil}

      true ->
        upsert_connection(scope, base_url)
    end
  end

  defp upsert_connection(scope, base_url) do
    attrs = connection_attrs(base_url)
    provider = attrs.provider
    source_store_id = attrs.source_store_id

    case find_connection(scope, provider, source_store_id, attrs.name) do
      %ConnectionSetting{} = connection ->
        Ecommerce.update_connection_setting(scope, connection, attrs)
        |> case do
          {:ok, connection} ->
            {:ok, connection_summary("updated", connection), connection}

          {:error, changeset} ->
            {:error, changeset}
        end

      nil ->
        Ecommerce.create_connection_setting(scope, attrs)
        |> case do
          {:ok, connection} ->
            {:ok, connection_summary("created", connection), connection}

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  defp connection_attrs(base_url) do
    token_env_name = env(@connection_token_env_name_env, @default_connection_token_env_name)

    %{
      name: env(@connection_name_env, @default_connection_name),
      provider: env(@connection_provider_env, @default_connection_provider),
      source_store_id: env(@connection_source_store_id_env, @default_connection_source_store_id),
      base_url: base_url,
      status: "active",
      auth_strategy: "bearer",
      settings: %{
        "runtime_env_var" => token_env_name,
        "seed_contract" => @seed_contract
      },
      metadata: seed_metadata()
    }
  end

  defp find_connection(scope, provider, source_store_id, name) do
    Repo.one(
      from setting in ConnectionSetting,
        where: setting.tenant_id == ^scope.tenant_id,
        where:
          (setting.provider == ^provider and setting.source_store_id == ^source_store_id) or
            setting.name == ^name,
        order_by: [desc: setting.status == "active", asc: setting.id],
        limit: 1
    )
  end

  defp connection_summary(status, %ConnectionSetting{} = connection) do
    %{
      status: status,
      id: connection.id,
      provider: connection.provider,
      source_store_id: connection.source_store_id,
      base_url: connection.base_url,
      credential_source: connection.credential_source,
      credential_status: connection.credential_status
    }
  end

  defp maybe_sync_catalog(summary, opts) do
    if sync_catalog?(opts) do
      sync_catalog(summary)
    else
      {:ok, prune_private(summary)}
    end
  end

  defp sync_catalog(%{private: %{ecommerce_connection: nil}} = summary) do
    {:ok,
     summary
     |> Map.put(:catalog_sync, %{status: "skipped"})
     |> prune_private()}
  end

  defp sync_catalog(
         %{private: %{tenant_scope: scope, ecommerce_connection: connection}} = summary
       ) do
    with {:ok, token} <- Ecommerce.resolve_connection_token(scope, connection),
         {:ok, %{sync_run: sync_run}} <-
           Catalog.sync_products(scope, connection, token, max_pages: catalog_sync_max_pages()) do
      {:ok,
       summary
       |> Map.put(:catalog_sync, %{
         status: "succeeded",
         sync_run_id: sync_run.id,
         products_seen: sync_run.products_seen,
         products_inserted: sync_run.products_inserted,
         products_updated: sync_run.products_updated
       })
       |> prune_private()}
    else
      {:error, reason} ->
        {:ok,
         summary
         |> Map.put(:catalog_sync, %{status: "failed", reason: safe_sync_reason(reason)})
         |> prune_private()}
    end
  end

  defp sync_catalog(summary), do: {:ok, prune_private(summary)}

  defp sync_catalog?(opts) do
    Keyword.get(opts, :sync_catalog?, false) or truthy_env?(@catalog_sync_env)
  end

  defp catalog_sync_max_pages do
    integer_env(@catalog_sync_max_pages_env, @default_catalog_sync_max_pages)
  end

  defp safe_sync_reason(%{reason: reason}), do: safe_sync_reason(reason)
  defp safe_sync_reason(reason) when is_atom(reason), do: Atom.to_string(reason)

  defp safe_sync_reason({reason, message}) when is_atom(reason) and is_binary(message),
    do: message

  defp safe_sync_reason(%Ecto.Changeset{}), do: "catalog sync changeset error"
  defp safe_sync_reason(_reason), do: "catalog sync failed"

  defp prune_private(summary), do: Map.delete(summary, :private)

  defp seed_metadata do
    %{
      "seed_contract" => @seed_contract,
      "seeded_by" => "ChatbotHubVe.Seeds"
    }
  end

  defp merged_metadata(existing, metadata) when is_map(existing),
    do: Map.merge(existing, metadata)

  defp merged_metadata(_existing, metadata), do: metadata

  defp reject_nil_values(map) do
    map
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp provider_value(map, key) when is_map(map) do
    Map.get(map, key) || Map.get(map, to_string(key))
  end

  defp provider_value(_map, _key), do: nil

  defp env(names, default \\ nil)

  defp env(names, default) when is_list(names) do
    Enum.find_value(names, fn name ->
      value = env(name)
      if present?(value), do: value, else: nil
    end) || default
  end

  defp env(name, default) when is_binary(name) do
    case System.get_env(name) do
      value when is_binary(value) ->
        value = String.trim(value)
        if value == "", do: default, else: value

      _other ->
        default
    end
  end

  defp truthy_env?(name) do
    case env(name) do
      value when value in ["1", "true", "TRUE", "yes", "YES", "on", "ON"] -> true
      _other -> false
    end
  end

  defp integer_env(name, default) do
    name
    |> env()
    |> integer_or_nil()
    |> case do
      integer when is_integer(integer) -> integer
      _other -> default
    end
  end

  defp integer_or_nil(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp integer_or_nil(_value), do: nil

  defp parse_csv(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp parse_csv(_value), do: []

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
  defp blank?(value), do: not present?(value)

  defp utc_now, do: DateTime.utc_now(:second)

  defp format_error({:missing_env, name}), do: "Missing #{name}."
  defp format_error({:invalid_env, name}), do: "Invalid #{name}."

  defp format_error({:unsupported_env, name}),
    do: "#{name} is not supported; owner role is fixed."

  defp format_error(:no_selectable_openrouter_routes),
    do: "No selectable OpenRouter routes found."

  defp format_error(%Ecto.Changeset{} = changeset) do
    "Seed changeset failed for #{inspect(changeset.data.__struct__)}: #{inspect(changeset.errors)}"
  end

  defp format_error(reason), do: "Seed failed: #{inspect(reason)}"
end
