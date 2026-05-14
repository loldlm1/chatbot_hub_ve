defmodule ChatbotHubVe.Widget do
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Widget.Settings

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
      |> Settings.changeset(attrs)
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

  def chat_response_attrs(%Settings{llm_mode: "live_openrouter"} = settings) do
    model = settings.live_llm_model

    [
      model: model,
      llm_opts:
        LiveOpenRouter.llm_opts(model,
          daily_attempt_limit: settings.live_llm_daily_attempt_limit
        )
    ]
  end

  def chat_response_attrs(%Settings{}) do
    [model: "fake:test", llm_opts: [provider: :fake]]
  end

  defp create_default_settings(%Scope{} = scope) do
    attrs = Settings.default_attrs()

    %Settings{tenant_id: scope.tenant_id}
    |> Settings.changeset(attrs)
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
end
