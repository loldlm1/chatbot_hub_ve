defmodule Mix.Tasks.Quality.Baseline do
  use Mix.Task

  @moduledoc """
  Runs the broad quality tool suite in report-first mode.

  The task preserves each child command's exit status in the output while
  allowing existing baseline debt to be reviewed without blocking fast local
  handoff checks.
  """

  @shortdoc "Runs report-first quality checks"

  @checks [
    {"size", ["quality.module_size", "--mode", "report", "--warn", "800", "--fail", "1500"]},
    {"deps", ["deps.audit"]},
    {"security", ["sobelow", "--exit", "low"]},
    {"credo", ["credo", "--strict"]}
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [mode: :string, dry_run: :boolean],
        aliases: [m: :mode]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    mode = Keyword.get(opts, :mode, "report")

    unless mode in ["report", "fail"] do
      Mix.raise("--mode must be report or fail")
    end

    if Keyword.get(opts, :dry_run, false) do
      print_dry_run(mode)
    else
      run_checks(mode)
    end
  end

  defp print_dry_run(mode) do
    Mix.shell().info("Quality baseline mode=#{mode}")

    Enum.each(@checks, fn {name, args} ->
      Mix.shell().info("quality.#{name}: mix #{Enum.join(args, " ")}")
    end)
  end

  defp run_checks(mode) do
    Mix.shell().info("Quality baseline mode=#{mode}")

    results = Enum.map(@checks, &run_check/1)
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

  defp mix_executable do
    System.find_executable("mix") || Mix.raise("mix executable was not found")
  end
end
