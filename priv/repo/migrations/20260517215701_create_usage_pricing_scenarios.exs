defmodule AgenticAssistantPlatformVe.Repo.Migrations.CreateUsagePricingScenarios do
  use Ecto.Migration

  def up do
    create table(:usage_pricing_scenarios) do
      add :name, :string, null: false
      add :provider, :string, null: false
      add :model, :string, null: false
      add :currency, :string, null: false, default: "USD"
      add :input_micros_per_million, :integer, null: false
      add :output_micros_per_million, :integer, null: false
      add :margin_benefit_percent, :integer, null: false, default: 50
      add :active, :boolean, null: false, default: false
      add :metadata, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create unique_index(:usage_pricing_scenarios, [:name])

    create unique_index(:usage_pricing_scenarios, [:provider, :model],
             where: "active",
             name: :usage_pricing_scenarios_active_route_index
           )

    create constraint(:usage_pricing_scenarios, :usage_pricing_scenarios_nonnegative_check,
             check:
               "input_micros_per_million >= 0 AND output_micros_per_million >= 0 AND margin_benefit_percent >= 0"
           )

    execute("""
    INSERT INTO usage_pricing_scenarios
      (name, provider, model, currency, input_micros_per_million,
       output_micros_per_million, margin_benefit_percent, active,
       metadata, inserted_at, updated_at)
    VALUES
      ('Cerebras GPT OSS 120B current', 'cerebras', 'gpt-oss-120b', 'USD', 250000, 690000, 50, TRUE, '{}'::jsonb, NOW(), NOW()),
      ('OpenRouter GPT OSS 120B', 'openrouter', 'openai/gpt-oss-120b', 'USD', 39000, 180000, 50, TRUE, '{}'::jsonb, NOW(), NOW()),
      ('OpenRouter GPT OSS 20B', 'openrouter', 'openai/gpt-oss-20b', 'USD', 30000, 140000, 50, TRUE, '{}'::jsonb, NOW(), NOW()),
      ('OpenRouter Gemma 4 26B A4B IT', 'openrouter', 'google/gemma-4-26b-a4b-it', 'USD', 60000, 330000, 50, TRUE, '{}'::jsonb, NOW(), NOW()),
      ('OpenRouter Gemma 4 31B IT', 'openrouter', 'google/gemma-4-31b-it', 'USD', 130000, 380000, 50, TRUE, '{}'::jsonb, NOW(), NOW())
    """)
  end

  def down do
    drop table(:usage_pricing_scenarios)
  end
end
