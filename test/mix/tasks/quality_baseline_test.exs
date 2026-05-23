defmodule Mix.Tasks.QualityBaselineTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @task "quality.baseline"

  test "dry run lists report-first quality checks without executing them" do
    output =
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--mode", "report", "--dry-run"])
      end)

    assert output =~ "Quality baseline mode=report"
    assert output =~ "quality.size: mix quality.module_size --mode report --warn 800 --fail 1500"
    assert output =~ "quality.deps: mix deps.audit"
    assert output =~ "quality.security: mix sobelow --exit low"
    assert output =~ "quality.credo: mix credo --strict"
  end

  test "rejects unsupported modes" do
    assert_raise Mix.Error, ~r/--mode must be report or fail/, fn ->
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--mode", "unknown", "--dry-run"])
      end)
    end
  end
end
