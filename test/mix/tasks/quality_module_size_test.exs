defmodule Mix.Tasks.QualityModuleSizeTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @task "quality.module_size"

  test "reports files over warning and failure thresholds" do
    root = temporary_root()
    write_lines(root, "lib/small.ex", 2)
    write_lines(root, "lib/warning.ex", 4)
    write_lines(root, "lib/failure.ex", 6)
    write_lines(root, "deps/ignored.ex", 20)

    output =
      capture_io(fn ->
        Mix.Task.rerun(@task, [
          "--root",
          root,
          "--warn",
          "3",
          "--fail",
          "5",
          "--mode",
          "report"
        ])
      end)

    assert output =~ "WARN 4 lib/warning.ex"
    assert output =~ "FAIL 6 lib/failure.ex"
    assert output =~ "summary scanned=3 allowed=0 warnings=1 failures=1"
    refute output =~ "ignored.ex"
  end

  test "allows documented over-threshold files in fail mode" do
    root = temporary_root()
    write_lines(root, "lib/allowed.ex", 6)
    write_lines(root, "lib/warning.ex", 4)

    output =
      capture_io(fn ->
        Mix.Task.rerun(@task, [
          "--root",
          root,
          "--warn",
          "3",
          "--fail",
          "5",
          "--mode",
          "fail",
          "--allow-over",
          "lib/allowed.ex"
        ])
      end)

    assert output =~ "ALLOWED 6 lib/allowed.ex"
    assert output =~ "WARN 4 lib/warning.ex"
    assert output =~ "summary scanned=2 allowed=1 warnings=1 failures=0"
  end

  test "raises in fail mode when files exceed the failure threshold" do
    root = temporary_root()
    write_lines(root, "lib/failure.ex", 6)

    assert_raise Mix.Error, ~r/1 source file\(s\) exceed 5 lines/, fn ->
      capture_io(fn ->
        Mix.Task.rerun(@task, [
          "--root",
          root,
          "--warn",
          "3",
          "--fail",
          "5",
          "--mode",
          "fail"
        ])
      end)
    end
  end

  defp temporary_root do
    root =
      Path.join(System.tmp_dir!(), "quality-module-size-#{System.unique_integer([:positive])}")

    File.rm_rf!(root)
    File.mkdir_p!(root)
    root
  end

  defp write_lines(root, path, count) do
    target = Path.join(root, path)
    File.mkdir_p!(Path.dirname(target))
    File.write!(target, String.duplicate("line\n", count))
  end
end
