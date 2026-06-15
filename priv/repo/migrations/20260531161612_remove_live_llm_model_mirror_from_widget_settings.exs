defmodule AgenticAssistantPlatformVe.Repo.Migrations.RemoveLiveLlmModelMirrorFromWidgetSettings do
  use Ecto.Migration

  @default_routes [
    "openrouter/openai/gpt-5.4-nano",
    "openrouter/openai/gpt-oss-120b",
    "openrouter/openai/gpt-oss-20b",
    "openrouter/deepseek/deepseek-v4-flash",
    "openrouter/minimax/minimax-m2.7",
    "openrouter/google/gemini-3.1-flash-lite",
    "openrouter/google/gemma-4-26b-a4b-it",
    "openrouter/google/gemma-4-31b-it"
  ]

  @rollback_default_model "openai/gpt-5.4-nano"

  @rollback_live_models [
    "deepseek/deepseek-v4-flash",
    "google/gemini-3.1-flash-lite",
    "google/gemma-4-26b-a4b-it",
    "google/gemma-4-26b-a4b-it:free",
    "google/gemma-4-31b-it",
    "minimax/minimax-m2.7",
    "nvidia/nemotron-nano-9b-v2:free",
    "openai/gpt-5.4-nano",
    "openai/gpt-oss-20b",
    "openai/gpt-oss-20b:free",
    "openai/gpt-oss-120b",
    "openai/gpt-oss-120b:free"
  ]

  def up do
    execute("""
    UPDATE widget_settings
    SET live_llm_routes = COALESCE(
      NULLIF(
        ARRAY(
          SELECT route_id
          FROM (
            SELECT DISTINCT ON (route_id)
              route_id,
              ord
            FROM unnest(COALESCE(live_llm_routes, ARRAY[]::text[]))
              WITH ORDINALITY AS routes(raw_route, ord)
            JOIN (
              SELECT 'openrouter/' || model_id AS route_id
              FROM open_router_models
              WHERE status = 'validated' AND enabled = TRUE
            ) selectable ON selectable.route_id = routes.raw_route
            ORDER BY route_id, ord
          ) deduped_routes
          ORDER BY ord
        ),
        ARRAY[]::text[]
      ),
      (
        SELECT COALESCE(
          array_agg('openrouter/' || model_id ORDER BY catalog_position, model_id),
          #{postgres_text_array(@default_routes)}
        )
        FROM open_router_models
        WHERE status = 'validated' AND enabled = TRUE
      )
    )
    """)

    execute("""
    ALTER TABLE widget_settings
    ALTER COLUMN live_llm_routes SET DEFAULT #{postgres_text_array(@default_routes)}
    """)

    drop constraint(:widget_settings, :widget_settings_live_llm_model_check)

    alter table(:widget_settings) do
      remove :live_llm_model
    end
  end

  def down do
    alter table(:widget_settings) do
      add :live_llm_model, :string, null: false, default: @rollback_default_model
    end

    execute("""
    UPDATE widget_settings
    SET live_llm_model =
      CASE
        WHEN array_length(live_llm_routes, 1) >= 1
          AND regexp_replace(live_llm_routes[1], '^openrouter/', '') IN (#{quoted_values(@rollback_live_models)})
        THEN regexp_replace(live_llm_routes[1], '^openrouter/', '')
        ELSE '#{@rollback_default_model}'
      END
    """)

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check: "live_llm_model in (#{quoted_values(@rollback_live_models)})"
           )

    execute("""
    ALTER TABLE widget_settings
    ALTER COLUMN live_llm_routes SET DEFAULT ARRAY['openrouter/openai/gpt-oss-120b:free']::text[]
    """)
  end

  defp postgres_text_array(values) do
    values
    |> Enum.map(&quote_value/1)
    |> Enum.join(", ")
    |> then(&"ARRAY[#{&1}]::text[]")
  end

  defp quoted_values(values) do
    values
    |> Enum.map(&quote_value/1)
    |> Enum.join(", ")
  end

  defp quote_value(value) do
    "'#{String.replace(value, "'", "''")}'"
  end
end
