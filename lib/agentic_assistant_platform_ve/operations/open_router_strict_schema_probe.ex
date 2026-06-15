defmodule AgenticAssistantPlatformVe.Operations.OpenRouterStrictSchemaProbe do
  @moduledoc """
  Staging-safe OpenRouter strict schema probe runner.

  Reports intentionally contain only route, request-shape, provider-path,
  timing, token, cost, and failure-class metadata. They do not include prompts,
  model output, provider bodies, API keys, widget tokens, or hidden reasoning.
  """

  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.LLM.CostEstimator
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Message
  alias AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.RequestBuilder
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog
  alias AgenticAssistantPlatformVe.LLM.StrictSchemaFailure
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputContract
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Widget.Settings

  @default_phases ~w(planner final_answer)a
  @default_healing_modes ~w(on)a
  @allowed_healing_modes ~w(on off both)a
  @max_samples 20

  def dry_run(opts \\ []), do: probe(opts, false)
  def run(opts \\ []), do: probe(opts, true)

  defp probe(opts, execute?) do
    with {:ok, scope} <- scope(opts),
         {:ok, %Settings{} = settings} <- Widget.get_or_create_settings(scope),
         {:ok, phases} <- phases(opts),
         {:ok, healing_modes} <- healing_modes(opts),
         {:ok, samples} <- samples(opts),
         {:ok, route_ids} <- route_ids(opts, settings),
         {:ok, planned_rows} <-
           planned_rows(scope, settings, route_ids, phases, healing_modes, samples, opts),
         :ok <- maybe_check_execute_budget(execute?, scope, settings, planned_rows, opts) do
      rows =
        Enum.map(planned_rows, fn planned ->
          if execute?, do: execute_row(planned), else: planned.report
        end)

      {:ok,
       report(scope, settings, rows, execute?, route_ids, phases, healing_modes, samples, opts)}
    end
  end

  defp scope(opts) do
    case Keyword.get(opts, :scope) do
      %Scope{} = scope ->
        Tenants.ensure_active_scope(scope)

      _scope ->
        opts
        |> Keyword.get(:tenant_public_id)
        |> case do
          tenant_public_id when is_binary(tenant_public_id) and tenant_public_id != "" ->
            with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id) do
              Tenants.ensure_active_scope(scope)
            end

          _missing ->
            {:error, :missing_tenant_public_id}
        end
    end
  end

  defp phases(opts) do
    opts
    |> Keyword.get(:phase, Keyword.get(opts, :phases, @default_phases))
    |> normalize_csv()
    |> Enum.map(&phase/1)
    |> case do
      [] ->
        {:ok, @default_phases}

      phases ->
        if Enum.all?(phases, &(&1 in @default_phases)),
          do: {:ok, phases},
          else: {:error, :invalid_phase}
    end
  end

  defp phase("answer"), do: :final_answer
  defp phase("final"), do: :final_answer
  defp phase("final_answer"), do: :final_answer
  defp phase("planner"), do: :planner
  defp phase(value) when is_atom(value), do: value
  defp phase(_value), do: :invalid

  defp healing_modes(opts) do
    opts
    |> Keyword.get(:healing, @default_healing_modes)
    |> normalize_csv()
    |> Enum.map(&healing_mode/1)
    |> case do
      [] ->
        {:ok, @default_healing_modes}

      [:both] ->
        {:ok, [:off, :on]}

      modes ->
        if Enum.all?(modes, &(&1 in [:on, :off])) do
          {:ok, Enum.uniq(modes)}
        else
          {:error, :invalid_healing_mode}
        end
    end
  end

  defp healing_mode(value) when is_atom(value) and value in @allowed_healing_modes, do: value
  defp healing_mode("on"), do: :on
  defp healing_mode("off"), do: :off
  defp healing_mode("both"), do: :both

  defp healing_mode(value) when is_binary(value) do
    case value |> String.trim() |> String.downcase() do
      "on" -> :on
      "off" -> :off
      "both" -> :both
      _value -> :invalid
    end
  end

  defp healing_mode(_value), do: :invalid

  defp samples(opts) do
    value = Keyword.get(opts, :samples, 1)

    cond do
      is_integer(value) and value > 0 ->
        {:ok, min(value, @max_samples)}

      is_binary(value) ->
        case Integer.parse(String.trim(value)) do
          {integer, ""} when integer > 0 -> {:ok, min(integer, @max_samples)}
          _other -> {:error, :invalid_samples}
        end

      true ->
        {:error, :invalid_samples}
    end
  end

  defp route_ids(opts, %Settings{} = settings) do
    route_ids =
      opts
      |> Keyword.get(:routes, settings.live_llm_routes)
      |> normalize_csv()
      |> RouteCatalog.normalize_route_ids()

    case route_ids do
      [] -> {:error, :missing_routes}
      route_ids -> {:ok, route_ids}
    end
  end

  defp planned_rows(scope, settings, route_ids, phases, healing_modes, samples, opts) do
    with {:ok, candidate_attrs} <-
           RouteCatalog.route_candidate_attrs(route_ids,
             daily_attempt_limit: daily_attempt_limit(settings, opts),
             openrouter_provider_strategy: provider_strategy(settings, opts)
           ),
         :ok <- ensure_openrouter_candidates(candidate_attrs) do
      route_count = length(candidate_attrs)

      rows =
        candidate_attrs
        |> Enum.flat_map(fn attrs ->
          for sample_index <- 1..samples,
              phase <- phases,
              healing_mode <- healing_modes do
            build_planned_row(
              scope,
              settings,
              attrs,
              route_count,
              phase,
              healing_mode,
              sample_index,
              opts
            )
          end
        end)

      rows
      |> Enum.reduce_while({:ok, []}, fn
        {:ok, row}, {:ok, rows} -> {:cont, {:ok, rows ++ [row]}}
        {:error, error}, _rows -> {:halt, {:error, error}}
      end)
    end
  end

  defp ensure_openrouter_candidates(candidate_attrs) do
    case Enum.find(candidate_attrs, &(Keyword.get(&1.llm_opts, :provider) != :openrouter)) do
      nil -> :ok
      attrs -> {:error, {:unsupported_route_provider, attrs.route_id}}
    end
  end

  defp build_planned_row(
         %Scope{} = scope,
         %Settings{} = settings,
         attrs,
         route_count,
         phase,
         healing_mode,
         sample_index,
         opts
       ) do
    with {:ok, request} <- request(scope, settings, attrs, phase, sample_index, opts),
         llm_opts <- llm_opts(settings, attrs, route_count, healing_mode, opts),
         {:ok, route} <- LLM.prepare(request, llm_opts),
         {:ok, body} <- RequestBuilder.build(route.request, llm_opts),
         {:ok, estimate} <- CostEstimator.estimate_request(route.request, [route.model], llm_opts) do
      contract = StructuredOutputContract.attempt_metadata(route, llm_opts)

      {:ok,
       %{
         route: route,
         llm_opts: llm_opts,
         report:
           base_row(
             route,
             body,
             contract,
             estimate,
             attrs,
             route_count,
             phase,
             healing_mode,
             sample_index
           )
       }}
    else
      {:error, %Error{} = error} -> {:error, error}
      {:error, reason} -> {:error, reason}
    end
  end

  defp request(%Scope{} = scope, %Settings{} = settings, attrs, phase, sample_index, opts) do
    Request.new(scope, %{
      session_public_id: "chat_sess_strict_schema_probe_#{sample_index}",
      model: attrs.model,
      messages: messages(phase),
      max_output_tokens: Keyword.get(opts, :max_output_tokens, default_max_output_tokens(phase)),
      metadata: %{
        "workflow_phase" => Atom.to_string(phase),
        "workflow_contract" => settings.workflow_contract,
        "route_id" => attrs.route_id,
        "route_candidate_id" => attrs.candidate_id,
        "route_candidate_index" => attrs.candidate_index,
        "route_candidate_role" => attrs.candidate_role,
        "reasoning" => reasoning(settings, phase),
        "response_format" => response_format(phase)
      }
    })
  end

  defp messages(:planner) do
    [
      Message.new!(:system, PromptBuilder.planner_prompt()),
      Message.new!(:user, "Hola")
    ]
  end

  defp messages(:final_answer) do
    [
      Message.new!(:system, PromptBuilder.system_prompt()),
      Message.new!(:user, "Responde una ayuda breve sin productos conectados.")
    ]
  end

  defp response_format(:planner), do: PlannerDecision.response_format()
  defp response_format(:final_answer), do: RecommendationPresentation.response_format()

  defp reasoning(%Settings{} = settings, :planner) do
    %{effort: settings.planner_reasoning_effort || "medium", exclude: true}
  end

  defp reasoning(%Settings{} = settings, :final_answer) do
    %{effort: settings.final_answer_reasoning_min_effort || "medium", exclude: true}
  end

  defp llm_opts(%Settings{} = settings, attrs, route_count, healing_mode, opts) do
    attrs.llm_opts
    |> Keyword.put(:tools_enabled, false)
    |> Keyword.put(:structured_outputs, true)
    |> Keyword.put(:openrouter_response_healing, healing_mode == :on)
    |> Keyword.put(:response_healing, healing_mode == :on)
    |> Keyword.put(:reasoning_policy, "tenant_phase_reasoning")
    |> Keyword.put(:reasoning_effort_overrides, %{"planner" => settings.planner_reasoning_effort})
    |> Keyword.put(:final_answer_reasoning_min_effort, settings.final_answer_reasoning_min_effort)
    |> Keyword.put(:final_answer_reasoning_max_effort, settings.final_answer_reasoning_max_effort)
    |> Keyword.put(:live_qa, true)
    |> Keyword.put(:live_qa_daily_attempt_limit, daily_attempt_limit(settings, opts))
    |> Keyword.put(:ordered_route_index, attrs.candidate_index)
    |> Keyword.put(:ordered_route_count, route_count)
    |> Keyword.put(:route_retry_index, 0)
    |> Keyword.put(:route_retry_budget, settings.llm_response_retry_budget)
    |> maybe_put(:provider_module, Keyword.get(opts, :provider_module))
    |> maybe_put(:max_completion_tokens, Keyword.get(opts, :max_output_tokens))
  end

  defp base_row(
         route,
         body,
         contract,
         estimate,
         attrs,
         route_count,
         phase,
         healing_mode,
         sample_index
       ) do
    %{
      status: "dry_run",
      sample_index: sample_index,
      route_id: attrs.route_id,
      route_candidate_id: attrs.candidate_id,
      ordered_route_index: attrs.candidate_index,
      ordered_route_count: route_count,
      phase: Atom.to_string(phase),
      healing_mode: Atom.to_string(healing_mode),
      provider: route.provider_name,
      requested_model: route.model,
      selected_model: nil,
      schema_name: contract["structured_output_schema_name"],
      schema_sha256: contract["structured_output_schema_sha256"],
      schema_bytes: contract["structured_output_schema_bytes"],
      strict: contract["structured_output_strict"],
      response_format_sent: contract["response_format_sent"],
      structured_outputs_sent: contract["structured_outputs_sent"],
      provider_require_parameters: contract["provider_require_parameters"],
      plugins_sent: contract["plugins_sent"],
      plugin_ids: contract["plugin_ids"] || [],
      response_healing_requested: contract["response_healing_requested"],
      request_models: body["models"] || [],
      request_body_keys: body |> Map.keys() |> Enum.sort(),
      input_token_estimate: estimate.input_tokens,
      max_completion_tokens: estimate.max_completion_tokens,
      estimated_cost_micros: estimate.estimated_cost_micros,
      actual_cost_micros: nil,
      latency_ms: nil,
      wall_elapsed_ms: nil,
      provider_elapsed_ms: nil,
      output_tokens_per_second: nil,
      input_tokens: 0,
      output_tokens: 0,
      finish_reason: nil,
      selected_openrouter_provider: nil,
      openrouter_endpoint_id: nil,
      openrouter_model_permaslug: nil,
      openrouter_status: nil,
      error_type: nil,
      failure_category: nil,
      strict_schema_failure_category: nil,
      contract_failure: nil,
      response_parse_error: nil
    }
  end

  defp execute_row(%{route: route, llm_opts: llm_opts, report: report}) do
    started_at = System.monotonic_time(:millisecond)

    with :ok <-
           BudgetPolicy.check(route.request.tenant_scope, route.request, [route.model], llm_opts),
         {:ok, %Response{} = response} <- LLM.complete_prepared(route, llm_opts) do
      response_row = response_row(report, response, started_at)

      case validate_response(response, report.phase) do
        :ok -> Map.put(response_row, :status, "passed")
        {:error, %Error{} = error} -> failed_row(response_row, error, elapsed_ms(started_at))
      end
    else
      {:error, %Error{} = error} ->
        failed_row(report, error, elapsed_ms(started_at))
    end
  end

  defp response_row(report, %Response{} = response, started_at) do
    response_metadata = response.metadata || %{}
    latency_ms = response.latency_ms || elapsed_ms(started_at)

    report
    |> Map.merge(%{
      status: "failed",
      selected_model: response.model,
      input_tokens: response.usage.input_tokens || 0,
      output_tokens: response.usage.output_tokens || 0,
      actual_cost_micros: response.usage.estimated_cost_micros || 0,
      estimated_cost_micros: response.usage.estimated_cost_micros || report.estimated_cost_micros,
      latency_ms: latency_ms,
      wall_elapsed_ms: response_metadata["wall_elapsed_ms"] || latency_ms,
      finish_reason: response_metadata["finish_reason"],
      output_tokens_per_second: tokens_per_second(response.usage.output_tokens, latency_ms)
    })
    |> Map.merge(provider_path(response_metadata, response.usage.output_tokens))
  end

  defp validate_response(%Response{} = response, "planner") do
    case PlannerDecision.from_response(response) do
      {:ok, _decision} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp validate_response(%Response{} = response, "final_answer") do
    case RecommendationPresentation.normalize_response(response, nil) do
      {:ok, _response, _presentation} -> :ok
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp failed_row(report, %Error{} = error, elapsed_ms) do
    metadata = error.metadata || %{}
    metadata = Map.merge(metadata, strict_request_metadata(report))

    report
    |> Map.merge(%{
      status: "failed",
      error_type: Atom.to_string(error.type),
      failure_category: Error.failure_category(error),
      strict_schema_failure_category:
        metadata["strict_schema_failure_category"] ||
          StrictSchemaFailure.classify(error, metadata),
      contract_failure: metadata["contract_failure"],
      response_parse_error: metadata["response_parse_error"],
      finish_reason: metadata["finish_reason"] || report.finish_reason,
      latency_ms: metadata["elapsed_ms"] || report.latency_ms || elapsed_ms,
      wall_elapsed_ms:
        metadata["wall_elapsed_ms"] || metadata["elapsed_ms"] || report.wall_elapsed_ms ||
          elapsed_ms,
      provider_elapsed_ms: metadata["provider_elapsed_ms"] || report.provider_elapsed_ms,
      input_tokens: metadata["provider_usage_input_tokens"] || report.input_tokens || 0,
      output_tokens: metadata["provider_usage_output_tokens"] || report.output_tokens || 0,
      output_tokens_per_second:
        tokens_per_second(
          metadata["provider_usage_output_tokens"] || report.output_tokens,
          metadata["elapsed_ms"] || report.latency_ms || elapsed_ms
        ) || report.output_tokens_per_second
    })
    |> Map.merge(provider_path(metadata, metadata["provider_usage_output_tokens"]))
  end

  defp strict_request_metadata(report) do
    %{
      "structured_output_requested" => report.response_format_sent,
      "structured_output_strict" => report.strict,
      "response_format_sent" => report.response_format_sent,
      "structured_outputs_sent" => report.structured_outputs_sent
    }
  end

  defp provider_path(metadata, output_tokens) when is_map(metadata) do
    provider =
      metadata
      |> get_in(["openrouter", "providers"])
      |> selected_provider_path()

    %{
      selected_openrouter_provider: provider["provider_name"],
      openrouter_endpoint_id: provider["endpoint_id"],
      openrouter_model_permaslug: provider["model_permaslug"],
      openrouter_status: status_integer(provider["status"]),
      provider_elapsed_ms: normalize_ms(provider["latency"]),
      output_tokens_per_second:
        tokens_per_second(output_tokens, normalize_ms(provider["latency"]))
    }
    |> reject_absent()
  end

  defp provider_path(_metadata, _output_tokens), do: %{}

  defp selected_provider_path(providers) when is_list(providers) do
    Enum.find(providers, &successful_provider_path?/1) || List.first(providers) || %{}
  end

  defp selected_provider_path(_providers), do: %{}

  defp successful_provider_path?(%{"status" => status}) do
    case status_integer(status) do
      status when is_integer(status) and status >= 200 and status < 300 -> true
      _status -> false
    end
  end

  defp successful_provider_path?(_provider), do: false

  defp maybe_check_execute_budget(false, _scope, _settings, _planned_rows, _opts), do: :ok

  defp maybe_check_execute_budget(
         true,
         %Scope{} = scope,
         %Settings{} = settings,
         planned_rows,
         opts
       ) do
    current_attempts = BudgetPolicy.daily_openrouter_attempts(scope)
    required_attempts = length(planned_rows)
    daily_attempt_limit = daily_attempt_limit(settings, opts)
    max_live_attempts = max_live_attempts(settings, opts)

    cond do
      required_attempts > max_live_attempts ->
        {:error,
         {:live_probe_attempt_limit_exceeded,
          %{
            required_provider_requests: required_attempts,
            max_live_attempts: max_live_attempts
          }}}

      current_attempts + required_attempts > daily_attempt_limit ->
        {:error,
         {:daily_attempt_budget_not_ready,
          %{
            current_daily_openrouter_attempts: current_attempts,
            required_provider_requests: required_attempts,
            daily_attempt_limit: daily_attempt_limit
          }}}

      true ->
        :ok
    end
  end

  defp report(scope, settings, rows, execute?, route_ids, phases, healing_modes, samples, opts) do
    current_attempts = BudgetPolicy.daily_openrouter_attempts(scope)

    %{
      status: if(execute?, do: "executed", else: "dry_run"),
      tenant_public_id: scope.tenant_public_id,
      workflow_contract: settings.workflow_contract,
      routes: route_ids,
      phases: Enum.map(phases, &Atom.to_string/1),
      healing_modes: Enum.map(healing_modes, &Atom.to_string/1),
      samples: samples,
      planned_attempts: length(rows),
      executed_attempts: if(execute?, do: length(rows), else: 0),
      current_daily_openrouter_attempts: current_attempts,
      daily_attempt_limit: daily_attempt_limit(settings, opts),
      max_live_attempts: max_live_attempts(settings, opts),
      summary: summary(rows),
      probes: rows
    }
  end

  defp summary(rows) do
    %{
      statuses: frequencies(rows, :status),
      failure_categories: frequencies(rows, :failure_category),
      strict_schema_failure_categories: frequencies(rows, :strict_schema_failure_category),
      raw_strict_success_count: success_count(rows, "off"),
      raw_strict_total: total_count(rows, "off"),
      healed_strict_success_count: success_count(rows, "on"),
      healed_strict_total: total_count(rows, "on"),
      estimated_cost_micros: sum_values(rows, :estimated_cost_micros),
      actual_cost_micros: sum_values(rows, :actual_cost_micros),
      input_tokens: sum_values(rows, :input_tokens),
      output_tokens: sum_values(rows, :output_tokens)
    }
  end

  defp success_count(rows, healing_mode),
    do: Enum.count(rows, &(&1.healing_mode == healing_mode and &1.status == "passed"))

  defp total_count(rows, healing_mode), do: Enum.count(rows, &(&1.healing_mode == healing_mode))

  defp frequencies(rows, key) do
    rows
    |> Enum.map(&Map.get(&1, key))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.frequencies()
  end

  defp sum_values(rows, key) do
    rows
    |> Enum.map(&Map.get(&1, key))
    |> Enum.filter(&is_integer/1)
    |> Enum.sum()
  end

  defp daily_attempt_limit(%Settings{} = settings, opts) do
    Keyword.get(opts, :daily_attempt_limit, settings.live_llm_daily_attempt_limit)
    |> positive_integer_or(settings.live_llm_daily_attempt_limit)
  end

  defp max_live_attempts(%Settings{} = settings, opts) do
    Keyword.get(opts, :max_live_attempts, daily_attempt_limit(settings, opts))
    |> positive_integer_or(daily_attempt_limit(settings, opts))
  end

  defp provider_strategy(%Settings{} = settings, opts) do
    Keyword.get(opts, :openrouter_provider_strategy) ||
      Keyword.get(opts, :provider_strategy) ||
      settings.openrouter_provider_strategy
  end

  defp normalize_csv(values) when is_list(values), do: values

  defp normalize_csv(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp normalize_csv(value) when is_atom(value), do: [value]
  defp normalize_csv(_value), do: []

  defp default_max_output_tokens(_phase) do
    :agentic_assistant_platform_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:max_output_tokens, 2_000)
  end

  defp tokens_per_second(tokens, elapsed_ms) when is_integer(tokens) and tokens > 0 do
    case normalize_ms(elapsed_ms) do
      ms when is_integer(ms) and ms > 0 -> Float.round(tokens * 1_000 / ms, 2)
      _value -> nil
    end
  end

  defp tokens_per_second(_tokens, _elapsed_ms), do: nil

  defp elapsed_ms(started_at), do: System.monotonic_time(:millisecond) - started_at

  defp status_integer(value) when is_integer(value), do: value

  defp status_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp status_integer(_value), do: nil

  defp normalize_ms(value) when is_integer(value) and value >= 0, do: value
  defp normalize_ms(value) when is_float(value) and value >= 0, do: round(value)

  defp normalize_ms(value) when is_binary(value) do
    case Float.parse(value) do
      {number, ""} when number >= 0 -> round(number)
      _other -> nil
    end
  end

  defp normalize_ms(_value), do: nil

  defp positive_integer_or(value, _default) when is_integer(value) and value > 0, do: value

  defp positive_integer_or(value, default) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} when integer > 0 -> integer
      _other -> default
    end
  end

  defp positive_integer_or(_value, default), do: default

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, ""), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

  defp reject_absent(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
