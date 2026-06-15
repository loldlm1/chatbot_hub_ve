defmodule AgenticAssistantPlatformVe.Repo.Migrations.Phase46RemoveCerebrasLiveLlmRoutes do
  use Ecto.Migration

  @default_live_model "openai/gpt-oss-120b:free"
  @default_live_route "openrouter/openai/gpt-oss-120b:free"
  @removed_live_route "cerebras/gpt-oss-120b"

  @openrouter_live_models [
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

  @previous_live_models [@removed_live_route | @openrouter_live_models]

  def up do
    execute("""
    UPDATE widget_settings
    SET live_llm_model = '#{@default_live_model}'
    WHERE live_llm_model = '#{@removed_live_route}'
    """)

    execute("""
    UPDATE widget_settings
    SET live_llm_routes = (
      SELECT ARRAY(
        SELECT route
        FROM (
          SELECT DISTINCT ON (normalized_route)
            normalized_route AS route,
            ord
          FROM (
            SELECT
              CASE
                WHEN route = '#{@removed_live_route}' THEN '#{@default_live_route}'
                ELSE route
              END AS normalized_route,
              ord
            FROM unnest(live_llm_routes) WITH ORDINALITY AS routes(route, ord)
          ) normalized
          ORDER BY normalized_route, ord
        ) normalized_routes
        ORDER BY ord
      )
    )
    WHERE '#{@removed_live_route}' = ANY(live_llm_routes)
    """)

    replace_live_llm_model_check(@openrouter_live_models)
  end

  def down do
    replace_live_llm_model_check(@previous_live_models)
  end

  defp replace_live_llm_model_check(models) do
    drop constraint(:widget_settings, :widget_settings_live_llm_model_check)

    create constraint(:widget_settings, :widget_settings_live_llm_model_check,
             check: "live_llm_model in (#{quoted_models(models)})"
           )
  end

  defp quoted_models(models) do
    models
    |> Enum.map(&"'#{&1}'")
    |> Enum.join(", ")
  end
end
