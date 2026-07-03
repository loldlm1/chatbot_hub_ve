defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase68.LiveEval do
  use Mix.Task

  @shortdoc "Runs or verifies the Phase 68 live-provider readiness eval"

  @moduledoc """
  Verifies or runs the Phase 68 live-provider readiness eval for one tenant
  storefront staging canary scope.

      mix agentic_assistant_platform_ve.phase68.live_eval --tenant-public-id ten_...
      mix agentic_assistant_platform_ve.phase68.live_eval --tenant-public-id ten_... --run
      mix agentic_assistant_platform_ve.phase68.live_eval --tenant-public-id ten_... --environment staging --rollout-scope assignment_canary --run

  The task defaults to verify-only behavior. It runs live LLM attempts only when
  `--run` is supplied. Output contains only safe public identifiers, hashes,
  statuses, counts, and reason codes.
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
          max_cases: :integer,
          run: :boolean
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
      |> maybe_put(:max_cases, opts[:max_cases])
      |> maybe_put(:run, opts[:run] == true)

    opts
    |> AgenticAssistantPlatformVe.Seeds.phase68_live_eval()
    |> AgenticAssistantPlatformVe.Seeds.print_phase68_live_eval_summary()
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
