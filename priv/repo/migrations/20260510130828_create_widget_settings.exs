defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateWidgetSettings do
  use Ecto.Migration

  def change do
    create table(:widget_settings) do
      add :tenant_id, references(:tenants, on_delete: :delete_all), null: false
      add :enabled, :boolean, null: false, default: true
      add :position, :string, null: false, default: "bottom_right"
      add :primary_color, :string, null: false, default: "#D95A1B"
      add :launcher_label, :string, null: false, default: "Chatea con nosotros"
      add :welcome_message, :string, null: false, default: "Hola, estoy aqui para ayudarte."
      add :input_placeholder, :string, null: false, default: "Escribe tu pregunta..."
      add :suggested_prompts, :map, null: false, default: fragment("'[]'::jsonb")
      add :locale, :string, null: false, default: "es-VE"
      add :tone, :string, null: false, default: "venezuelan_ecommerce_support"
      add :avatar_url, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:widget_settings, [:tenant_id])

    create constraint(:widget_settings, :widget_settings_position_check,
             check: "position in ('bottom_right', 'bottom_left')"
           )

    create constraint(:widget_settings, :widget_settings_primary_color_check,
             check: "primary_color ~ '^#[0-9A-Fa-f]{6}$'"
           )
  end
end
