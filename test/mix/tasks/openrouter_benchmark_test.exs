defmodule Mix.Tasks.OpenrouterBenchmarkTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "supports dry-run without an API key" do
    output =
      capture_io(fn ->
        Mix.Task.rerun("openrouter.benchmark", ["--dry-run", "--limit", "1"])
      end)

    assert output =~ "[dry-run]"
    assert output =~ "estimated_cost_micros"
  end
end
