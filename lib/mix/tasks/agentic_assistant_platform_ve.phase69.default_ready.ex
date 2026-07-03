defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase69.DefaultReady do
  use Mix.Task

  @shortdoc "Verifies or seals Phase 69 default readiness"

  @moduledoc """
  Verifies or records the Phase 69 default readiness seal for one tenant
  storefront staging default assignment.

      mix agentic_assistant_platform_ve.phase69.default_ready --tenant-public-id ten_...
      mix agentic_assistant_platform_ve.phase69.default_ready --tenant-public-id ten_... --seal

  The task defaults to `staging.assignment_default` and refuses production.
  Output contains only safe public identifiers, hashes, statuses, counts, and
  reason codes.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants

  @environment "staging"
  @rollout_scope "assignment_default"
  @surface "storefront"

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
          seal: :boolean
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
      |> maybe_put(:seal, opts[:seal] == true)

    opts
    |> run_default_ready()
    |> print_summary()
  end

  defp run_default_ready(opts) do
    environment = Keyword.get(opts, :environment, @environment)
    rollout_scope = Keyword.get(opts, :rollout_scope, @rollout_scope)

    with :ok <- ensure_staging(environment),
         :ok <- ensure_default_scope(rollout_scope),
         {:ok, runtime_scope} <- runtime_scope(opts),
         {:ok, assignment} <-
           AgenticWorkflows.active_assignment_summary(runtime_scope, @surface, environment,
             rollout_scope: rollout_scope
           ) do
      assignment =
        AgenticAssistantPlatformVe.Repo.preload(assignment, [:workflow, :workflow_version])

      readiness_opts = Keyword.take(opts, [:min_default_turns, :max_observation_records])

      if Keyword.get(opts, :seal, false) do
        AgenticWorkflows.record_default_readiness(
          runtime_scope,
          assignment.workflow,
          assignment.workflow_version,
          readiness_opts
        )
      else
        AgenticWorkflows.default_readiness_summary(
          runtime_scope,
          assignment.workflow,
          assignment.workflow_version,
          readiness_opts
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
    assignment = safe_map(summary["assignment"])
    gate = safe_map(summary["deterministic_gate"])
    live_eval = safe_map(summary["live_provider_eval"])
    observation = safe_map(summary["observation"])
    seal = safe_map(summary["readiness_seal"])
    rollback = safe_map(summary["rollback_review"])
    counts = safe_map(summary["counts"])

    IO.puts("Phase 69 default readiness summary:")
    IO.puts("  readiness.status: #{summary["readiness_status"]}")
    IO.puts("  readiness.preflight: #{summary["preflight_status"]}")
    IO.puts("  readiness.seal: #{seal["status"] || "missing"}")
    IO.puts("  default.scope: #{summary["environment"]}.#{summary["rollout_scope"]}")
    IO.puts("  workflow.public_id: #{summary["workflow_public_id"]}")
    IO.puts("  workflow_version.public_id: #{summary["workflow_version_public_id"]}")

    IO.puts(
      "  assignment.public_id: #{summary["assignment_public_id"] || assignment["assignment_public_id"] || "none"}"
    )

    IO.puts("  assignment.status: #{assignment["status"] || "missing"}")
    IO.puts("  deterministic_gate.status: #{gate["status"] || "missing"}")
    IO.puts("  live_eval.status: #{live_eval["status"] || "missing"}")
    IO.puts("  live_eval.public_id: #{live_eval["eval_run_public_id"] || "none"}")
    IO.puts("  observation.status: #{observation["status"] || "missing"}")
    IO.puts("  observation.default_turns: #{counts["default_turn_count"] || 0}")
    IO.puts("  rollback.recommendation: #{rollback["recommendation"] || "unknown"}")
    IO.puts("  graph_hash: #{summary["graph_hash"]}")
    IO.puts("  sidecar_hash: #{summary["sidecar_hash"]}")
    IO.puts("  compiled_hash: #{summary["compiled_hash"]}")

    :ok
  end

  defp print_summary({:error, {:default_not_ready, summary}}) do
    print_summary({:ok, summary})
    Mix.raise("Phase 69 default readiness failed: default_not_ready")
  end

  defp print_summary({:error, reason}) do
    Mix.raise("Phase 69 default readiness failed: #{inspect(reason)}")
  end

  defp ensure_staging(@environment), do: :ok
  defp ensure_staging(_environment), do: {:error, :unsupported_environment}

  defp ensure_default_scope(@rollout_scope), do: :ok
  defp ensure_default_scope(_rollout_scope), do: {:error, :unsupported_default_scope}

  defp safe_map(value) when is_map(value), do: value
  defp safe_map(_value), do: %{}

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
