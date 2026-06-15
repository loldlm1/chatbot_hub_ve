defmodule AgenticAssistantPlatformVe.Widget do
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Widget.Settings

  def get_settings(%Scope{} = scope) do
    Repo.get_by(Settings, tenant_id: scope.tenant_id)
  end

  def get_or_create_settings(%Scope{} = scope) do
    case get_settings(scope) do
      %Settings{} = settings -> {:ok, settings}
      nil -> create_default_settings(scope)
    end
  end

  def change_settings(%Settings{} = settings, attrs \\ %{}) do
    Settings.changeset(settings, attrs)
  end

  def update_settings(%Scope{} = scope, %Settings{} = settings, attrs) do
    with :ok <- ensure_settings_tenant(scope, settings) do
      settings
      |> Settings.changeset(attrs,
        allowed_live_llm_routes: OpenRouterCatalog.tenant_selectable_route_ids()
      )
      |> Repo.update()
    end
  end

  def update_settings(%Scope{} = scope, attrs) do
    with {:ok, %Settings{} = settings} <- get_or_create_settings(scope) do
      update_settings(scope, settings, attrs)
    end
  end

  def public_config(%Scope{} = scope) do
    with {:ok, %Settings{} = settings} <- get_or_create_settings(scope) do
      {:ok, public_config(settings)}
    end
  end

  def public_config(%Settings{} = settings) do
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
      avatar_url: settings.avatar_url
    }
  end

  def chat_response_attrs(%Scope{} = scope) do
    with {:ok, %Settings{} = settings} <- get_or_create_settings(scope) do
      {:ok, chat_response_attrs(settings)}
    end
  end

  def chat_response_attrs(%Settings{} = settings) do
    mode = if settings.llm_mode == "fake", do: "demo", else: "live"

    Workflow.chat_response_attrs(mode, settings.workflow_contract, settings.live_llm_routes,
      daily_attempt_limit: settings.live_llm_daily_attempt_limit,
      openrouter_provider_strategy: settings.openrouter_provider_strategy,
      llm_response_retry_budget: settings.llm_response_retry_budget,
      max_native_tool_rounds: Settings.fixed_native_tool_rounds()
    )
    |> maybe_put_reasoning_policy(settings)
    |> Keyword.put(:prompt_budget_mode, effective_prompt_budget_mode(settings))
  end

  def effective_prompt_budget_mode(%Settings{prompt_budget_mode: mode})
      when mode in ["8k", "16k", "32k"],
      do: mode

  def effective_prompt_budget_mode(%Settings{}), do: "8k"

  def cleanup_live_llm_routes(tenant_id, route_id) when is_integer(tenant_id) do
    allowed_routes = OpenRouterCatalog.tenant_selectable_route_ids()
    default_routes = OpenRouterCatalog.default_route_ids()

    with %Settings{} = settings <- Repo.get_by(Settings, tenant_id: tenant_id),
         {:ok, cleaned_routes} <-
           cleaned_live_llm_routes(
             settings.live_llm_routes,
             route_id,
             allowed_routes,
             default_routes
           ) do
      if cleaned_routes == settings.live_llm_routes do
        {:ok, :unchanged}
      else
        settings
        |> Settings.route_cleanup_changeset(cleaned_routes, allowed_routes)
        |> Repo.update()
        |> case do
          {:ok, settings} -> {:ok, settings}
          {:error, changeset} -> {:error, changeset}
        end
      end
    else
      nil -> {:ok, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  def cleanup_live_llm_routes(_tenant_id, _route_id), do: {:error, :invalid_tenant}

  defp put_reasoning_policy(llm_opts, %Settings{} = settings) do
    llm_opts
    |> Keyword.put(:reasoning_policy, "tenant_phase_reasoning")
    |> Keyword.put(:reasoning_effort_overrides, %{
      "planner" => settings.planner_reasoning_effort
    })
    |> Keyword.put(:final_answer_reasoning_min_effort, settings.final_answer_reasoning_min_effort)
    |> Keyword.put(:final_answer_reasoning_max_effort, settings.final_answer_reasoning_max_effort)
  end

  defp maybe_put_reasoning_policy(attrs, %Settings{llm_mode: "fake"}), do: attrs

  defp maybe_put_reasoning_policy(attrs, %Settings{} = settings) do
    Keyword.update(attrs, :llm_opts, [], &put_reasoning_policy(&1, settings))
  end

  defp create_default_settings(%Scope{} = scope) do
    attrs =
      Settings.default_attrs()
      |> Map.put(:live_llm_routes, OpenRouterCatalog.default_route_ids())

    %Settings{tenant_id: scope.tenant_id}
    |> Settings.changeset(attrs,
      allowed_live_llm_routes: OpenRouterCatalog.tenant_selectable_route_ids(),
      preserve_runtime_fields?: true
    )
    |> Repo.insert()
    |> case do
      {:ok, settings} ->
        {:ok, settings}

      {:error, changeset} = error ->
        if tenant_unique_error?(changeset) do
          case get_settings(scope) do
            %Settings{} = settings -> {:ok, settings}
            nil -> error
          end
        else
          error
        end
    end
  end

  defp ensure_settings_tenant(%Scope{} = scope, %Settings{} = settings) do
    if settings.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp tenant_unique_error?(changeset) do
    Keyword.has_key?(changeset.errors, :tenant_id)
  end

  defp cleaned_live_llm_routes(current_routes, route_id, allowed_routes, default_routes) do
    current_routes =
      current_routes
      |> RouteCatalog.normalize_route_ids()
      |> Enum.reject(&(&1 == route_id))
      |> Enum.filter(&(&1 in allowed_routes))

    cleaned_routes = if current_routes == [], do: default_routes, else: current_routes

    if cleaned_routes == [] do
      {:error, :no_default_routes}
    else
      {:ok, cleaned_routes}
    end
  end
end
