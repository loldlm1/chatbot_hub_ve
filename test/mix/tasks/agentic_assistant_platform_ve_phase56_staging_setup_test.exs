defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase56.StagingSetupTest do
  use AgenticAssistantPlatformVe.DataCase, async: false

  import ExUnit.CaptureIO

  test "prints a safe Phase 56 staging summary by default" do
    output =
      capture_io(fn ->
        Mix.Task.rerun("agentic_assistant_platform_ve.phase56.staging_setup", [
          "--origin",
          "https://phase56-task.example.com",
          "--tenant-name",
          "Phase 56 Task Store",
          "--source-store-id",
          "phase56-task-store",
          "--base-url",
          "https://phase56-task-store.example.com/",
          "--public-storefront-base-url",
          "https://public.phase56-task-store.example.com/ve/es/"
        ])
      end)

    assert output =~ "Phase 56 staging setup summary:"
    assert output =~ "tenant.name: Phase 56 Task Store"
    assert output =~ "tenant.origin: https://phase56-task.example.com"
    assert output =~ "connection.provider: spree_store_ve"
    assert output =~ "connection.source_store_id: phase56-task-store"
    assert output =~ "connection.base_url: https://phase56-task-store.example.com"

    assert output =~
             "connection.public_storefront_base_url: https://public.phase56-task-store.example.com/ve/es"

    assert output =~ "connection.credential_source: runtime_env_var"
    assert output =~ "widget_token.status: not_generated"
    assert output =~ "integration_token.status: not_generated"
    assert output =~ "widget_token.raw_token: not generated"
    assert output =~ "integration_token.raw_token: not generated"
    refute output =~ "aapv_wgt_"
    refute output =~ "aapv_int_"
  end

  test "rejects invalid options" do
    assert_raise Mix.Error, ~r/Invalid options/, fn ->
      Mix.Task.rerun("agentic_assistant_platform_ve.phase56.staging_setup", ["--unknown"])
    end
  end
end
