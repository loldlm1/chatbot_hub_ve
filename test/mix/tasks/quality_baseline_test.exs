defmodule Mix.Tasks.QualityBaselineTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @task "quality.baseline"

  test "dry run lists report-first quality checks without executing them" do
    output =
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--mode", "report", "--suite", "fast", "--dry-run"])
      end)

    assert output =~ "Quality baseline mode=report suite=fast"
    assert output =~ "quality.size: mix quality.module_size --mode report --warn 800 --fail 1500"
    assert output =~ "quality.deps: mix deps.audit"
    assert output =~ "quality.security: mix sobelow --exit low"
    assert output =~ "quality.credo: mix credo --strict"
    refute output =~ "quality.dialyzer"
    refute output =~ "quality.docs"
  end

  test "dry run includes slow checks in the full suite" do
    output =
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--mode", "report", "--suite", "full", "--dry-run"])
      end)

    assert output =~ "Quality baseline mode=report suite=full"
    assert output =~ "quality.dialyzer: mix dialyzer"
    assert output =~ "quality.docs: mix doctor --raise"
  end

  test "rejects unsupported modes" do
    assert_raise Mix.Error, ~r/--mode must be report or fail/, fn ->
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--mode", "unknown", "--dry-run"])
      end)
    end
  end

  test "rejects unsupported suites" do
    assert_raise Mix.Error, ~r/--suite must be fast or full/, fn ->
      capture_io(fn ->
        Mix.Task.rerun(@task, ["--suite", "unknown", "--dry-run"])
      end)
    end
  end
end
