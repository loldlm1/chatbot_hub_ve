defmodule AgenticAssistantPlatformVe.Repo.Migrations.ReplaceOpenrouterProviderStrategiesWithProfiles do
  use Ecto.Migration

  def up do
    replace_provider_strategy_constraint(~w(none weighted), "weighted", fn ->
      execute("""
      UPDATE widget_settings
      SET openrouter_provider_strategy = CASE openrouter_provider_strategy
        WHEN 'capability_only' THEN 'none'
        WHEN 'capability_throughput_price' THEN 'weighted'
        ELSE openrouter_provider_strategy
      END
      """)
    end)
  end

  def down do
    replace_provider_strategy_constraint(
      ~w(capability_only capability_throughput_price),
      "capability_throughput_price",
      fn ->
        execute("""
        UPDATE widget_settings
        SET openrouter_provider_strategy = CASE openrouter_provider_strategy
          WHEN 'none' THEN 'capability_only'
          WHEN 'weighted' THEN 'capability_throughput_price'
          ELSE openrouter_provider_strategy
        END
        """)
      end
    )
  end

  defp replace_provider_strategy_constraint(values, default, update_fun) do
    drop constraint(:widget_settings, :widget_settings_openrouter_provider_strategy_check)

    update_fun.()

    alter table(:widget_settings) do
      modify :openrouter_provider_strategy, :string, null: false, default: default
    end

    create constraint(:widget_settings, :widget_settings_openrouter_provider_strategy_check,
             check: "openrouter_provider_strategy in (#{quoted_values(values)})"
           )
  end

  defp quoted_values(values) do
    values
    |> Enum.map(&"'#{&1}'")
    |> Enum.join(", ")
  end
end
