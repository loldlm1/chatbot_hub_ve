defmodule Mix.Tasks.Quality.Baseline do
  use Mix.Task

  @moduledoc """
  Runs the broad quality tool suite in report-first mode.

  The task preserves each child command's exit status in the output while
  allowing existing baseline debt to be reviewed without blocking fast local
  handoff checks.
  """

  @shortdoc "Runs report-first quality checks"

  @fast_checks [
    {"size", ["quality.module_size", "--mode", "report", "--warn", "800", "--fail", "1500"]},
    {"deps", ["deps.audit"]},
    {"security", ["sobelow", "--exit", "low"]},
    {"credo", ["credo", "--strict"]}
  ]

  @full_checks @fast_checks ++
                 [
                   {"dialyzer", ["dialyzer"]},
                   {"docs", ["doctor", "--raise"]}
                 ]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [mode: :string, suite: :string, dry_run: :boolean],
        aliases: [m: :mode]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    mode = Keyword.get(opts, :mode, "report")
    suite = Keyword.get(opts, :suite, "fast")

    unless mode in ["report", "fail"] do
      Mix.raise("--mode must be report or fail")
    end

    unless suite in ["fast", "full"] do
      Mix.raise("--suite must be fast or full")
    end

    checks = checks_for_suite(suite)

    if Keyword.get(opts, :dry_run, false) do
      print_dry_run(mode, suite, checks)
    else
      run_checks(mode, suite, checks)
    end
  end

  defp print_dry_run(mode, suite, checks) do
    Mix.shell().info("Quality baseline mode=#{mode} suite=#{suite}")

    Enum.each(checks, fn {name, args} ->
      Mix.shell().info("quality.#{name}: mix #{Enum.join(args, " ")}")
    end)
  end

  defp run_checks(mode, suite, checks) do
    Mix.shell().info("Quality baseline mode=#{mode} suite=#{suite}")

    results = Enum.map(checks, &run_check/1)
    failed = Enum.reject(results, &(&1.status == 0))

    Mix.shell().info(
      "quality summary total=#{length(results)} passed=#{length(results) - length(failed)} failed=#{length(failed)}"
    )

    Enum.each(failed, fn result ->
      Mix.shell().info("quality.#{result.name}=failed exit_status=#{result.status}")
    end)

    cond do
      failed == [] ->
        :ok

      mode == "fail" ->
        Mix.raise("#{length(failed)} quality check(s) failed")

      true ->
        Mix.shell().info("Report mode: existing quality findings were recorded without failing.")
    end
  end

  defp run_check({name, args}) do
    Mix.shell().info("")
    Mix.shell().info("==> quality.#{name}: mix #{Enum.join(args, " ")}")

    {_output, status} =
      System.cmd(mix_executable(), args,
        cd: File.cwd!(),
        env: [{"MIX_ENV", Atom.to_string(Mix.env())}],
        into: IO.stream(:stdio, :line),
        stderr_to_stdout: true
      )

    Mix.shell().info("<== quality.#{name}: exit_status=#{status}")
    %{name: name, status: status}
  end

  defp checks_for_suite("full"), do: @full_checks
  defp checks_for_suite(_suite), do: @fast_checks

  defp mix_executable do
    System.find_executable("mix") || Mix.raise("mix executable was not found")
  end
end
