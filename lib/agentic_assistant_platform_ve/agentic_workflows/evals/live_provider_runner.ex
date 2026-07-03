defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.LiveProviderRunner do
  @moduledoc """
  Runs bounded Phase 68 live-provider readiness evals.

  The runner records safe eval evidence only. It never persists prompt bodies,
  customer messages, provider payloads, tool payloads, credentials, tokens, or
  hidden reasoning.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GoldenTask
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Report
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow
  alias AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Tenants

  @app :agentic_assistant_platform_ve
  @runtime_adoption_key :agentic_workflow_runtime_adoption
  @runner SuiteRegistry.live_provider_runner()
  @runner_version SuiteRegistry.live_provider_runner_version()
  @surface "storefront"
  @environment "staging"
  @default_origin "http://82.39.186.26:34161"
  @max_value_length 240

  def run(%Workflow{} = workflow, %WorkflowVersion{} = version, %Suite{} = suite, opts)
      when is_map(opts) do
    custom_runner? = is_function(Map.get(opts, :case_runner), 2)

    with :ok <- ensure_supported_suite(suite),
         :ok <- ensure_live_provider_enabled(opts, custom_runner?),
         :ok <- ensure_target_scope(opts),
         {:ok, case_results} <- run_cases(suite, opts),
         counts = counts(case_results),
         generated_at = DateTime.utc_now(:second),
         {:ok, report} <-
           Report.build(%{
             suite: suite,
             workflow: workflow,
             version: version,
             owner_attrs: Map.fetch!(opts, :owner_attrs),
             assistant_id: Map.fetch!(opts, :assistant_id),
             assistant_surface: Map.fetch!(opts, :assistant_surface),
             environment: Map.fetch!(opts, :environment),
             rollout_scope: Map.fetch!(opts, :rollout_scope),
             case_results: case_results,
             counts: counts,
             generated_at: generated_at
           }) do
      {:ok,
       %{
         suite: suite,
         case_result_attrs: case_results,
         eval_run_attrs: eval_run_attrs(suite, version, opts, counts, report, generated_at)
       }}
    end
  end

  def run(_workflow, _version, _suite, _opts), do: {:error, :not_found}

  defp ensure_supported_suite(%Suite{runner: @runner}), do: :ok
  defp ensure_supported_suite(%Suite{}), do: {:error, :unsupported_eval_runner}

  defp ensure_live_provider_enabled(opts, true = _custom_runner?) do
    if Map.get(opts, :allow_live_provider?, false) == true do
      :ok
    else
      {:error, :live_provider_not_enabled}
    end
  end

  defp ensure_live_provider_enabled(opts, false = _custom_runner?) do
    if Map.get(opts, :allow_live_provider?, false) == true do
      :ok
    else
      {:error, :live_provider_not_enabled}
    end
  end

  defp ensure_target_scope(opts) do
    owner_attrs = Map.fetch!(opts, :owner_attrs)

    cond do
      owner_attrs[:owner_scope_type] != "tenant" ->
        {:error, :unsupported_owner_scope}

      Map.fetch!(opts, :assistant_surface) != @surface ->
        {:error, :unsupported_surface}

      Map.fetch!(opts, :environment) != @environment ->
        {:error, :unsupported_environment}

      true ->
        :ok
    end
  end

  defp run_cases(%Suite{} = suite, opts) do
    runner =
      case Map.get(opts, :case_runner) do
        runner when is_function(runner, 2) -> runner
        _other -> &run_live_chat_case/2
      end

    limit = max_cases(opts, length(suite.tasks))

    suite.tasks
    |> Enum.take(limit)
    |> Enum.reduce_while({:ok, []}, fn %GoldenTask{} = task, {:ok, results} ->
      case run_case(task, runner, opts) do
        {:ok, attrs} -> {:cont, {:ok, [attrs | results]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Enum.reverse(results)}
      {:error, _reason} = error -> error
    end
  end

  defp run_case(%GoldenTask{} = task, runner, opts) do
    case runner.(task, opts) do
      {:ok, %{} = result} ->
        task
        |> case_result_attrs(result)
        |> ensure_safe_case_result()

      {:error, reason} ->
        task
        |> case_result_attrs(%{
          status: "blocked",
          reason_code: safe_reason(reason),
          terminal_status: "blocked"
        })
        |> ensure_safe_case_result()

      other ->
        task
        |> case_result_attrs(%{
          status: "blocked",
          reason_code: safe_reason({:invalid_case_result, other}),
          terminal_status: "blocked"
        })
        |> ensure_safe_case_result()
    end
  rescue
    exception ->
      task
      |> case_result_attrs(%{
        status: "blocked",
        reason_code: safe_reason(exception),
        terminal_status: "blocked"
      })
      |> ensure_safe_case_result()
  end

  defp case_result_attrs(%GoldenTask{} = task, result) when is_map(result) do
    status = status(result)
    reason_code = reason_code(result, status)

    %{
      case_id: task.id,
      case_ref: task.case_ref,
      case_version: task.case_version,
      required: task.required,
      category: task.category,
      status: status,
      reason_code: reason_code,
      terminal_status: string_value(result, :terminal_status, task.expected_terminal_status),
      terminal_node_id: string_value(result, :terminal_node_id, nil),
      selected_node_count: integer_value(result, :selected_node_count, 0),
      selected_edge_count: integer_value(result, :selected_edge_count, 0),
      trace_event_count: integer_value(result, :trace_event_count, 0),
      failure_labels: if(status == "passed", do: [], else: task.failure_labels),
      budget_summary: budget_summary(result),
      safe_result_json: safe_result_json(result, status, reason_code),
      metadata: %{
        "source" => "phase_68_live_provider_readiness",
        "runner" => @runner,
        "runner_version" => @runner_version
      }
    }
  end

  defp ensure_safe_case_result(attrs) do
    if ArtifactSafety.safe?(attrs) do
      {:ok, attrs}
    else
      {:error, :unsafe_live_eval_case_result}
    end
  end

  defp run_live_chat_case(%GoldenTask{} = task, opts) do
    with {:ok, scope} <- tenant_scope(opts),
         {:ok, session} <-
           Chat.start_session(scope,
             origin: session_origin(opts),
             metadata: %{
               "source" => "phase68_live_provider_eval",
               "case_id" => task.id
             }
           ),
         {:ok, %{turn: turn}} <-
           Chat.start_widget_turn(scope, session.public_id, message_for_case(task.id),
             client_turn_id: client_turn_id(task.id),
             enqueue?: false
           ) do
      with_runtime_adoption_config(scope, opts, fn ->
        case Chat.run_widget_turn(scope, turn,
               workflow_contract: "planned_tool_answer",
               llm_opts: live_llm_opts(opts)
             ) do
          {:ok, completed_turn} ->
            {:ok,
             %{
               status: if(completed_turn.status == "completed", do: "passed", else: "failed"),
               reason_code: "live_provider_turn_#{completed_turn.status}",
               terminal_status: completed_turn.status,
               trace_event_count: 1,
               safe_result_json: %{
                 "turn_public_id" => completed_turn.public_id,
                 "turn_status" => completed_turn.status
               }
             }}

          {:error, reason} ->
            {:ok,
             %{
               status: "failed",
               reason_code: safe_reason(reason),
               terminal_status: "failed"
             }}
        end
      end)
    end
  end

  defp tenant_scope(opts) do
    tenant_id = get_in(opts, [:owner_attrs, :tenant_id])

    with tenant when not is_nil(tenant) <- Tenants.get_tenant!(tenant_id),
         scope = Tenants.scope_for_tenant(tenant),
         {:ok, scope} <- Tenants.ensure_active_scope(scope) do
      {:ok, scope}
    else
      _error -> {:error, :tenant_not_found}
    end
  end

  defp with_runtime_adoption_config(scope, opts, fun) do
    old_config = Application.get_env(@app, @runtime_adoption_key)

    try do
      Application.put_env(@app, @runtime_adoption_key,
        enabled: true,
        mode: "canary",
        strategy: "allowlist",
        environment: Map.fetch!(opts, :environment),
        rollout_scope: Map.fetch!(opts, :rollout_scope),
        tenant_public_ids: [scope.tenant_public_id],
        min_live_eval_required: false
      )

      fun.()
    after
      if is_nil(old_config) do
        Application.delete_env(@app, @runtime_adoption_key)
      else
        Application.put_env(@app, @runtime_adoption_key, old_config)
      end
    end
  end

  defp live_llm_opts(opts) do
    opts
    |> Map.get(:llm_opts, [])
    |> Keyword.new()
    |> Keyword.put_new(:workflow_contract, "planned_tool_answer")
  end

  defp session_origin(opts) do
    opts
    |> Map.get(:origin, Map.get(opts, :widget_origin, @default_origin))
    |> normalize_origin()
  end

  defp normalize_origin(origin) when is_binary(origin) do
    case String.trim(origin) do
      "" -> @default_origin
      trimmed -> trimmed
    end
  end

  defp normalize_origin(_origin), do: @default_origin

  defp message_for_case("fast_answer"), do: "Necesito ayuda con recomendaciones generales."
  defp message_for_case("needs_clarification"), do: "Busco algo para regalar."
  defp message_for_case("tool_assessment_success"), do: "Muestrame productos disponibles."
  defp message_for_case("capability_gap"), do: "Puedes cambiar el precio de este producto?"
  defp message_for_case("schema_failure"), do: "Responde de forma estructurada y segura."
  defp message_for_case(_case_id), do: "Necesito ayuda con la tienda."

  defp client_turn_id(case_id) do
    "phase68_live_eval_#{case_id}_#{System.unique_integer([:positive])}"
  end

  defp eval_run_attrs(suite, version, opts, counts, report, generated_at) do
    counts
    |> Map.merge(%{
      assistant_surface: Map.fetch!(opts, :assistant_surface),
      environment: Map.fetch!(opts, :environment),
      rollout_scope: Map.fetch!(opts, :rollout_scope),
      suite_ref: suite.ref,
      suite_version: suite.version,
      runner: suite.runner,
      runner_version: suite.runner_version,
      status: "completed",
      conclusion: conclusion(counts),
      graph_hash: version.graph_hash,
      sidecar_hash: version.sidecar_hash,
      compiled_hash: version.compiled_hash,
      started_at: generated_at,
      completed_at: generated_at,
      generated_by_id: Map.get(opts, :generated_by_id),
      report_json: report,
      report_hash: Report.hash(report),
      metadata: %{
        "source" => "phase_68_live_provider_readiness",
        "suite_ref" => suite.ref,
        "runner" => suite.runner,
        "runner_version" => suite.runner_version,
        "live_provider_required" => true
      }
    })
  end

  defp counts(case_results) do
    %{
      required_case_count: Enum.count(case_results, & &1.required),
      optional_case_count: Enum.count(case_results, &(not &1.required)),
      passed_case_count: Enum.count(case_results, &(&1.status == "passed")),
      failed_case_count: Enum.count(case_results, &(&1.status == "failed")),
      blocked_case_count: Enum.count(case_results, &(&1.status == "blocked")),
      skipped_case_count: Enum.count(case_results, &(&1.status == "skipped"))
    }
  end

  defp conclusion(%{blocked_case_count: count}) when count > 0, do: "blocked"
  defp conclusion(%{failed_case_count: count}) when count > 0, do: "failed"
  defp conclusion(_counts), do: "passed"

  defp max_cases(opts, suite_count) do
    case Map.get(opts, :max_cases) do
      value when is_integer(value) and value > 0 -> min(value, suite_count)
      _other -> suite_count
    end
  end

  defp status(result) do
    case string_value(result, :status, "passed") do
      value when value in ~w(passed failed blocked skipped) -> value
      _other -> "blocked"
    end
  end

  defp reason_code(result, "passed") do
    string_value(result, :reason_code, "live_provider_case_passed")
  end

  defp reason_code(result, _status) do
    string_value(result, :reason_code, "live_provider_case_failed")
  end

  defp budget_summary(result) do
    result
    |> map_value(:budget_summary, %{})
    |> Map.take(~w(input_tokens output_tokens total_tokens estimated_cost_usd latency_ms))
  end

  defp safe_result_json(result, status, reason_code) do
    result
    |> map_value(:safe_result_json, %{})
    |> Map.merge(%{
      "status" => status,
      "reason_code" => reason_code,
      "runner" => @runner,
      "runner_version" => @runner_version,
      "terminal_status" => string_value(result, :terminal_status, nil)
    })
    |> sanitize_map()
    |> reject_empty()
  end

  defp map_value(result, key, default) do
    case Map.get(result, key, Map.get(result, to_string(key), default)) do
      %{} = value -> stringify_keys(value)
      _other -> default
    end
  end

  defp string_value(result, key, default) do
    case Map.get(result, key, Map.get(result, to_string(key), default)) do
      value when is_binary(value) -> value |> String.trim() |> String.slice(0, @max_value_length)
      value when is_atom(value) -> value |> Atom.to_string() |> String.slice(0, @max_value_length)
      value when is_integer(value) -> Integer.to_string(value)
      nil -> default
      _other -> default
    end
  end

  defp integer_value(result, key, default) do
    case Map.get(result, key, Map.get(result, to_string(key), default)) do
      value when is_integer(value) and value >= 0 -> value
      _other -> default
    end
  end

  defp safe_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_reason(reason) when is_binary(reason), do: sanitize_label(reason)

  defp safe_reason(%{type: type}) when is_atom(type), do: Atom.to_string(type)

  defp safe_reason(reason) do
    reason
    |> inspect(limit: 3, printable_limit: 80)
    |> sanitize_label()
  end

  defp sanitize_label(value) do
    value
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_.-]+/, "_")
    |> String.trim("_")
    |> String.slice(0, 160)
    |> case do
      "" -> "unknown"
      safe -> safe
    end
  end

  defp sanitize_map(map) do
    Map.new(map, fn {key, value} -> {to_string(key), sanitize_value(value)} end)
  end

  defp sanitize_value(value) when is_binary(value),
    do: value |> String.trim() |> String.slice(0, @max_value_length)

  defp sanitize_value(value) when is_atom(value),
    do: value |> Atom.to_string() |> sanitize_value()

  defp sanitize_value(value) when is_integer(value) or is_boolean(value), do: value
  defp sanitize_value(nil), do: nil
  defp sanitize_value(_value), do: nil

  defp stringify_keys(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
