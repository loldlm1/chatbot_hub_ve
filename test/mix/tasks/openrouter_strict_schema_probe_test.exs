defmodule Mix.Tasks.OpenrouterStrictSchemaProbeTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  test "prints a safe dry-run probe report" do
    scope = scope_fixture()

    widget_settings_fixture(scope,
      llm_mode: "live_openrouter",
      live_llm_routes: ["openrouter/openai/gpt-oss-120b"],
      live_llm_daily_attempt_limit: 10
    )

    output =
      capture_io(fn ->
        Mix.Task.rerun("openrouter.strict_schema_probe", [
          "--tenant-public-id",
          scope.tenant_public_id,
          "--phase",
          "planner",
          "--healing",
          "both",
          "--samples",
          "1"
        ])
      end)

    assert output =~ "# OpenRouter Strict Schema Probe"
    assert output =~ "tenant_public_id=#{scope.tenant_public_id}"
    assert output =~ "planned_attempts=2"
    assert output =~ "route=openrouter/openai/gpt-oss-120b"
    assert output =~ "plugin_ids=response-healing"
    assert output =~ "pass --execute to spend live OpenRouter requests"
    refute output =~ "Hola"
    refute output =~ "Responde una ayuda breve"
  end
end
