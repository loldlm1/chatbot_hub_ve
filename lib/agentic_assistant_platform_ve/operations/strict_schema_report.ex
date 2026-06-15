defmodule AgenticAssistantPlatformVe.Operations.StrictSchemaReport do
  @moduledoc """
  Builds safe strict-schema attempt reports for one chat session.

  The report intentionally includes only operational fields needed to audit
  routing, request-shape proof, plugin use, provider path, and strict-contract
  failure classes. It never returns raw prompts, raw customer text, raw provider
  payloads, credentials, or hidden reasoning.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.LLM.StrictSchemaFailure
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  def run(opts) when is_list(opts) or is_map(opts) do
    opts = Map.new(opts)

    with {:ok, session, scope} <- fetch_session_scope(opts) do
      {:ok, build_report(session, scope)}
    end
  end

  defp fetch_session_scope(opts) do
    public_id =
      opts
      |> option(:chat_session_public_id)
      |> normalize_public_id()

    if is_nil(public_id) do
      {:error, :missing_chat_session_public_id}
    else
      Session
      |> join(:inner, [session], tenant in Tenant, on: tenant.id == session.tenant_id)
      |> where([session, _tenant], session.public_id == ^public_id)
      |> select([session, tenant], {session, tenant})
      |> Repo.one()
      |> case do
        {%Session{} = session, %Tenant{} = tenant} ->
          {:ok, session, Tenants.scope_for_tenant(tenant)}

        nil ->
          {:error, :not_found}
      end
    end
  end

  defp build_report(%Session{} = session, %Scope{} = scope) do
    attempts = Attempts.list_for_session(scope, session)
    attempt_ids = Enum.map(attempts, & &1.id)

    io_audits = map_by_attempt(AttemptIOAudits.list_for_attempts(scope, attempt_ids))
    path_events = group_by_attempt(ProviderPathEvents.list_for_attempts(scope, attempt_ids))

    structured_audits =
      group_by_attempt(StructuredOutputAudits.list_for_attempts(scope, attempt_ids))

    rows =
      Enum.map(attempts, fn attempt ->
        attempt_row(
          attempt,
          Map.get(io_audits, attempt.id),
          Map.get(path_events, attempt.id, []),
          Map.get(structured_audits, attempt.id, [])
        )
      end)

    %{
      generated_at: DateTime.utc_now(:second),
      tenant_public_id: scope.tenant_public_id,
      chat_session_public_id: session.public_id,
      attempt_count: length(rows),
      strict_attempt_count: Enum.count(rows, & &1.strict_schema_requested),
      summary: summary(rows),
      attempts: rows
    }
  end

  defp attempt_row(%Attempt{} = attempt, io_audit, path_events, structured_audits) do
    metadata = attempt.metadata || %{}
    request = request_body(io_audit)
    plugin_ids = plugin_ids(metadata, request)
    response_healing_requested = response_healing_requested?(metadata, request, plugin_ids)
    provider_path = selected_provider_path(io_audit, path_events)
    strict_schema_failure = strict_schema_failure_category(metadata)

    %{
      attempt_id: attempt.id,
      attempt_number: attempt.attempt_number,
      status: attempt.status,
      error_type: attempt.error_type,
      workflow_phase: metadata["workflow_phase"],
      planner_stage: metadata["planner_stage"] || metadata["validation_planner_stage"],
      phase_call_index: metadata["phase_call_index"],
      phase_retry_index: metadata["phase_retry_index"],
      provider: attempt.provider,
      requested_model: metadata["requested_model"] || attempt.model,
      response_model: metadata["response_model"] || attempt.model,
      route_id: metadata["route_id"],
      route_candidate_id: metadata["route_candidate_id"],
      route_candidate_role: metadata["route_candidate_role"],
      route_candidate_index: metadata["route_candidate_index"],
      ordered_route_index: metadata["ordered_route_index"],
      ordered_route_count: metadata["ordered_route_count"],
      route_retry_index: metadata["route_retry_index"],
      route_retry_budget: metadata["route_retry_budget"],
      ordered_route_exhausted: metadata["ordered_route_exhausted"],
      ordered_route_fallback_reason: metadata["ordered_route_fallback_reason"],
      terminal_failure_reason: metadata["terminal_failure_reason"],
      retry_policy: metadata["retry_policy"],
      response_retry_decision: metadata["response_retry_decision"],
      llm_response_retry_budget: metadata["llm_response_retry_budget"],
      llm_response_retry_remaining: metadata["llm_response_retry_remaining"],
      selected_openrouter_provider: provider_path.provider_name,
      openrouter_endpoint_id: provider_path.endpoint_id,
      openrouter_model_permaslug: provider_path.model_permaslug,
      openrouter_status: provider_path.status,
      provider_http_status: provider_http_status(metadata, io_audit),
      finish_reason: metadata["finish_reason"] || audit_value(io_audit, :finish_reason),
      latency_ms: attempt.latency_ms,
      wall_elapsed_ms: metadata["wall_elapsed_ms"] || attempt.latency_ms,
      provider_elapsed_ms: metadata["provider_elapsed_ms"],
      output_tokens_per_second: metadata["output_tokens_per_second"],
      provider_output_tokens_per_second: metadata["provider_output_tokens_per_second"],
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      estimated_cost_micros: attempt.estimated_cost_micros,
      failure_category: metadata["failure_category"] || audit_value(io_audit, :failure_category),
      strict_schema_failure_category: strict_schema_failure,
      contract_failure: metadata["contract_failure"] || audit_value(io_audit, :contract_failure),
      strict_schema_requested: truthy?(metadata["structured_output_requested"]),
      strict_schema_strict: strict_schema_strict?(metadata, request),
      schema_name: metadata["structured_output_schema_name"] || schema_name(request),
      schema_sha256: metadata["structured_output_schema_sha256"],
      response_format_sent: response_format_sent?(metadata, request),
      structured_outputs_sent: structured_outputs_sent?(metadata, request),
      provider_require_parameters: provider_require_parameters?(metadata, request),
      tools_sent: tools_sent?(metadata, request),
      tool_choice_value: metadata["tool_choice_value"] || request["tool_choice"],
      plugins_sent: plugin_ids != [],
      plugin_ids: plugin_ids,
      response_healing_requested: response_healing_requested,
      request_models: request_models(request),
      request_bytes: audit_value(io_audit, :request_bytes),
      response_bytes: audit_value(io_audit, :response_bytes),
      response_sha256: audit_value(io_audit, :response_sha256),
      structured_audit_parse_statuses:
        Enum.map(structured_audits, & &1.parse_status) |> Enum.reject(&is_nil/1),
      provider_paths: provider_path_rows(path_events)
    }
  end

  defp summary(rows) do
    %{
      statuses: frequencies(rows, :status),
      workflow_phases: frequencies(rows, :workflow_phase),
      planner_stages: frequencies(rows, :planner_stage),
      failure_categories: frequencies(rows, :failure_category),
      strict_schema_failure_categories: frequencies(rows, :strict_schema_failure_category),
      contract_failures: frequencies(rows, :contract_failure),
      response_healing_requested_count: Enum.count(rows, & &1.response_healing_requested),
      hidden_model_fallback_count:
        Enum.count(rows, &(&1.route_candidate_role == "model_fallback"))
    }
  end

  defp frequencies(rows, key) do
    rows
    |> Enum.map(&Map.get(&1, key))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.frequencies()
  end

  defp strict_schema_failure_category(metadata) do
    metadata["strict_schema_failure_category"] ||
      StrictSchemaFailure.classify(metadata)
  end

  defp selected_provider_path(io_audit, path_events) do
    selected =
      Enum.find(path_events, fn event ->
        status = event.openrouter_status
        is_integer(status) and status >= 200 and status < 300
      end) || List.first(path_events)

    %{
      provider_name:
        audit_value(io_audit, :openrouter_provider_name) ||
          map_value(selected, :openrouter_provider_name),
      endpoint_id:
        audit_value(io_audit, :openrouter_endpoint_id) ||
          map_value(selected, :openrouter_endpoint_id),
      model_permaslug:
        audit_value(io_audit, :openrouter_model_permaslug) ||
          map_value(selected, :openrouter_model_permaslug),
      status: audit_value(io_audit, :openrouter_status) || map_value(selected, :openrouter_status)
    }
  end

  defp provider_path_rows(path_events) do
    Enum.map(path_events, fn event ->
      %{
        provider_name: event.openrouter_provider_name,
        endpoint_id: event.openrouter_endpoint_id,
        model_permaslug: event.openrouter_model_permaslug,
        status: event.openrouter_status,
        path_status: event.path_status,
        source_index: event.source_index
      }
    end)
  end

  defp plugin_ids(metadata, request) do
    metadata_ids =
      metadata
      |> Map.get("plugin_ids", [])
      |> normalize_string_list()

    request_ids =
      request
      |> Map.get("plugins", [])
      |> List.wrap()
      |> Enum.flat_map(fn
        %{"id" => id} when is_binary(id) -> [id]
        %{id: id} when is_binary(id) -> [id]
        id when is_binary(id) -> [id]
        _plugin -> []
      end)

    (metadata_ids ++ request_ids)
    |> Enum.map(&String.slice(&1, 0, 120))
    |> Enum.uniq()
  end

  defp response_healing_requested?(metadata, request, plugin_ids) do
    case Map.fetch(metadata, "response_healing_requested") do
      {:ok, value} ->
        truthy?(value)

      :error ->
        request_response_healing_requested?(request) || "response-healing" in plugin_ids
    end
  end

  defp request_response_healing_requested?(request) do
    request
    |> Map.get("plugins", [])
    |> List.wrap()
    |> Enum.any?(fn
      %{"id" => "response-healing", "enabled" => false} -> false
      %{"id" => "response-healing", "enabled" => "false"} -> false
      %{"id" => "response-healing"} -> true
      %{id: "response-healing", enabled: false} -> false
      %{id: "response-healing", enabled: "false"} -> false
      %{id: "response-healing"} -> true
      "response-healing" -> true
      _plugin -> false
    end)
  end

  defp request_models(request), do: normalize_string_list(request["models"])

  defp request_body(nil), do: %{}
  defp request_body(%{request_json_redacted: request}) when is_map(request), do: request
  defp request_body(_audit), do: %{}

  defp response_format_sent?(metadata, request) do
    truthy?(metadata["response_format_sent"]) or is_map(request["response_format"])
  end

  defp structured_outputs_sent?(metadata, request) do
    truthy?(metadata["structured_outputs_sent"]) or truthy?(request["structured_outputs"])
  end

  defp strict_schema_strict?(metadata, request) do
    truthy?(metadata["structured_output_strict"]) or
      truthy?(get_in(request, ["response_format", "json_schema", "strict"]))
  end

  defp provider_require_parameters?(metadata, request) do
    truthy?(metadata["provider_require_parameters"]) or
      truthy?(get_in(request, ["provider", "require_parameters"])) or
      truthy?(get_in(request, [:provider, :require_parameters]))
  end

  defp tools_sent?(metadata, request) do
    truthy?(metadata["tools_sent"]) or
      (is_list(request["tools"]) and request["tools"] != [])
  end

  defp schema_name(request), do: get_in(request, ["response_format", "json_schema", "name"])

  defp provider_http_status(metadata, io_audit) do
    get_in(metadata, ["provider_correlation", "http_status"]) ||
      metadata["status"] ||
      audit_value(io_audit, :provider_http_status)
  end

  defp audit_value(nil, _key), do: nil
  defp audit_value(audit, key) when is_atom(key), do: Map.get(audit, key)

  defp map_value(nil, _key), do: nil
  defp map_value(map, key) when is_map(map), do: Map.get(map, key)

  defp normalize_string_list(value) when is_list(value) do
    value
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp normalize_string_list(value) when is_binary(value), do: [String.trim(value)]
  defp normalize_string_list(_value), do: []

  defp truthy?(value), do: value in [true, "true"]

  defp map_by_attempt(rows) do
    Map.new(rows, fn row -> {row.llm_attempt_id, row} end)
  end

  defp group_by_attempt(rows) do
    Enum.group_by(rows, & &1.llm_attempt_id)
  end

  defp option(opts, key) do
    Map.get(opts, key) || Map.get(opts, Atom.to_string(key))
  end

  defp normalize_public_id(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      public_id -> public_id
    end
  end

  defp normalize_public_id(_value), do: nil
end
