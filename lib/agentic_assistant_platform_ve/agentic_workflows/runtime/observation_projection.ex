defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.ObservationProjection do
  @moduledoc """
  Safe Phase 68 canary observation projection from existing runtime records.

  The projection intentionally returns public IDs, hashes, statuses, counts, and
  bounded reason codes only. It does not persist anything by itself.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Assignment
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.EvalRun
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitch
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Audit.Event
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.Attempt

  @adoption_action "runtime.agentic_workflow.adoption"
  @live_eval_suite_ref "workflow_eval.planned_tool_answer.live_provider_readiness_v1"
  @live_eval_runner "live_provider_readiness"
  @default_min_canary_turns 10
  @default_max_records 500

  @audit_keys ~w(
    runtime_default
    runtime_source
    workflow_public_id
    workflow_version_public_id
    assistant_public_id
    assignment_public_id
    assistant_surface
    environment
    rollout_scope
    graph_hash
    sidecar_hash
    compiled_hash
    assignment
    deterministic_gate
    live_provider_eval
    kill_switch
    thresholds
    observation
    counts
    reason_counts
    rollback_review
  )

  def build(repo, owner_attrs, assistant, workflow, version, opts \\ [])

  def build(
        repo,
        owner_attrs,
        %Assistant{} = assistant,
        %Workflow{} = workflow,
        %WorkflowVersion{} = version,
        opts
      ) do
    with :ok <- ensure_tenant_owner(owner_attrs) do
      surface = string_option(opts, :assistant_surface, "storefront")
      environment = string_option(opts, :environment, "staging")
      rollout_scope = string_option(opts, :rollout_scope, "assignment_canary")
      min_observed_turns = min_observed_turns(opts, rollout_scope)
      max_records = max_records(opts)

      assignment =
        active_assignment(
          repo,
          owner_attrs,
          assistant.id,
          workflow,
          version,
          surface,
          environment,
          rollout_scope
        )

      gate_decision =
        latest_gate_decision(
          repo,
          owner_attrs,
          assistant.id,
          workflow,
          version,
          surface,
          environment,
          rollout_scope
        )

      live_eval =
        latest_live_eval(
          repo,
          owner_attrs,
          assistant.id,
          workflow,
          version,
          surface,
          environment,
          rollout_scope
        )

      kill_switch =
        active_kill_switch(repo, owner_attrs, assistant.id, surface, environment, rollout_scope)

      counts =
        counts(
          repo,
          owner_attrs,
          assignment,
          version,
          surface,
          environment,
          rollout_scope,
          max_records
        )

      observation =
        observation_projection(
          counts,
          min_observed_turns,
          gate_decision,
          live_eval,
          version,
          kill_switch,
          assignment,
          rollout_scope
        )

      summary =
        %{
          "runtime_default" => runtime_default(rollout_scope),
          "runtime_source" => runtime_source(rollout_scope),
          "workflow_public_id" => workflow.public_id,
          "workflow_version_public_id" => version.public_id,
          "assistant_public_id" => assistant.public_id,
          "assignment_public_id" => public_id(assignment),
          "assistant_surface" => surface,
          "environment" => environment,
          "rollout_scope" => rollout_scope,
          "graph_hash" => version.graph_hash,
          "sidecar_hash" => version.sidecar_hash,
          "compiled_hash" => version.compiled_hash,
          "assignment" => assignment_projection(assignment),
          "deterministic_gate" => gate_projection(gate_decision),
          "live_provider_eval" => live_eval_projection(live_eval, version),
          "kill_switch" => kill_switch_projection(kill_switch),
          "thresholds" => %{
            threshold_key(rollout_scope) => min_observed_turns,
            "provider_error_threshold" => int_option(opts, :provider_error_threshold, 3),
            "schema_failure_threshold" => int_option(opts, :schema_failure_threshold, 1)
          },
          "observation" => observation,
          "counts" => counts["totals"],
          "reason_counts" => counts["reason_counts"]
        }
        |> reject_empty()

      if ArtifactSafety.safe?(summary) do
        {:ok, summary}
      else
        {:error, :unsafe_observation_metadata}
      end
    end
  end

  def build(_repo, _owner_attrs, _assistant, _workflow, _version, _opts),
    do: {:error, :not_found}

  def audit_metadata(summary) when is_map(summary) do
    summary
    |> Map.take(@audit_keys)
    |> reject_empty()
  end

  def audit_metadata(_summary), do: %{}

  defp active_assignment(
         repo,
         owner_attrs,
         assistant_id,
         workflow,
         version,
         surface,
         environment,
         rollout_scope
       ) do
    Assignment
    |> scoped_owner(owner_attrs)
    |> where([assignment], assignment.assistant_id == ^assistant_id)
    |> where([assignment], assignment.agentic_workflow_id == ^workflow.id)
    |> where([assignment], assignment.agentic_workflow_version_id == ^version.id)
    |> where([assignment], assignment.assistant_surface == ^surface)
    |> where([assignment], assignment.environment == ^environment)
    |> where([assignment], assignment.rollout_scope == ^rollout_scope)
    |> where([assignment], assignment.status == "active")
    |> order_by([assignment], desc: assignment.activated_at, desc: assignment.id)
    |> limit(1)
    |> repo.one()
  end

  defp latest_gate_decision(
         repo,
         owner_attrs,
         assistant_id,
         workflow,
         version,
         surface,
         environment,
         rollout_scope
       ) do
    GateDecision
    |> scoped_owner(owner_attrs)
    |> where([decision], decision.assistant_id == ^assistant_id)
    |> where([decision], decision.agentic_workflow_id == ^workflow.id)
    |> where([decision], decision.agentic_workflow_version_id == ^version.id)
    |> where([decision], decision.assistant_surface == ^surface)
    |> where([decision], decision.environment == ^environment)
    |> where([decision], decision.rollout_scope == ^rollout_scope)
    |> order_by([decision], desc: decision.inserted_at, desc: decision.id)
    |> limit(1)
    |> repo.one()
  end

  defp latest_live_eval(
         repo,
         owner_attrs,
         assistant_id,
         workflow,
         version,
         surface,
         environment,
         rollout_scope
       ) do
    EvalRun
    |> scoped_owner(owner_attrs)
    |> where([run], run.assistant_id == ^assistant_id)
    |> where([run], run.agentic_workflow_id == ^workflow.id)
    |> where([run], run.agentic_workflow_version_id == ^version.id)
    |> where([run], run.assistant_surface == ^surface)
    |> where([run], run.environment == ^environment)
    |> where([run], run.rollout_scope == ^rollout_scope)
    |> where([run], run.suite_ref == ^@live_eval_suite_ref)
    |> where([run], run.runner == ^@live_eval_runner)
    |> where([run], run.status == "completed")
    |> order_by([run], desc: run.inserted_at, desc: run.id)
    |> limit(1)
    |> repo.one()
  end

  defp active_kill_switch(repo, owner_attrs, assistant_id, surface, environment, rollout_scope) do
    KillSwitch
    |> scoped_owner(owner_attrs)
    |> where([kill_switch], kill_switch.assistant_id == ^assistant_id)
    |> where([kill_switch], kill_switch.assistant_surface == ^surface)
    |> where([kill_switch], kill_switch.environment == ^environment)
    |> where([kill_switch], kill_switch.rollout_scope == ^rollout_scope)
    |> where([kill_switch], kill_switch.status == "active")
    |> order_by([kill_switch], desc: kill_switch.set_at, desc: kill_switch.id)
    |> limit(1)
    |> repo.one()
  end

  defp counts(
         _repo,
         _owner_attrs,
         nil,
         _version,
         _surface,
         _environment,
         _rollout_scope,
         _max_records
       ) do
    %{
      "totals" => zero_counts(),
      "reason_counts" => %{}
    }
  end

  defp counts(
         repo,
         owner_attrs,
         %Assignment{} = assignment,
         version,
         _surface,
         environment,
         rollout_scope,
         max_records
       ) do
    step_query =
      assignment_step_query(owner_attrs, assignment, version, environment, rollout_scope)

    attempt_query =
      assignment_attempt_query(owner_attrs, assignment, version, environment, rollout_scope)

    step_metadata = bounded_metadata(repo, step_query, max_records)
    attempt_metadata = bounded_metadata(repo, attempt_query, max_records)

    adoption_metadata =
      adoption_metadata(
        repo,
        owner_attrs,
        assignment,
        version,
        environment,
        rollout_scope,
        max_records
      )

    all_metadata = step_metadata ++ attempt_metadata ++ adoption_metadata
    reason_counts = reason_counts(all_metadata)

    turn_count = distinct_turn_count(repo, step_query)

    totals =
      zero_counts()
      |> Map.merge(%{
        turn_count_key(rollout_scope) => turn_count,
        "workflow_step_count" => count(repo, step_query),
        "llm_attempt_count" => count(repo, attempt_query),
        "failed_llm_attempt_count" => failed_attempt_count(repo, attempt_query),
        "unsafe_runtime_metadata_count" => unsafe_metadata_count(all_metadata),
        "unsupported_workflow_shape_count" =>
          reason_count(reason_counts, ["unsupported_workflow", "unsupported_workflow_shape"]),
        "provider_error_count" => failed_workflow_step_count(repo, step_query),
        "schema_failure_count" =>
          reason_count(reason_counts, [
            "invalid_json",
            "schema_failure",
            "structured_output_schema_failure",
            "contract_failure"
          ]),
        "tool_authorization_failure_count" =>
          reason_count(reason_counts, ["tool_authorization_failure"]),
        "request_cap_breach_count" =>
          reason_count(reason_counts, ["provider_request_cap_exceeded", "request_cap_breach"]),
        "public_contract_regression_count" =>
          reason_count(reason_counts, ["public_contract_regression"])
      })

    %{"totals" => totals, "reason_counts" => reason_counts}
  end

  defp assignment_step_query(owner_attrs, assignment, version, environment, rollout_scope) do
    WorkflowStep
    |> scoped_runtime_record(owner_attrs)
    |> where_metadata_equals("workflow_runtime_source", "assignment")
    |> where_metadata_equals("assignment_public_id", assignment.public_id)
    |> where_metadata_equals("workflow_version_public_id", version.public_id)
    |> where_metadata_equals("environment", environment)
    |> where_metadata_equals("rollout_scope", rollout_scope)
  end

  defp assignment_attempt_query(owner_attrs, assignment, version, environment, rollout_scope) do
    Attempt
    |> scoped_runtime_record(owner_attrs)
    |> where_metadata_equals("workflow_runtime_source", "assignment")
    |> where_metadata_equals("assignment_public_id", assignment.public_id)
    |> where_metadata_equals("workflow_version_public_id", version.public_id)
    |> where_metadata_equals("environment", environment)
    |> where_metadata_equals("rollout_scope", rollout_scope)
  end

  defp adoption_metadata(
         repo,
         owner_attrs,
         assignment,
         version,
         environment,
         rollout_scope,
         max_records
       ) do
    Event
    |> scoped_event(owner_attrs)
    |> where([event], event.action == ^@adoption_action)
    |> where_metadata_equals("assignment_public_id", assignment.public_id)
    |> where_metadata_equals("workflow_version_public_id", version.public_id)
    |> where_metadata_equals("environment", environment)
    |> where_metadata_equals("rollout_scope", rollout_scope)
    |> order_by([event], desc: event.inserted_at, desc: event.id)
    |> limit(^max_records)
    |> select([event], event.metadata)
    |> repo.all()
  end

  defp bounded_metadata(repo, query, max_records) do
    query
    |> order_by([record], desc: record.inserted_at, desc: record.id)
    |> limit(^max_records)
    |> select([record], record.metadata)
    |> repo.all()
  end

  defp count(repo, query) do
    query
    |> exclude(:order_by)
    |> exclude(:limit)
    |> select([record], count(record.id))
    |> repo.one()
  end

  defp distinct_turn_count(repo, query) do
    query
    |> exclude(:order_by)
    |> exclude(:limit)
    |> select([step], count(step.chat_turn_id, :distinct))
    |> repo.one()
  end

  defp failed_attempt_count(repo, query) do
    query
    |> exclude(:order_by)
    |> exclude(:limit)
    |> where([attempt], attempt.status == "failed")
    |> select([attempt], count(attempt.id))
    |> repo.one()
  end

  defp failed_workflow_step_count(repo, query) do
    query
    |> exclude(:order_by)
    |> exclude(:limit)
    |> where([step], step.status == "failed")
    |> select([step], count(step.id))
    |> repo.one()
  end

  defp unsafe_metadata_count(metadata_rows) do
    Enum.count(metadata_rows, &(not ArtifactSafety.safe?(&1)))
  end

  defp reason_counts(metadata_rows) do
    metadata_rows
    |> Enum.flat_map(&metadata_reasons/1)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {reason, _count} -> reason end)
    |> Map.new()
  end

  defp metadata_reasons(metadata) when is_map(metadata) do
    scalar_reasons =
      metadata
      |> Map.take([
        "adoption_decision",
        "blocked_reason",
        "reason",
        "error_type",
        "contract_failure",
        "failure_category"
      ])
      |> Map.values()

    list_reasons =
      metadata
      |> Map.get("reason_codes", [])
      |> List.wrap()

    (scalar_reasons ++ list_reasons)
    |> Enum.map(&safe_reason/1)
    |> Enum.reject(&is_nil/1)
  end

  defp metadata_reasons(_metadata), do: []

  defp reason_count(reason_counts, reasons) do
    Enum.reduce(reasons, 0, fn reason, count -> count + Map.get(reason_counts, reason, 0) end)
  end

  defp observation_projection(
         counts,
         min_canary_turns,
         gate_decision,
         live_eval,
         version,
         kill_switch,
         assignment,
         rollout_scope
       ) do
    totals = counts["totals"]
    turn_count_key = turn_count_key(rollout_scope)
    min_turns_key = threshold_key(rollout_scope)

    status =
      cond do
        is_nil(assignment) ->
          "assignment_blocked"

        not is_nil(kill_switch) ->
          "assignment_blocked"

        gate_projection(gate_decision)["status"] != "passed" ->
          "assignment_blocked"

        live_eval_projection(live_eval, version)["status"] != "passed" ->
          "assignment_blocked"

        totals["unsafe_runtime_metadata_count"] > 0 ->
          "assignment_blocked"

        totals["unsupported_workflow_shape_count"] > 0 ->
          "assignment_blocked"

        totals[turn_count_key] >= min_canary_turns ->
          "assignment_observed"

        true ->
          "insufficient_sample"
      end

    %{
      "status" => status,
      turn_count_key => totals[turn_count_key],
      min_turns_key => min_canary_turns,
      "window_policy" => "operator_approved_shorter_staging_window"
    }
  end

  defp assignment_projection(%Assignment{} = assignment) do
    %{
      "status" => assignment.status,
      "assignment_public_id" => assignment.public_id,
      "activated_at" => iso8601(assignment.activated_at),
      "activation_reason" => assignment.activation_reason
    }
    |> reject_empty()
  end

  defp assignment_projection(nil), do: %{"status" => "missing"}

  defp gate_projection(%GateDecision{} = gate_decision) do
    status =
      cond do
        gate_decision.decision == "passed" and gate_decision.stale == false -> "passed"
        gate_decision.stale == true -> "stale"
        true -> "failed"
      end

    %{
      "status" => status,
      "gate_decision_public_id" => gate_decision.public_id,
      "decision" => gate_decision.decision,
      "reason_codes" => gate_decision.reason_codes || [],
      "stale" => gate_decision.stale
    }
    |> reject_empty()
  end

  defp gate_projection(nil), do: %{"status" => "missing"}

  defp live_eval_projection(%EvalRun{} = eval_run, version) do
    status =
      cond do
        not matching_hashes?(eval_run, version) -> "stale"
        eval_run.conclusion == "passed" -> "passed"
        true -> "failed"
      end

    %{
      "status" => status,
      "eval_run_public_id" => eval_run.public_id,
      "suite_ref" => eval_run.suite_ref,
      "runner" => eval_run.runner,
      "runner_version" => eval_run.runner_version,
      "conclusion" => eval_run.conclusion,
      "required_case_count" => eval_run.required_case_count,
      "passed_case_count" => eval_run.passed_case_count,
      "failed_case_count" => eval_run.failed_case_count,
      "blocked_case_count" => eval_run.blocked_case_count,
      "skipped_case_count" => eval_run.skipped_case_count
    }
    |> reject_empty()
  end

  defp live_eval_projection(nil, _version), do: %{"status" => "missing"}

  defp kill_switch_projection(%KillSwitch{} = kill_switch) do
    %{
      "active" => true,
      "kill_switch_public_id" => kill_switch.public_id,
      "reason_code" => kill_switch.reason_code,
      "set_at" => iso8601(kill_switch.set_at)
    }
    |> reject_empty()
  end

  defp kill_switch_projection(nil), do: %{"active" => false}

  defp matching_hashes?(%EvalRun{} = eval_run, %WorkflowVersion{} = version) do
    eval_run.graph_hash == version.graph_hash and
      eval_run.sidecar_hash == version.sidecar_hash and
      eval_run.compiled_hash == version.compiled_hash
  end

  defp zero_counts do
    %{
      "canary_turn_count" => 0,
      "default_turn_count" => 0,
      "workflow_step_count" => 0,
      "llm_attempt_count" => 0,
      "failed_llm_attempt_count" => 0,
      "unsafe_runtime_metadata_count" => 0,
      "unsupported_workflow_shape_count" => 0,
      "provider_error_count" => 0,
      "schema_failure_count" => 0,
      "tool_authorization_failure_count" => 0,
      "request_cap_breach_count" => 0,
      "public_contract_regression_count" => 0
    }
  end

  defp scoped_owner(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(query, [record], record.owner_scope_type == "tenant" and record.tenant_id == ^tenant_id)
  end

  defp scoped_runtime_record(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(
      query,
      [record],
      (is_nil(record.scope_type) or record.scope_type == "tenant") and
        record.tenant_id == ^tenant_id
    )
  end

  defp scoped_event(query, %{owner_scope_type: "tenant", tenant_id: tenant_id}) do
    where(query, [event], event.tenant_id == ^tenant_id)
  end

  defp where_metadata_equals(query, key, value) when is_binary(value) and value != "" do
    where(query, [record], fragment("?->>? = ?", record.metadata, ^key, ^value))
  end

  defp where_metadata_equals(query, _key, _value), do: query

  defp ensure_tenant_owner(%{owner_scope_type: "tenant", tenant_id: tenant_id})
       when is_integer(tenant_id),
       do: :ok

  defp ensure_tenant_owner(_owner_attrs), do: {:error, :unsupported_scope}

  defp min_canary_turns(opts), do: int_option(opts, :min_canary_turns, @default_min_canary_turns)

  defp min_default_turns(opts),
    do: int_option(opts, :min_default_turns, @default_min_canary_turns)

  defp min_observed_turns(opts, "assignment_default"), do: min_default_turns(opts)
  defp min_observed_turns(opts, _rollout_scope), do: min_canary_turns(opts)

  defp runtime_default("assignment_default"), do: "assignment_default"
  defp runtime_default(_rollout_scope), do: "static_default"

  defp runtime_source("assignment_default"), do: "assignment_default"
  defp runtime_source(_rollout_scope), do: "assignment_canary"

  defp turn_count_key("assignment_default"), do: "default_turn_count"
  defp turn_count_key(_rollout_scope), do: "canary_turn_count"

  defp threshold_key("assignment_default"), do: "min_default_turns"
  defp threshold_key(_rollout_scope), do: "min_canary_turns"

  defp max_records(opts), do: int_option(opts, :max_observation_records, @default_max_records)

  defp int_option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} -> int_value(value, default)
      :error -> default
    end
  end

  defp int_option(%{} = opts, key, default),
    do: opts |> Map.get(key, Map.get(opts, to_string(key), default)) |> int_value(default)

  defp int_option(_opts, _key, default), do: default

  defp int_value(value, _default) when is_integer(value), do: value

  defp int_value(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> default
    end
  end

  defp int_value(_value, default), do: default

  defp string_option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} -> normalize_string(value, default)
      :error -> default
    end
  end

  defp string_option(%{} = opts, key, default),
    do: opts |> Map.get(key, Map.get(opts, to_string(key), default)) |> normalize_string(default)

  defp string_option(_opts, _key, default), do: default

  defp normalize_string(value, _default) when is_binary(value), do: String.trim(value)

  defp normalize_string(value, _default) when is_atom(value),
    do: value |> Atom.to_string() |> String.trim()

  defp normalize_string(_value, default), do: default

  defp safe_reason(value) when is_binary(value) do
    value = String.slice(value, 0, 160)

    if String.match?(value, ~r/^[a-z][a-z0-9_.-]*$/), do: value
  end

  defp safe_reason(value) when is_atom(value), do: value |> Atom.to_string() |> safe_reason()
  defp safe_reason(_value), do: nil

  defp public_id(%{public_id: public_id}), do: public_id
  defp public_id(_record), do: nil

  defp iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp iso8601(%NaiveDateTime{} = datetime), do: NaiveDateTime.to_iso8601(datetime)
  defp iso8601(_datetime), do: nil

  defp reject_empty(map) do
    map
    |> Enum.reject(fn {_key, value} -> empty?(value) end)
    |> Map.new()
  end

  defp empty?(nil), do: true
  defp empty?(""), do: true
  defp empty?([]), do: true
  defp empty?(%{} = value), do: map_size(value) == 0
  defp empty?(_value), do: false
end
