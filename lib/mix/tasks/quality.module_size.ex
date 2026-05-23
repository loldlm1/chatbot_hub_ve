defmodule Mix.Tasks.Quality.ModuleSize do
  use Mix.Task

  @moduledoc """
  Reports oversized source files for Phase 34 quality-gate ratcheting.

  The task can run in report mode for existing debt or fail mode once module
  sizes are ready to become an enforced gate.
  """

  @shortdoc "Reports oversized source files"

  @default_dirs ["lib", "test", "config", "priv/repo/migrations"]
  @source_extensions [".ex", ".exs", ".heex"]
  @excluded_segments MapSet.new([
                       ".git",
                       "_build",
                       "deps",
                       "node_modules",
                       "priv/static",
                       "vendor"
                     ])

  @impl Mix.Task
  def run(args) do
    {opts, argv, invalid} =
      OptionParser.parse(args,
        strict: [
          warn: :integer,
          fail: :integer,
          mode: :string,
          root: :string,
          allow_over: :keep
        ],
        aliases: [w: :warn, f: :fail, m: :mode]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    mode = Keyword.get(opts, :mode, "report")

    unless mode in ["report", "fail"] do
      Mix.raise("--mode must be report or fail")
    end

    warn_threshold = Keyword.get(opts, :warn, 800)
    fail_threshold = Keyword.get(opts, :fail, 1_500)
    root = Keyword.get(opts, :root, File.cwd!())
    dirs = if argv == [], do: @default_dirs, else: argv
    allowed_over_paths = allowed_over_paths(opts)

    report =
      scan(root,
        dirs: dirs,
        warn_threshold: warn_threshold,
        fail_threshold: fail_threshold,
        allowed_over_paths: allowed_over_paths
      )

    print_report(report, mode)

    if mode == "fail" and report.failure_count > 0 do
      Mix.raise("#{report.failure_count} source file(s) exceed #{fail_threshold} lines")
    end
  end

  def scan(root, opts \\ []) do
    root = Path.expand(root)
    dirs = Keyword.get(opts, :dirs, @default_dirs)
    warn_threshold = Keyword.get(opts, :warn_threshold, 800)
    fail_threshold = Keyword.get(opts, :fail_threshold, 1_500)

    allowed_over_paths =
      opts
      |> Keyword.get(:allowed_over_paths, MapSet.new())
      |> normalize_allowed_over_paths()

    source_paths =
      dirs
      |> Enum.map(&Path.join(root, &1))
      |> Enum.flat_map(&source_files/1)
      |> Enum.uniq()

    entries =
      source_paths
      |> Enum.map(&source_entry(root, &1, warn_threshold, fail_threshold, allowed_over_paths))
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(&{-&1.lines, &1.path})

    %{
      root: root,
      warn_threshold: warn_threshold,
      fail_threshold: fail_threshold,
      scanned_count: length(source_paths),
      entries: Enum.filter(entries, &(&1.status in [:allowed, :warn, :fail])),
      allowed_count: Enum.count(entries, &(&1.status == :allowed)),
      warning_count: Enum.count(entries, &(&1.status == :warn)),
      failure_count: Enum.count(entries, &(&1.status == :fail))
    }
  end

  defp print_report(report, mode) do
    Mix.shell().info(
      "Module size report mode=#{mode} warn>=#{report.warn_threshold} fail>=#{report.fail_threshold}"
    )

    if report.entries == [] do
      Mix.shell().info("No source files exceed the warning threshold.")
    else
      Enum.each(report.entries, fn entry ->
        Mix.shell().info(
          "#{entry.status |> Atom.to_string() |> String.upcase()} #{entry.lines} #{entry.path}"
        )
      end)
    end

    Mix.shell().info(
      "summary scanned=#{report.scanned_count} allowed=#{report.allowed_count} warnings=#{report.warning_count} failures=#{report.failure_count}"
    )
  end

  defp source_files(path) do
    cond do
      File.regular?(path) ->
        if source_file?(path), do: [path], else: []

      File.dir?(path) and not excluded_path?(path) ->
        path
        |> File.ls!()
        |> Enum.flat_map(&source_files(Path.join(path, &1)))

      true ->
        []
    end
  end

  defp source_file?(path), do: Path.extname(path) in @source_extensions

  defp excluded_path?(path) do
    path
    |> Path.split()
    |> Enum.any?(&MapSet.member?(@excluded_segments, &1))
  end

  defp source_entry(root, path, warn_threshold, fail_threshold, allowed_over_paths) do
    lines = line_count(path)
    relative_path = Path.relative_to(path, root)

    cond do
      lines >= fail_threshold and MapSet.member?(allowed_over_paths, relative_path) ->
        %{path: relative_path, lines: lines, status: :allowed}

      lines >= fail_threshold ->
        %{path: relative_path, lines: lines, status: :fail}

      lines >= warn_threshold ->
        %{path: relative_path, lines: lines, status: :warn}

      true ->
        nil
    end
  end

  defp line_count(path) do
    path
    |> File.stream!([], :line)
    |> Enum.count()
  end

  defp allowed_over_paths(opts) do
    opts
    |> Keyword.get_values(:allow_over)
    |> normalize_allowed_over_paths()
  end

  defp normalize_allowed_over_paths(%MapSet{} = paths), do: paths

  defp normalize_allowed_over_paths(paths) do
    paths
    |> List.wrap()
    |> Enum.flat_map(fn
      value when is_binary(value) -> String.split(value, ",")
      values when is_list(values) -> values
      _value -> []
    end)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> MapSet.new()
  end
end
