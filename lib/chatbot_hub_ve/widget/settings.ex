defmodule ChatbotHubVe.Widget.Settings do
  use Ecto.Schema

  import Ecto.Changeset

  alias ChatbotHubVe.LLM.LiveCerebras
  alias ChatbotHubVe.LLM.LiveOpenRouter
  alias ChatbotHubVe.LLM.RuntimeProfile
  alias ChatbotHubVe.Tenants.Tenant

  @positions ~w(bottom_right bottom_left)
  @llm_modes ~w(fake live_openrouter)
  @default_prompts [
    "Busco un producto especifico",
    "Que opciones me recomiendas?",
    "Necesito saber disponibilidad"
  ]

  schema "widget_settings" do
    field :enabled, :boolean, default: true
    field :position, :string, default: "bottom_right"
    field :primary_color, :string, default: "#0F8FA3"
    field :launcher_label, :string, default: "Asistente IA"

    field :welcome_message,
          :string,
          default:
            "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas."

    field :input_placeholder, :string, default: "Pregunta por productos..."
    field :suggested_prompts, {:array, :string}, default: @default_prompts
    field :locale, :string, default: "es-VE"
    field :tone, :string, default: "venezuelan_ecommerce_support"
    field :avatar_url, :string
    field :llm_mode, :string, default: "fake"
    field :runtime_profile, :string, default: "demo"
    field :live_llm_model, :string, default: LiveOpenRouter.default_free_model()

    field :live_llm_daily_attempt_limit, :integer,
      default: LiveOpenRouter.default_daily_attempt_limit()

    field :metadata, :map, default: %{}

    belongs_to :tenant, Tenant

    timestamps(type: :utc_datetime)
  end

  def positions, do: @positions
  def llm_modes, do: @llm_modes
  def runtime_profiles, do: RuntimeProfile.profiles()
  def live_llm_models, do: LiveCerebras.route_ids() ++ LiveOpenRouter.free_models()

  def default_attrs do
    %{
      enabled: true,
      position: "bottom_right",
      primary_color: "#0F8FA3",
      launcher_label: "Asistente IA",
      welcome_message:
        "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas.",
      input_placeholder: "Pregunta por productos...",
      suggested_prompts: @default_prompts,
      locale: "es-VE",
      tone: "venezuelan_ecommerce_support",
      avatar_url: nil,
      llm_mode: "fake",
      runtime_profile: "demo",
      live_llm_model: LiveOpenRouter.default_free_model(),
      live_llm_daily_attempt_limit: LiveOpenRouter.default_daily_attempt_limit(),
      metadata: %{}
    }
  end

  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [
      :enabled,
      :position,
      :primary_color,
      :launcher_label,
      :welcome_message,
      :input_placeholder,
      :suggested_prompts,
      :locale,
      :tone,
      :avatar_url,
      :llm_mode,
      :runtime_profile,
      :live_llm_model,
      :live_llm_daily_attempt_limit,
      :metadata
    ])
    |> normalize_text(:launcher_label)
    |> normalize_text(:welcome_message)
    |> normalize_text(:input_placeholder)
    |> normalize_text(:locale)
    |> normalize_text(:tone)
    |> normalize_text(:avatar_url)
    |> normalize_text(:llm_mode)
    |> normalize_text(:runtime_profile)
    |> normalize_text(:live_llm_model)
    |> normalize_prompts()
    |> sync_legacy_llm_mode()
    |> validate_required([
      :tenant_id,
      :enabled,
      :position,
      :primary_color,
      :launcher_label,
      :welcome_message,
      :input_placeholder,
      :suggested_prompts,
      :locale,
      :tone,
      :llm_mode,
      :runtime_profile,
      :live_llm_model,
      :live_llm_daily_attempt_limit
    ])
    |> validate_inclusion(:position, @positions)
    |> validate_inclusion(:llm_mode, @llm_modes)
    |> validate_inclusion(:runtime_profile, RuntimeProfile.profiles())
    |> validate_inclusion(:live_llm_model, live_llm_models())
    |> validate_number(:live_llm_daily_attempt_limit,
      greater_than_or_equal_to: 1,
      less_than_or_equal_to: LiveOpenRouter.max_daily_attempt_limit()
    )
    |> validate_format(:primary_color, ~r/^#[0-9A-Fa-f]{6}$/)
    |> update_change(:primary_color, &String.upcase/1)
    |> validate_length(:launcher_label, min: 2, max: 48)
    |> validate_length(:welcome_message, min: 2, max: 220)
    |> validate_length(:input_placeholder, min: 2, max: 80)
    |> validate_length(:locale, min: 2, max: 16)
    |> validate_length(:tone, min: 2, max: 80)
    |> validate_avatar_url()
    |> validate_prompts()
    |> unique_constraint(:tenant_id)
    |> foreign_key_constraint(:tenant_id)
    |> check_constraint(:position, name: :widget_settings_position_check)
    |> check_constraint(:primary_color, name: :widget_settings_primary_color_check)
    |> check_constraint(:llm_mode, name: :widget_settings_llm_mode_check)
    |> check_constraint(:runtime_profile, name: :widget_settings_runtime_profile_check)
    |> check_constraint(:live_llm_model, name: :widget_settings_live_llm_model_check)
    |> check_constraint(:live_llm_daily_attempt_limit,
      name: :widget_settings_live_llm_daily_attempt_limit_check
    )
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp normalize_prompts(changeset) do
    update_change(changeset, :suggested_prompts, fn
      prompts when is_list(prompts) ->
        prompts
        |> Enum.map(fn
          prompt when is_binary(prompt) -> String.trim(prompt)
          prompt -> prompt
        end)
        |> Enum.reject(&(&1 in ["", nil]))

      prompts ->
        prompts
    end)
  end

  defp sync_legacy_llm_mode(changeset) do
    cond do
      get_change(changeset, :runtime_profile) ->
        case get_field(changeset, :runtime_profile) do
          "demo" ->
            put_change(changeset, :llm_mode, "fake")

          profile when profile in ["live_basic", "live_production_like", "live_agentic"] ->
            put_change(changeset, :llm_mode, "live_openrouter")

          _other ->
            changeset
        end

      get_change(changeset, :llm_mode) == "live_openrouter" ->
        put_change(changeset, :runtime_profile, "live_basic")

      get_change(changeset, :llm_mode) == "fake" ->
        put_change(changeset, :runtime_profile, "demo")

      true ->
        changeset
    end
  end

  defp validate_prompts(changeset) do
    validate_change(changeset, :suggested_prompts, fn :suggested_prompts, prompts ->
      cond do
        not is_list(prompts) ->
          [suggested_prompts: "must be a list"]

        length(prompts) > 4 ->
          [suggested_prompts: "must include at most 4 prompts"]

        Enum.any?(prompts, &(not is_binary(&1))) ->
          [suggested_prompts: "must include only text prompts"]

        Enum.any?(prompts, &(String.length(&1) > 80)) ->
          [suggested_prompts: "must keep each prompt under 80 characters"]

        true ->
          []
      end
    end)
  end

  defp validate_avatar_url(changeset) do
    validate_change(changeset, :avatar_url, fn :avatar_url, value ->
      cond do
        value in [nil, ""] ->
          []

        String.length(value) > 500 ->
          [avatar_url: "must be at most 500 characters"]

        valid_https_url?(value) ->
          []

        true ->
          [avatar_url: "must be an https URL"]
      end
    end)
  end

  defp valid_https_url?(value) do
    uri = URI.parse(value)

    uri.scheme == "https" and is_binary(uri.host) and uri.host != "" and
      uri.userinfo in [nil, ""]
  end
end
