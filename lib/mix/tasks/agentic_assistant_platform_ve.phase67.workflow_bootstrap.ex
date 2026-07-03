defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase67.WorkflowBootstrap do
  use Mix.Task

  @shortdoc "Bootstraps the Phase 67 planned_tool_answer workflow assignment"

  @moduledoc """
  Creates or verifies the Phase 67 `planned_tool_answer` workflow template for
  one tenant storefront staging scope.

      mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id ten_...
      mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id ten_... --activate
      mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id ten_... --verify-only
      mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id ten_... --environment staging --rollout-scope assignment_live

  The task prints only safe public identifiers, hashes, statuses, and reason
  codes. It never prints raw tokens, credentials, prompts, customer messages,
  provider payloads, tool payloads, or hidden reasoning.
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
          activate: :boolean,
          verify_only: :boolean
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
      |> maybe_put(:activate, opts[:activate] == true)
      |> maybe_put(:verify_only, opts[:verify_only] == true)

    opts
    |> AgenticAssistantPlatformVe.Seeds.phase67_workflow_bootstrap()
    |> AgenticAssistantPlatformVe.Seeds.print_phase67_workflow_bootstrap_summary()
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
