defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase54.StagingSetup do
  use Mix.Task

  @shortdoc "Sets up the explicit Phase 54 staging organization widget fixture"

  @moduledoc """
  Sets up the explicit Phase 54 staging organization/widget QA fixture.

      mix agentic_assistant_platform_ve.phase54.staging_setup
      mix agentic_assistant_platform_ve.phase54.staging_setup --origin http://82.39.186.26:34159 --reveal-token

  The default command does not generate or print a raw widget token. Pass
  `--reveal-token` only for a one-time staging handoff.
  """

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [
          origin: :string,
          organization_name: :string,
          reveal_token: :boolean
        ]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    opts =
      []
      |> maybe_put(:origin, opts[:origin])
      |> maybe_put(:organization_name, opts[:organization_name])
      |> maybe_put(:reveal_widget_token?, opts[:reveal_token] == true)

    opts
    |> AgenticAssistantPlatformVe.Seeds.phase54_staging_setup()
    |> AgenticAssistantPlatformVe.Seeds.print_phase54_staging_summary()
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
