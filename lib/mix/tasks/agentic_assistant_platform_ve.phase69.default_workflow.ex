defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultWorkflow do
  use Mix.Task

  @shortdoc "Verifies, activates, or disables the Phase 69 default workflow"

  @moduledoc """
  Verifies, activates, or disables the Phase 69 tenant storefront staging
  default workflow assignment.

      mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id ten_...
      mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id ten_... --activate
      mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id ten_... --verify-only
      mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id ten_... --disable

  The task defaults to `staging.assignment_default` and refuses production.
  Output contains only safe public identifiers, hashes, statuses, and reason
  codes.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants

  @environment "staging"
  @rollout_scope "assignment_default"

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
          verify_only: :boolean,
          disable: :boolean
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
      |> maybe_put(:disable, opts[:disable] == true)

    opts
    |> run_default_workflow()
    |> print_summary()
  end

  defp run_default_workflow(opts) do
    environment = Keyword.get(opts, :environment, @environment)
    rollout_scope = Keyword.get(opts, :rollout_scope, @rollout_scope)

    with :ok <- ensure_staging(environment),
         :ok <- ensure_default_scope(rollout_scope),
         {:ok, runtime_scope} <- runtime_scope(opts) do
      if Keyword.get(opts, :disable, false) do
        AgenticWorkflows.disable_default_storefront_workflow(runtime_scope,
          environment: environment,
          rollout_scope: rollout_scope
        )
      else
        AgenticWorkflows.ensure_default_storefront_workflow(runtime_scope,
          environment: environment,
          rollout_scope: rollout_scope,
          activate: Keyword.get(opts, :activate, false),
          verify_only: Keyword.get(opts, :verify_only, false)
        )
      end
    end
  end

  defp runtime_scope(opts) do
    case Keyword.get(opts, :tenant_public_id) do
      public_id when is_binary(public_id) and public_id != "" ->
        case Tenants.get_tenant_by_public_id(public_id) do
          nil -> {:error, :tenant_not_found}
          tenant -> RuntimeScope.from_tenant(tenant)
        end

      _missing ->
        {:error, :tenant_public_id_required}
    end
  end

  defp print_summary({:ok, summary}) when is_map(summary) do
    IO.puts("Phase 69 default workflow summary:")
    IO.puts("  tenant.public_id: #{summary.tenant_public_id}")
    IO.puts("  assistant.public_id: #{summary.assistant_public_id}")
    IO.puts("  workflow.key: #{summary.workflow_key}")
    IO.puts("  workflow.public_id: #{summary.workflow_public_id}")
    IO.puts("  workflow_version.public_id: #{summary.workflow_version_public_id}")
    IO.puts("  assignment.public_id: #{summary.assignment_public_id || "none"}")
    IO.puts("  assignment.status: #{summary.assignment_status}")
    IO.puts("  environment: #{summary.environment}")
    IO.puts("  rollout_scope: #{summary.rollout_scope}")
    IO.puts("  graph_hash: #{summary.graph_hash}")
    IO.puts("  sidecar_hash: #{summary.sidecar_hash}")
    IO.puts("  compiled_hash: #{summary.compiled_hash}")

    :ok
  end

  defp print_summary({:error, reason}) do
    Mix.raise("Phase 69 default workflow failed: #{inspect(reason)}")
  end

  defp ensure_staging(@environment), do: :ok
  defp ensure_staging(_environment), do: {:error, :unsupported_environment}

  defp ensure_default_scope(@rollout_scope), do: :ok
  defp ensure_default_scope(_rollout_scope), do: {:error, :unsupported_default_scope}

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
