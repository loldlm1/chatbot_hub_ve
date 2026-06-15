defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateOrganizationWidgetCredentials do
  use Ecto.Migration

  def change do
    create table(:organization_widget_settings) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false
      add :enabled, :boolean, null: false, default: true
      add :position, :string, null: false, default: "bottom_right"
      add :primary_color, :string, null: false, default: "#0F8FA3"
      add :launcher_label, :string, null: false, default: "Asistente IA"

      add :welcome_message, :string,
        null: false,
        default:
          "Hola, soy el asistente IA de la organizacion. Puedo ayudarte a buscar en sus tiendas."

      add :input_placeholder, :string, null: false, default: "Pregunta por productos..."
      add :suggested_prompts, {:array, :string}, null: false, default: []
      add :locale, :string, null: false, default: "es-VE"
      add :tone, :string, null: false, default: "venezuelan_organization_support"
      add :avatar_url, :string
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    create unique_index(:organization_widget_settings, [:organization_id])
    create index(:organization_widget_settings, [:assistant_id])

    create constraint(:organization_widget_settings, :organization_widget_settings_position_check,
             check: "position IN ('bottom_right', 'bottom_left')"
           )

    create constraint(
             :organization_widget_settings,
             :organization_widget_settings_primary_color_check,
             check: "primary_color ~ '^#[0-9A-Fa-f]{6}$'"
           )

    create table(:organization_widget_keys) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :assistant_id, references(:agentic_assistants, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :token_prefix, :string, null: false
      add :token_digest, :binary, null: false
      add :scopes, {:array, :string}, null: false, default: []
      add :status, :string, null: false, default: "active"
      add :expires_at, :utc_datetime
      add :last_used_at, :utc_datetime
      add :revoked_at, :utc_datetime
      add :rotated_at, :utc_datetime
      add :metadata, :map, null: false, default: fragment("'{}'::jsonb")

      timestamps(type: :utc_datetime)
    end

    alter table(:organization_widget_keys) do
      add :replaced_by_id, references(:organization_widget_keys, on_delete: :nilify_all)
    end

    create unique_index(:organization_widget_keys, [:token_digest])
    create index(:organization_widget_keys, [:organization_id])
    create index(:organization_widget_keys, [:organization_id, :status])
    create index(:organization_widget_keys, [:assistant_id])
    create index(:organization_widget_keys, [:replaced_by_id])

    create constraint(:organization_widget_keys, :organization_widget_keys_status_check,
             check: "status IN ('active', 'revoked')"
           )

    create constraint(:organization_widget_keys, :organization_widget_keys_token_prefix_check,
             check: "left(token_prefix, 12) = 'aap_org_wgt_'"
           )
  end
end
