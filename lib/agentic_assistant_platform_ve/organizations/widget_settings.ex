defmodule AgenticAssistantPlatformVe.Organizations.WidgetSettings do
  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Organizations.Organization

  @positions ~w(bottom_right bottom_left)
  @default_prompts [
    "Buscar en todas las tiendas",
    "Que opciones me recomiendas?",
    "Necesito disponibilidad"
  ]

  schema "organization_widget_settings" do
    field :enabled, :boolean, default: true
    field :position, :string, default: "bottom_right"
    field :primary_color, :string, default: "#0F8FA3"
    field :launcher_label, :string, default: "Asistente IA"

    field :welcome_message,
          :string,
          default:
            "Hola, soy el asistente IA de la organizacion. Puedo ayudarte a buscar en sus tiendas."

    field :input_placeholder, :string, default: "Pregunta por productos..."
    field :suggested_prompts, {:array, :string}, default: @default_prompts
    field :locale, :string, default: "es-VE"
    field :tone, :string, default: "venezuelan_organization_support"
    field :avatar_url, :string
    field :metadata, :map, default: %{}

    belongs_to :organization, Organization
    belongs_to :assistant, Assistant

    timestamps(type: :utc_datetime)
  end

  def positions, do: @positions
  def default_prompts, do: @default_prompts

  def default_attrs do
    %{
      enabled: true,
      position: "bottom_right",
      primary_color: "#0F8FA3",
      launcher_label: "Asistente IA",
      welcome_message:
        "Hola, soy el asistente IA de la organizacion. Puedo ayudarte a buscar en sus tiendas.",
      input_placeholder: "Pregunta por productos...",
      suggested_prompts: @default_prompts,
      locale: "es-VE",
      tone: "venezuelan_organization_support",
      avatar_url: nil,
      metadata: %{}
    }
  end

  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [
      :assistant_id,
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
      :metadata
    ])
    |> normalize_text(:position)
    |> normalize_text(:primary_color)
    |> normalize_text(:launcher_label)
    |> normalize_text(:welcome_message)
    |> normalize_text(:input_placeholder)
    |> normalize_text(:locale)
    |> normalize_text(:tone)
    |> normalize_optional_text(:avatar_url)
    |> normalize_prompts()
    |> validate_required([
      :organization_id,
      :assistant_id,
      :enabled,
      :position,
      :primary_color,
      :launcher_label,
      :welcome_message,
      :input_placeholder,
      :suggested_prompts,
      :locale,
      :tone,
      :metadata
    ])
    |> validate_inclusion(:position, @positions)
    |> validate_format(:primary_color, ~r/^#[0-9A-Fa-f]{6}$/)
    |> update_change(:primary_color, &String.upcase/1)
    |> validate_length(:launcher_label, min: 2, max: 48)
    |> validate_length(:welcome_message, min: 2, max: 240)
    |> validate_length(:input_placeholder, min: 2, max: 80)
    |> validate_length(:locale, min: 2, max: 16)
    |> validate_length(:tone, min: 2, max: 80)
    |> validate_avatar_url()
    |> validate_prompts()
    |> validate_map(:metadata)
    |> unique_constraint(:organization_id)
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:assistant_id)
    |> check_constraint(:position, name: :organization_widget_settings_position_check)
    |> check_constraint(:primary_color,
      name: :organization_widget_settings_primary_color_check
    )
  end

  defp normalize_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
  end

  defp normalize_optional_text(changeset, field) do
    update_change(changeset, field, fn
      value when is_binary(value) ->
        value
        |> String.trim()
        |> then(fn trimmed -> if trimmed == "", do: nil, else: trimmed end)

      value ->
        value
    end)
  end

  defp normalize_prompts(changeset) do
    update_change(changeset, :suggested_prompts, fn
      prompts when is_list(prompts) ->
        prompts
        |> Enum.map(&to_string/1)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()

      prompts ->
        prompts
    end)
  end

  defp validate_prompts(changeset) do
    validate_change(changeset, :suggested_prompts, fn :suggested_prompts, prompts ->
      cond do
        not is_list(prompts) ->
          [suggested_prompts: "must be a list of prompts"]

        length(prompts) > 4 ->
          [suggested_prompts: "must include at most 4 prompts"]

        Enum.any?(prompts, &(String.length(&1) < 2 or String.length(&1) > 80)) ->
          [suggested_prompts: "must include prompts between 2 and 80 characters"]

        true ->
          []
      end
    end)
  end

  defp validate_avatar_url(changeset) do
    validate_change(changeset, :avatar_url, fn :avatar_url, value ->
      case value do
        nil ->
          []

        value when is_binary(value) ->
          uri = URI.parse(value)

          if uri.scheme == "https" and is_binary(uri.host) and uri.path not in [nil, ""] do
            []
          else
            [avatar_url: "must be an https URL"]
          end

        _value ->
          [avatar_url: "must be an https URL"]
      end
    end)
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
