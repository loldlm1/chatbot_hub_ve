defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultObserve do
  use Mix.Task

  @shortdoc "Prints the Phase 69 default observation summary"

  @moduledoc """
  Prints a safe Phase 69 default observation summary for one tenant storefront
  staging default scope.

      mix agentic_assistant_platform_ve.phase69.default_observe --tenant-public-id ten_...
      mix agentic_assistant_platform_ve.phase69.default_observe --tenant-public-id ten_... --audit
      mix agentic_assistant_platform_ve.phase69.default_observe --tenant-public-id ten_... --min-default-turns 10

  Output contains only safe public identifiers, hashes, counts, statuses, and
  reason codes. The task refuses production in Phase 69.
  """

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          environment: :string,
          rollout_scope: :string,
          min_default_turns: :integer,
          max_observation_records: :integer,
          audit: :boolean
        ]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    opts =
      []
      |> maybe_put(:tenant_public_id, opts[:tenant_public_id])
      |> maybe_put(:environment, opts[:environment])
      |> maybe_put(:rollout_scope, opts[:rollout_scope])
      |> maybe_put(:min_default_turns, opts[:min_default_turns])
      |> maybe_put(:max_observation_records, opts[:max_observation_records])
      |> maybe_put(:audit, opts[:audit] == true)

    opts
    |> AgenticAssistantPlatformVe.Seeds.phase69_default_observe()
    |> print_summary()
  end

  defp print_summary({:ok, _summary} = result) do
    AgenticAssistantPlatformVe.Seeds.print_phase69_default_observe_summary(result)
  end

  defp print_summary({:error, reason}) do
    Mix.raise("Phase 69 default observation failed: #{inspect(reason)}")
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
