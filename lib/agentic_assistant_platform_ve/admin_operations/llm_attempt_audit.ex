defmodule AgenticAssistantPlatformVe.AdminOperations.LLMAttemptAudit do
  @moduledoc """
  Tenant-scoped read model for one LLM attempt inspector page.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis
  alias AgenticAssistantPlatformVe.AdminOperations.PromptEvidence
  alias AgenticAssistantPlatformVe.AdminOperations.WorkflowStateAudit
  alias AgenticAssistantPlatformVe.Chat.ContextManifests
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudits
  alias AgenticAssistantPlatformVe.LLM.ProviderPathEvents
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @safe_workflow_step_metadata_keys ~w(
    workflow_contract
    planner_stage
    planner_stage_echo
    allowed_next_actions
    answer_kind
    completion_mode
    catalog_intent
    needs_tool
    needs_tools
    tool_names
    tool_result_count
    failed_tool_count
    candidate_count
    retrieved_candidate_count
    needs_clarification
    recommended_final_effort
    ranking_strategy
    required_evidence
    currency_source
    clarification_required
    simple_answer_available
    evidence_status
    server_retrieval_status
    matched_count
    filtered_count
    usable_match_count
    filtered_out_count
    price_basis
    ranking_basis
    ambiguity_status
    answer_source
    planner_source
    planner_fallback_reason
    contract_failure
    planner_output_length
    planner_output_sha256
    json_error_position
    json_error_token
    structured_output_requested
    structured_output_strict
    structured_output_schema_name
    structured_output_schema_sha256
    structured_output_schema_bytes
    response_format_sent
    tools_sent
    provider_require_parameters
    tool_name
    final_effort
    error_type
    failure_category
    failure_subcategory
    retry_economics
    response_retry_decision
    ordered_route_exhausted
    ordered_route_fallback_reason
    terminal_failure_reason
    capability_gap_recoverable
    capability_gap_recovered
    capability_gap_category
    capability_gap_recovery_reason
    prompt_budget_mode
    summary_id
    source_start_sequence
    source_end_sequence
    source_token_estimate
    summary_token_estimate
    provider
    model
  )

  @safe_attempt_metadata_keys ~w(
    workflow_phase
    workflow_contract
    route_id
    route_candidate_id
    route_candidate_role
    route_candidate_index
    route_candidate_provider_strategy
    ordered_route_index
    ordered_route_count
    route_retry_index
    route_retry_budget
    llm_response_retry_budget
    llm_response_retry_remaining
    response_retry_decision
    ordered_route_exhausted
    ordered_route_fallback_reason
    terminal_failure_reason
    requested_model
    response_model
    finish_reason
    contract_failure
    failure_category
    failure_subcategory
    retry_economics
    same_route_retry
    route_fallback
    capability_gap_recoverable
    capability_gap_recovered
    capability_gap_category
    capability_gap_recovery_reason
    strict_schema_failure_category
    structured_output_requested
    structured_output_strict
    structured_output_schema_name
    structured_output_schema_sha256
    structured_output_schema_bytes
    response_format_sent
    structured_outputs_sent
    tools_sent
    tool_choice_sent
    tool_choice_value
    native_tool_orchestration
    native_tool_round
    native_tool_names
    native_tool_status
    provider_require_parameters
    reasoning_enabled
    reasoning_effort
    reasoning_format
    reasoning_exclude
    reasoning_policy
    usage_source
    provider_usage_total_tokens
    provider_usage_cost
    provider_actual_cost_unit
    reasoning_tokens
    cached_tokens
    cache_write_tokens
    prompt_audio_tokens
    completion_audio_tokens
    prompt_media_tokens
    completion_media_tokens
    generation_reconciliation_status
    generation_reconciled_at
    generation_provider_name
    generation_finish_reason
    generation_latency_ms
    wall_elapsed_ms
    provider_elapsed_ms
    output_tokens_per_second
    provider_output_tokens_per_second
    openrouter
    provider_pacing
    provider_retry
  )

  def get(%Scope{} = scope, attempt_id) do
    with {:ok, id} <- normalize_attempt_id(attempt_id),
         %Attempt{} = attempt <- attempt(scope, id) do
      attempt_ids = [attempt.id]
      attempt_view = safe_attempt(attempt)
      io_audit = io_audit(scope, attempt)
      sibling_attempts = sibling_attempts(scope, attempt)
      recovered = recovered_after?(attempt, sibling_attempts)

      diagnosis =
        FailureDiagnosis.diagnose(
          Map.put(
            attempt_view,
            :provider_http_status,
            io_audit && Map.get(io_audit, :provider_http_status)
          ),
          recovered: recovered
        )

      audit = %{
        attempt: attempt_view,
        diagnosis: diagnosis,
        session: safe_session(attempt.chat_session),
        turn: safe_turn(turn_for_attempt(scope, attempt)),
        user_message: safe_message(attempt.user_message),
        assistant_message: safe_message(attempt.assistant_message),
        io_audit: io_audit,
        context_manifests:
          scope
          |> ContextManifests.list_for_attempts(attempt_ids)
          |> Enum.map(&safe_context_manifest/1),
        structured_output_audits: StructuredOutputAudits.list_for_attempts(scope, attempt_ids),
        tool_loop_audits: ToolLoopAudits.list_for_attempts(scope, attempt_ids),
        provider_path_events: ProviderPathEvents.list_for_attempts(scope, attempt_ids),
        provider_path_statistics:
          ProviderPathEvents.recent_statistics(scope,
            provider: attempt.provider,
            requested_model: requested_model(attempt),
            limit: 12
          ),
        workflow_state_snapshots: WorkflowStateAudit.list_for_attempts(scope, attempt_ids),
        workflow_steps: workflow_steps(scope, attempt),
        retrieval_traces: retrieval_traces(scope, attempt),
        sibling_attempts: sibling_attempts
      }

      {:ok, attach_inspector_sections(audit)}
    else
      {:error, :invalid_id} -> {:error, :not_found}
      nil -> {:error, :not_found}
    end
  end

  @doc """
  Builds a safe provider-spend projection from already tenant-scoped attempt rows.

  The projection separates provider token/cost counters from local estimates and
  keeps failed-attempt spend explicit for retry-economics audits.
  """
  def provider_spend_summary(attempts, opts \\ [])

  def provider_spend_summary(attempts, opts) when is_list(attempts) and is_list(opts) do
    attempts =
      attempts
      |> Enum.map(&normalize_spend_attempt(&1, opts))
      |> Enum.filter(&is_map/1)

    total_provider_tokens = Enum.reduce(attempts, 0, &(&2 + provider_tokens(&1)))
    total_input_tokens = Enum.reduce(attempts, 0, &(&2 + integer_field(&1, :input_tokens)))
    total_output_tokens = Enum.reduce(attempts, 0, &(&2 + integer_field(&1, :output_tokens)))
    failed_attempts = Enum.filter(attempts, &failed_spend_attempt?/1)
    failed_provider_tokens = Enum.reduce(failed_attempts, 0, &(&2 + provider_tokens(&1)))

    %{
      state: if(attempts == [], do: :empty, else: :ready),
      attempt_count: length(attempts),
      failed_attempt_count: length(failed_attempts),
      succeeded_attempt_count: Enum.count(attempts, &(field_value(&1, :status) == "succeeded")),
      total_provider_tokens: total_provider_tokens,
      total_input_tokens: total_input_tokens,
      total_output_tokens: total_output_tokens,
      failed_provider_tokens: failed_provider_tokens,
      failed_token_share_percent: percent(failed_provider_tokens, total_provider_tokens),
      estimated_cost_micros: sum_field(attempts, :estimated_cost_micros),
      failed_estimated_cost_micros: sum_field(failed_attempts, :estimated_cost_micros),
      provider_actual_cost_micros: sum_field(attempts, :provider_actual_cost_micros),
      failed_provider_actual_cost_micros:
        sum_field(failed_attempts, :provider_actual_cost_micros),
      cost_basis: cost_basis(attempts),
      phase_spend: phase_spend(attempts),
      most_expensive_turn: most_expensive_turn(attempts)
    }
  end

  def provider_spend_summary(_attempts, _opts), do: provider_spend_summary([])

  defp normalize_attempt_id(id) when is_integer(id), do: {:ok, id}

  defp normalize_attempt_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {integer, ""} -> {:ok, integer}
      _other -> {:error, :invalid_id}
    end
  end

  defp normalize_attempt_id(_id), do: {:error, :invalid_id}

  defp attempt(%Scope{} = scope, id) do
    attempt =
      Attempt
      |> where([attempt], attempt.tenant_id == ^scope.tenant_id)
      |> where([attempt], attempt.id == ^id)
      |> Repo.one()

    if attempt do
      Repo.preload(attempt,
        chat_session: scoped_association(Session, scope),
        user_message: scoped_association(Message, scope),
        assistant_message: scoped_association(Message, scope)
      )
    end
  end

  defp turn_for_attempt(%Scope{}, %Attempt{user_message_id: nil}), do: nil

  defp turn_for_attempt(%Scope{} = scope, %Attempt{} = attempt) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id)
    |> where([turn], turn.user_message_id == ^attempt.user_message_id)
    |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
    |> limit(1)
    |> Repo.one()
  end

  defp io_audit(%Scope{} = scope, %Attempt{} = attempt) do
    case AttemptIOAudits.get_for_attempt(scope, attempt.id) do
      {:ok, audit} -> audit
      {:error, :not_found} -> nil
    end
  end

  defp workflow_steps(%Scope{} = scope, %Attempt{} = attempt) do
    WorkflowStep
    |> where([step], step.tenant_id == ^scope.tenant_id)
    |> where([step], step.llm_attempt_id == ^attempt.id)
    |> order_by([step], asc: step.step_index, asc: step.id)
    |> Repo.all()
    |> Enum.map(&safe_workflow_step/1)
  end

  defp retrieval_traces(%Scope{}, %Attempt{user_message_id: nil}), do: []

  defp retrieval_traces(%Scope{} = scope, %Attempt{} = attempt) do
    RetrievalTrace
    |> where([trace], trace.tenant_id == ^scope.tenant_id)
    |> where([trace], trace.user_message_id == ^attempt.user_message_id)
    |> order_by([trace], asc: trace.inserted_at, asc: trace.id)
    |> Repo.all()
    |> Enum.map(&safe_retrieval_trace/1)
  end

  defp sibling_attempts(%Scope{}, %Attempt{user_message_id: nil}), do: []

  defp sibling_attempts(%Scope{} = scope, %Attempt{} = attempt) do
    Attempt
    |> where([row], row.tenant_id == ^scope.tenant_id)
    |> where([row], row.chat_session_id == ^attempt.chat_session_id)
    |> where([row], row.user_message_id == ^attempt.user_message_id)
    |> order_by([row], asc: row.attempt_number, asc: row.id)
    |> Repo.all()
    |> Enum.map(&safe_attempt_row/1)
    |> attach_sibling_diagnoses()
  end

  defp safe_attempt(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}

    %{
      id: attempt.id,
      provider: attempt.provider,
      model: attempt.model,
      status: attempt.status,
      workflow_phase: metadata["workflow_phase"],
      route_id: metadata["route_id"],
      route_candidate_id: metadata["route_candidate_id"],
      route_candidate_role: metadata["route_candidate_role"],
      route_candidate_index: metadata["route_candidate_index"],
      route_candidate_provider_strategy: metadata["route_candidate_provider_strategy"],
      ordered_route_index: metadata["ordered_route_index"],
      ordered_route_count: metadata["ordered_route_count"],
      route_retry_index: metadata["route_retry_index"],
      route_retry_budget: metadata["route_retry_budget"],
      llm_response_retry_budget: metadata["llm_response_retry_budget"],
      llm_response_retry_remaining: metadata["llm_response_retry_remaining"],
      ordered_route_exhausted: metadata["ordered_route_exhausted"],
      ordered_route_fallback_reason: metadata["ordered_route_fallback_reason"],
      terminal_failure_reason: metadata["terminal_failure_reason"],
      response_retry_decision: metadata["response_retry_decision"],
      requested_model: requested_model(attempt),
      attempt_number: attempt.attempt_number,
      input_message_count: attempt.input_message_count,
      input_tokens: attempt.input_tokens,
      output_tokens: attempt.output_tokens,
      provider_usage_total_tokens: metadata["provider_usage_total_tokens"],
      provider_usage_cost: metadata["provider_usage_cost"],
      usage_source: metadata["usage_source"] || fallback_usage_source(attempt),
      wall_elapsed_ms: metadata["wall_elapsed_ms"] || attempt.latency_ms,
      provider_elapsed_ms: metadata["provider_elapsed_ms"],
      output_tokens_per_second: metadata["output_tokens_per_second"],
      provider_output_tokens_per_second: metadata["provider_output_tokens_per_second"],
      estimated_cost_micros: attempt.estimated_cost_micros,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros,
      provider_actual_cost_unit: metadata["provider_actual_cost_unit"],
      reasoning_tokens: metadata["reasoning_tokens"],
      cached_tokens: metadata["cached_tokens"],
      cache_write_tokens: metadata["cache_write_tokens"],
      prompt_audio_tokens: metadata["prompt_audio_tokens"],
      completion_audio_tokens: metadata["completion_audio_tokens"],
      prompt_media_tokens: metadata["prompt_media_tokens"],
      completion_media_tokens: metadata["completion_media_tokens"],
      generation_reconciliation_status: metadata["generation_reconciliation_status"],
      generation_reconciled_at: metadata["generation_reconciled_at"],
      generation_provider_name: metadata["generation_provider_name"],
      generation_finish_reason: metadata["generation_finish_reason"],
      generation_latency_ms: metadata["generation_latency_ms"],
      latency_ms: attempt.latency_ms,
      error_type: attempt.error_type,
      error_message: attempt.error_message,
      finish_reason: metadata["finish_reason"],
      contract_failure: metadata["contract_failure"],
      failure_category: metadata["failure_category"],
      failure_subcategory: metadata["failure_subcategory"],
      retry_economics: metadata["retry_economics"],
      same_route_retry: metadata["same_route_retry"],
      route_fallback: metadata["route_fallback"],
      capability_gap_recoverable: metadata["capability_gap_recoverable"],
      capability_gap_recovered: metadata["capability_gap_recovered"],
      capability_gap_category: metadata["capability_gap_category"],
      capability_gap_recovery_reason: metadata["capability_gap_recovery_reason"],
      strict_schema_failure_category: metadata["strict_schema_failure_category"],
      structured_output_requested: metadata["structured_output_requested"],
      structured_output_strict: metadata["structured_output_strict"],
      structured_output_schema_name: metadata["structured_output_schema_name"],
      structured_output_schema_sha256: metadata["structured_output_schema_sha256"],
      structured_output_schema_bytes: metadata["structured_output_schema_bytes"],
      response_format_sent: metadata["response_format_sent"],
      structured_outputs_sent: metadata["structured_outputs_sent"],
      tools_sent: metadata["tools_sent"],
      tool_choice_sent: metadata["tool_choice_sent"],
      tool_choice_value: metadata["tool_choice_value"],
      native_tool_orchestration: metadata["native_tool_orchestration"],
      native_tool_round: metadata["native_tool_round"],
      native_tool_names: metadata["native_tool_names"],
      native_tool_status: metadata["native_tool_status"],
      provider_require_parameters: metadata["provider_require_parameters"],
      reasoning_enabled: metadata["reasoning_enabled"],
      reasoning_effort: metadata["reasoning_effort"],
      reasoning_format: metadata["reasoning_format"],
      reasoning_exclude: metadata["reasoning_exclude"],
      reasoning_policy: metadata["reasoning_policy"],
      response_parse_error: metadata["response_parse_error"],
      provider_correlation: safe_provider_correlation(metadata["provider_correlation"] || %{}),
      openrouter: safe_provider_metadata(metadata["openrouter"] || %{}),
      provider_pacing: safe_provider_metadata(metadata["provider_pacing"] || %{}),
      provider_retry: safe_provider_metadata(metadata["provider_retry"] || %{}),
      metadata: safe_attempt_metadata(metadata),
      inserted_at: attempt.inserted_at,
      updated_at: attempt.updated_at
    }
  end

  defp attach_inspector_sections(audit) do
    audit
    |> Map.put(:summary, summary(audit))
    |> Map.put(
      :provider_spend,
      provider_spend_summary(audit.sibling_attempts, turn_id: turn_id(audit))
    )
    |> Map.put(:diagnostics, diagnostics(audit))
    |> Map.put(:provider_path, provider_path(audit))
    |> Map.put(:safe_structural_io, safe_structural_io(audit))
    |> Map.put(:prompt_references, prompt_references(audit))
    |> Map.put(:raw_safe_metadata, raw_safe_metadata(audit))
  end

  defp summary(audit) do
    attempt = audit.attempt

    %{
      outcome: outcome(audit),
      phase: attempt.workflow_phase || "unavailable",
      mode: attempt_mode(audit),
      route: route_summary(attempt),
      retry: retry_summary(attempt),
      healing: healing_summary(audit),
      usage: usage_summary(attempt),
      timings: timing_summary(attempt),
      provider: %{
        provider: attempt.provider,
        requested_model: attempt.requested_model,
        response_model: attempt.model,
        http_status: io_value(audit.io_audit, :provider_http_status),
        finish_reason: attempt.finish_reason || io_value(audit.io_audit, :finish_reason),
        provider_id: provider_id(audit)
      }
    }
  end

  defp outcome(%{diagnosis: %{recovery_state: :recovered}}), do: :recovered

  defp outcome(%{attempt: %{status: status}}) when status in ["failed", "retrying"],
    do: :needs_review

  defp outcome(%{attempt: %{status: "succeeded"}}), do: :succeeded
  defp outcome(%{attempt: %{status: status}}) when status in ["started", "running"], do: :active
  defp outcome(_audit), do: :unknown

  defp attempt_mode(%{tool_loop_audits: rows}) when rows != [], do: :native_tool_call

  defp attempt_mode(%{attempt: %{tools_sent: value}}) when value in [true, "true", 1, "1"],
    do: :tool_call

  defp attempt_mode(%{attempt: %{native_tool_orchestration: value}})
       when value in [true, "true", 1, "1"],
       do: :native_tool_call

  defp attempt_mode(%{attempt: %{structured_output_strict: value}})
       when value in [true, "true", 1, "1"],
       do: :strict_schema

  defp attempt_mode(%{attempt: %{structured_output_requested: value}})
       when value in [true, "true", 1, "1"],
       do: :structured_output

  defp attempt_mode(%{attempt: %{contract_failure: failure}}) when failure not in [nil, ""],
    do: :structured_output

  defp attempt_mode(%{attempt: attempt}) do
    if retry_or_fallback?(attempt), do: :retry_or_fallback, else: :runtime
  end

  defp route_summary(attempt) do
    %{
      route_id: attempt.route_id || "unavailable",
      candidate_id: attempt.route_candidate_id || "unavailable",
      candidate_role: attempt.route_candidate_role || "unavailable",
      candidate_index: attempt.route_candidate_index || "unavailable",
      provider_strategy: attempt.route_candidate_provider_strategy || "unavailable",
      ordered_route_index: unavailable(attempt.ordered_route_index),
      ordered_route_count: unavailable(attempt.ordered_route_count),
      label: route_position_label(attempt)
    }
  end

  defp retry_summary(attempt) do
    %{
      route_retry_index: unavailable(attempt.route_retry_index),
      route_retry_budget: unavailable(attempt.route_retry_budget),
      response_retry_budget: unavailable(attempt.llm_response_retry_budget),
      response_retry_remaining: unavailable(attempt.llm_response_retry_remaining),
      decision: attempt.response_retry_decision || "unavailable",
      retry_economics: attempt.retry_economics || "unavailable",
      failure_subcategory: attempt.failure_subcategory || "unavailable",
      same_route_retry: attempt.same_route_retry || false,
      route_fallback: attempt.route_fallback || false,
      exhausted: attempt.ordered_route_exhausted || false,
      fallback_reason: attempt.ordered_route_fallback_reason || "unavailable",
      terminal_reason: attempt.terminal_failure_reason || "unavailable",
      clear?: retry_or_fallback?(attempt)
    }
  end

  defp healing_summary(audit) do
    %{
      recovered?: audit.diagnosis && audit.diagnosis.recovery_state == :recovered,
      recovery_state: (audit.diagnosis && audit.diagnosis.recovery_state) || :unknown,
      sibling_attempt_count: length(audit.sibling_attempts),
      succeeded_after?: sibling_success_after?(audit.attempt, audit.sibling_attempts)
    }
  end

  defp usage_summary(attempt) do
    %{
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      total_tokens: (attempt.input_tokens || 0) + (attempt.output_tokens || 0),
      provider_total_tokens: unavailable(attempt.provider_usage_total_tokens),
      provider_usage_cost: unavailable(attempt.provider_usage_cost),
      usage_source: attempt.usage_source || "missing_provider_usage",
      estimated_cost_micros: attempt.estimated_cost_micros || 0,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros || 0,
      provider_actual_cost_unit: attempt.provider_actual_cost_unit || "unavailable",
      reasoning_tokens: unavailable(attempt.reasoning_tokens),
      cached_tokens: unavailable(attempt.cached_tokens),
      cache_write_tokens: unavailable(attempt.cache_write_tokens)
    }
  end

  defp timing_summary(attempt) do
    %{
      wall_elapsed_ms: unavailable(attempt.wall_elapsed_ms),
      provider_elapsed_ms: unavailable(attempt.provider_elapsed_ms),
      fallback_latency_ms: unavailable(attempt.latency_ms),
      output_tokens_per_second: unavailable(attempt.output_tokens_per_second),
      provider_output_tokens_per_second: unavailable(attempt.provider_output_tokens_per_second)
    }
  end

  defp diagnostics(audit) do
    %{
      diagnosis: audit.diagnosis,
      route: route_summary(audit.attempt),
      retry: retry_summary(audit.attempt),
      contract: contract_summary(audit.attempt),
      tool_call: tool_call_summary(audit),
      generation: generation_summary(audit.attempt),
      unavailable_fields: unavailable_fields(audit)
    }
  end

  defp contract_summary(attempt) do
    %{
      structured_output_requested: truthy?(attempt.structured_output_requested),
      structured_output_strict: truthy?(attempt.structured_output_strict),
      schema_name: attempt.structured_output_schema_name || "unavailable",
      schema_sha256: short_sha(attempt.structured_output_schema_sha256),
      schema_bytes: unavailable(attempt.structured_output_schema_bytes),
      response_format_sent: truthy?(attempt.response_format_sent),
      contract_failure: attempt.contract_failure || "unavailable",
      failure_category: attempt.failure_category || "unavailable",
      failure_subcategory: attempt.failure_subcategory || "unavailable",
      retry_economics: attempt.retry_economics || "unavailable",
      capability_gap_category: attempt.capability_gap_category || "unavailable",
      strict_schema_failure_category: attempt.strict_schema_failure_category || "unavailable",
      response_parse_error: attempt.response_parse_error || "unavailable"
    }
  end

  defp tool_call_summary(audit) do
    %{
      tools_sent: truthy?(audit.attempt.tools_sent),
      tool_choice_sent: truthy?(audit.attempt.tool_choice_sent),
      tool_choice_value: audit.attempt.tool_choice_value || "unavailable",
      native_tool_orchestration: truthy?(audit.attempt.native_tool_orchestration),
      native_tool_round: unavailable(audit.attempt.native_tool_round),
      native_tool_names: audit.attempt.native_tool_names || [],
      native_tool_status: audit.attempt.native_tool_status || "unavailable",
      audit_count: length(audit.tool_loop_audits)
    }
  end

  defp generation_summary(attempt) do
    %{
      reconciliation_status: attempt.generation_reconciliation_status || "unavailable",
      reconciled_at: attempt.generation_reconciled_at || "unavailable",
      provider_name: attempt.generation_provider_name || "unavailable",
      finish_reason: attempt.generation_finish_reason || "unavailable",
      latency_ms: unavailable(attempt.generation_latency_ms)
    }
  end

  defp unavailable_fields(audit) do
    [
      missing_field(
        :request_structure,
        structural_payload(audit.io_audit, :request_json_redacted)
      ),
      missing_field(
        :response_structure,
        structural_payload(audit.io_audit, :response_json_redacted)
      ),
      missing_field(:error_structure, structural_payload(audit.io_audit, :error_json_redacted)),
      missing_field(:provider_http_status, io_value(audit.io_audit, :provider_http_status)),
      missing_field(:provider_elapsed_ms, audit.attempt.provider_elapsed_ms),
      missing_field(:provider_total_tokens, audit.attempt.provider_usage_total_tokens)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp provider_path(audit) do
    events =
      case Enum.map(audit.provider_path_events, &provider_path_event/1) do
        [] -> io_provider_path_events(audit)
        rows -> rows
      end

    %{
      route_id: audit.attempt.route_id,
      candidate: route_summary(audit.attempt),
      events: events,
      statistics: audit.provider_path_statistics
    }
  end

  defp provider_path_event(row) do
    %{
      index: Map.get(row, :source_index),
      status: Map.get(row, :path_status) || Map.get(row, :attempt_status),
      provider: Map.get(row, :openrouter_provider_name) || Map.get(row, :provider),
      requested_model: Map.get(row, :requested_model),
      response_model: Map.get(row, :response_model),
      endpoint_id: Map.get(row, :openrouter_endpoint_id),
      route_id: Map.get(row, :route_id),
      failure_category: Map.get(row, :failure_category),
      error_type: Map.get(row, :error_type),
      contract_failure: Map.get(row, :contract_failure),
      latency_ms: Map.get(row, :latency_ms),
      estimated_cost_micros: Map.get(row, :estimated_cost_micros),
      request_flags: Map.get(row, :request_flags, %{}),
      inserted_at: Map.get(row, :inserted_at)
    }
  end

  defp io_provider_path_events(%{io_audit: nil}), do: []

  defp io_provider_path_events(%{io_audit: io, attempt: attempt}) do
    [
      %{
        index: 0,
        status: status_from_io(io),
        provider: io.openrouter_provider_name || io.provider,
        requested_model: io.model,
        response_model: io.openrouter_model_permaslug || attempt.model,
        endpoint_id: io.openrouter_endpoint_id,
        route_id: attempt.route_id,
        failure_category: io.failure_category,
        error_type: attempt.error_type,
        contract_failure: io.contract_failure || attempt.contract_failure,
        latency_ms: io.latency_ms || attempt.latency_ms,
        estimated_cost_micros: io.estimated_cost_micros || attempt.estimated_cost_micros,
        request_flags: %{
          structured_output_requested: attempt.structured_output_requested,
          response_format_sent: attempt.response_format_sent,
          tools_sent: attempt.tools_sent
        },
        inserted_at: io.inserted_at
      }
    ]
  end

  defp status_from_io(%{openrouter_status: status}) when is_integer(status) and status >= 400,
    do: "failed"

  defp status_from_io(%{openrouter_status: status}) when is_integer(status) and status >= 200,
    do: "succeeded"

  defp status_from_io(%{attempt_status: status}) when is_binary(status), do: status
  defp status_from_io(_io), do: "unknown"

  defp safe_structural_io(audit) do
    %{
      request:
        structural_section(
          audit.io_audit,
          :request_json_redacted,
          "Safe request structure",
          :request_sha256,
          :request_bytes
        ),
      response:
        structural_section(
          audit.io_audit,
          :response_json_redacted,
          "Safe response structure",
          :response_sha256,
          :response_bytes
        ),
      error:
        structural_section(
          audit.io_audit,
          :error_json_redacted,
          "Safe error structure",
          :response_sha256,
          :response_bytes
        ),
      copy:
        "These are sanitized structural projections for operations debugging. They are not provider request, response, or error bodies.",
      raw_provider_body_available?: false,
      retention_policy:
        (audit.io_audit && Map.get(audit.io_audit, :retention_policy)) || "seven_days"
    }
  end

  defp structural_section(nil, _payload_key, label, _sha_key, _bytes_key) do
    %{
      label: label,
      available?: false,
      state: :unavailable,
      unavailable_reason: "No safe structural audit row exists for this attempt.",
      payload: %{},
      sha256: nil,
      sha256_short: "unavailable",
      bytes: "unavailable",
      raw_provider_body_available?: false
    }
  end

  defp structural_section(io_audit, payload_key, label, sha_key, bytes_key) do
    payload = structural_payload(io_audit, payload_key)
    available? = payload != %{}

    %{
      label: label,
      available?: available?,
      state: if(available?, do: :available, else: :unavailable),
      unavailable_reason:
        if(available?, do: nil, else: "No #{String.downcase(label)} was captured."),
      payload: payload,
      sha256: Map.get(io_audit, sha_key),
      sha256_short: short_sha(Map.get(io_audit, sha_key)),
      bytes: unavailable(Map.get(io_audit, bytes_key)),
      raw_provider_body_available?: false
    }
  end

  defp prompt_references(audit) do
    %{
      manifests: PromptEvidence.list(audit.context_manifests),
      structured_outputs: audit.structured_output_audits,
      workflow_state_snapshots: audit.workflow_state_snapshots,
      tool_loop_audits: audit.tool_loop_audits,
      workflow_steps: audit.workflow_steps,
      retrieval_traces: audit.retrieval_traces
    }
  end

  defp raw_safe_metadata(audit) do
    %{
      attempt:
        Map.take(audit.attempt, [
          :id,
          :provider,
          :model,
          :status,
          :workflow_phase,
          :route_id,
          :attempt_number,
          :input_message_count,
          :input_tokens,
          :output_tokens,
          :estimated_cost_micros,
          :provider_actual_cost_micros,
          :latency_ms,
          :error_type,
          :finish_reason,
          :contract_failure,
          :failure_category,
          :failure_subcategory,
          :retry_economics,
          :same_route_retry,
          :route_fallback,
          :capability_gap_recoverable,
          :capability_gap_recovered,
          :capability_gap_category,
          :capability_gap_recovery_reason,
          :reasoning_enabled,
          :reasoning_effort,
          :reasoning_format,
          :reasoning_exclude,
          :reasoning_policy,
          :inserted_at,
          :updated_at
        ]),
      session: audit.session,
      turn: audit.turn,
      evidence_levels: %{
        summary: "Outcome, mode, route, retry, healing, usage, and timings.",
        diagnostics:
          "Allowlisted provider path, contract, tool-call, workflow, and prompt references.",
        raw_safe: "Sanitized structures and safe metadata only; no raw provider bodies."
      },
      counts: %{
        provider_path_events: length(audit.provider_path_events),
        provider_path_statistics: length(audit.provider_path_statistics),
        prompt_manifests: length(audit.context_manifests),
        structured_outputs: length(audit.structured_output_audits),
        tool_loop_audits: length(audit.tool_loop_audits),
        workflow_state_snapshots: length(audit.workflow_state_snapshots),
        workflow_steps: length(audit.workflow_steps),
        retrieval_traces: length(audit.retrieval_traces),
        sibling_attempts: length(audit.sibling_attempts)
      },
      raw_provider_body_available?: false
    }
  end

  defp safe_attempt_row(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}

    %{
      id: attempt.id,
      attempt_number: attempt.attempt_number,
      workflow_phase: metadata["workflow_phase"],
      turn_id: nil,
      route_id: metadata["route_id"],
      provider: attempt.provider,
      model: attempt.model,
      status: attempt.status,
      error_type: attempt.error_type,
      failure_category: metadata["failure_category"],
      failure_subcategory: metadata["failure_subcategory"],
      retry_economics: metadata["retry_economics"],
      same_route_retry: metadata["same_route_retry"],
      route_fallback: metadata["route_fallback"],
      capability_gap_recoverable: metadata["capability_gap_recoverable"],
      capability_gap_recovered: metadata["capability_gap_recovered"],
      capability_gap_category: metadata["capability_gap_category"],
      capability_gap_recovery_reason: metadata["capability_gap_recovery_reason"],
      contract_failure: metadata["contract_failure"],
      latency_ms: attempt.latency_ms,
      wall_time_ms: metadata["wall_elapsed_ms"] || attempt.latency_ms,
      provider_time_ms: metadata["provider_elapsed_ms"],
      inserted_at: attempt.inserted_at,
      total_tokens: (attempt.input_tokens || 0) + (attempt.output_tokens || 0),
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      provider_usage_total_tokens: metadata["provider_usage_total_tokens"],
      estimated_cost_micros: attempt.estimated_cost_micros || 0,
      provider_actual_cost_micros: attempt.provider_actual_cost_micros,
      usage_source: metadata["usage_source"] || fallback_usage_source(attempt)
    }
  end

  defp attach_sibling_diagnoses(rows) do
    Enum.map(rows, fn row ->
      recovered =
        Enum.any?(rows, fn candidate ->
          candidate.status == "succeeded" and later_attempt?(candidate, row)
        end)

      diagnosis = FailureDiagnosis.diagnose(row, recovered: recovered)
      Map.put(row, :diagnosis, diagnosis && diagnosis.category)
    end)
  end

  defp retry_or_fallback?(attempt) do
    present?(attempt.response_retry_decision) or truthy?(attempt.ordered_route_exhausted) or
      present?(attempt.ordered_route_fallback_reason) or present?(attempt.terminal_failure_reason)
  end

  defp route_position_label(attempt) do
    case {attempt.ordered_route_index, attempt.ordered_route_count} do
      {index, count} when index not in [nil, ""] and count not in [nil, ""] ->
        "#{index} of #{count}"

      _other ->
        "unavailable"
    end
  end

  defp sibling_success_after?(attempt, sibling_attempts) do
    Enum.any?(sibling_attempts, fn sibling ->
      sibling.status == "succeeded" and later_attempt?(sibling, attempt)
    end)
  end

  defp provider_id(%{io_audit: %{} = io}) do
    io.provider_generation_id || io.provider_body_id || io.openrouter_endpoint_id || "unavailable"
  end

  defp provider_id(%{attempt: %{provider_correlation: correlation}}) when is_map(correlation) do
    correlation["generation_id"] || correlation["body_id"] || "unavailable"
  end

  defp provider_id(_audit), do: "unavailable"

  defp io_value(nil, _field), do: nil
  defp io_value(%{} = audit, field), do: Map.get(audit, field)

  defp structural_payload(nil, _field), do: %{}

  defp structural_payload(%{} = audit, field) do
    case Map.get(audit, field) do
      %{} = payload -> payload
      _payload -> %{}
    end
  end

  defp missing_field(field, value) when value in [nil, "", "unavailable"], do: field
  defp missing_field(field, %{} = value) when map_size(value) == 0, do: field
  defp missing_field(_field, _value), do: nil

  defp unavailable(value) when value in [nil, ""], do: "unavailable"
  defp unavailable(value), do: value

  defp short_sha(value) when is_binary(value) and value != "", do: String.slice(value, 0, 12)
  defp short_sha(_value), do: "unavailable"

  defp truthy?(value), do: value in [true, "true", 1, "1"]

  defp present?(value), do: value not in [nil, ""]

  defp safe_attempt_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.take(@safe_attempt_metadata_keys)
    |> Map.update("openrouter", %{}, &safe_provider_metadata/1)
    |> Map.update("provider_pacing", %{}, &safe_provider_metadata/1)
    |> Map.update("provider_retry", %{}, &safe_provider_metadata/1)
    |> JSONSanitizer.sanitize()
  end

  defp safe_attempt_metadata(_metadata), do: %{}

  defp safe_provider_correlation(correlation) when is_map(correlation) do
    correlation
    |> Map.take(["generation_id", "body_id", "http_status", "received", "finish_reason"])
    |> JSONSanitizer.sanitize()
  end

  defp safe_provider_correlation(_correlation), do: %{}

  defp safe_provider_metadata(metadata) when is_map(metadata),
    do: JSONSanitizer.sanitize(metadata)

  defp safe_provider_metadata(_metadata), do: %{}

  defp recovered_after?(%Attempt{} = attempt, sibling_attempts) do
    Enum.any?(sibling_attempts, fn sibling ->
      sibling.status == "succeeded" and later_attempt?(sibling, attempt)
    end)
  end

  defp later_attempt?(candidate, attempt) do
    case DateTime.compare(candidate.inserted_at, attempt.inserted_at) do
      :gt -> true
      :eq -> candidate.id > attempt.id
      :lt -> false
    end
  end

  defp fallback_usage_source(%Attempt{provider_actual_cost_micros: cost})
       when is_integer(cost) and cost > 0,
       do: "provider_actual"

  defp fallback_usage_source(%Attempt{input_tokens: input, output_tokens: output})
       when is_integer(input) or is_integer(output),
       do: "local_estimate"

  defp fallback_usage_source(%Attempt{}), do: "missing_provider_usage"

  defp safe_session(%Session{} = session) do
    %{
      id: session.public_id,
      status: session.status,
      origin: session.origin,
      inserted_at: session.inserted_at,
      last_seen_at: session.last_seen_at
    }
  end

  defp safe_session(_session), do: nil

  defp safe_turn(%Turn{} = turn) do
    %{
      id: turn.public_id,
      status: turn.status,
      public_status: turn.public_status,
      retry_count: turn.retry_count,
      inserted_at: turn.inserted_at,
      completed_at: turn.completed_at
    }
  end

  defp safe_turn(_turn), do: nil

  defp safe_message(%Message{} = message) do
    %{
      id: message.id,
      role: message.role,
      sequence: message.sequence,
      content_redacted: message.content_redacted,
      inserted_at: message.inserted_at
    }
  end

  defp safe_message(_message), do: nil

  defp safe_context_manifest(manifest) do
    safe_manifest =
      PromptManifest.scrub(%{
        "layers" => manifest.layers || [],
        "source_tokens" => manifest.source_tokens || %{},
        "input_token_estimate" => manifest.input_token_estimate || 0,
        "memory_snapshot" => manifest.memory_snapshot || %{},
        "summary_snapshot" => manifest.summary_snapshot || %{},
        "transcript_range" => manifest.transcript_range || %{},
        "recall" => manifest.recall || %{},
        "metadata" => manifest.metadata || %{}
      })

    %{
      id: manifest.id,
      llm_attempt_id: manifest.llm_attempt_id,
      workflow_phase: manifest.workflow_phase,
      input_message_count: manifest.input_message_count,
      input_token_estimate: safe_manifest["input_token_estimate"],
      layers: safe_manifest["layers"],
      source_tokens: safe_manifest["source_tokens"],
      memory_snapshot: safe_manifest["memory_snapshot"],
      summary_snapshot: safe_manifest["summary_snapshot"],
      transcript_range: safe_manifest["transcript_range"],
      recall: safe_manifest["recall"],
      metadata: safe_manifest["metadata"],
      inserted_at: manifest.inserted_at
    }
  end

  defp safe_workflow_step(%WorkflowStep{} = step) do
    %{
      id: step.id,
      step_index: step.step_index,
      stage: step.stage,
      status: step.status,
      metadata:
        step.metadata
        |> Kernel.||(%{})
        |> Map.take(@safe_workflow_step_metadata_keys),
      inserted_at: step.inserted_at
    }
  end

  defp safe_retrieval_trace(%RetrievalTrace{} = trace) do
    %{
      id: trace.public_id,
      query_redacted: trace.query_redacted,
      retrieval_mode: trace.retrieval_mode,
      top_k: trace.top_k,
      result_count: trace.result_count,
      live_facts_status: trace.live_facts_status,
      items: trace.items || [],
      inserted_at: trace.inserted_at
    }
  end

  defp requested_model(%Attempt{metadata: metadata, model: model}) when is_map(metadata) do
    metadata["requested_model"] || model
  end

  defp requested_model(%Attempt{model: model}), do: model

  defp scoped_association(schema, %Scope{} = scope) do
    from(row in schema, where: row.tenant_id == ^scope.tenant_id)
  end

  defp normalize_spend_attempt(%{} = attempt, opts) do
    default_turn_id = Keyword.get(opts, :turn_id)

    if present?(field_value(attempt, :turn_id)) or !present?(default_turn_id) do
      attempt
    else
      Map.put(attempt, :turn_id, default_turn_id)
    end
  end

  defp normalize_spend_attempt(_attempt, _opts), do: nil

  defp failed_spend_attempt?(attempt), do: field_value(attempt, :status) in ["failed", "retrying"]

  defp provider_tokens(attempt) do
    case integer_field(attempt, :provider_usage_total_tokens) do
      tokens when tokens > 0 ->
        tokens

      _tokens ->
        integer_field(attempt, :input_tokens) + integer_field(attempt, :output_tokens)
    end
  end

  defp phase_spend(attempts) do
    attempts
    |> Enum.group_by(&(field_value(&1, :workflow_phase) || "unavailable"))
    |> Enum.map(fn {phase, rows} ->
      failed_rows = Enum.filter(rows, &failed_spend_attempt?/1)

      %{
        phase: phase,
        attempt_count: length(rows),
        failed_attempt_count: length(failed_rows),
        provider_tokens: Enum.reduce(rows, 0, &(&2 + provider_tokens(&1))),
        failed_provider_tokens: Enum.reduce(failed_rows, 0, &(&2 + provider_tokens(&1))),
        estimated_cost_micros: sum_field(rows, :estimated_cost_micros),
        provider_actual_cost_micros: sum_field(rows, :provider_actual_cost_micros)
      }
    end)
    |> Enum.sort_by(&{-&1.provider_tokens, &1.phase})
  end

  defp most_expensive_turn(attempts) do
    attempts
    |> Enum.group_by(&field_value(&1, :turn_id))
    |> Enum.reject(fn {turn_id, _rows} -> turn_id in [nil, ""] end)
    |> Enum.map(fn {turn_id, rows} ->
      %{
        turn_id: turn_id,
        attempt_count: length(rows),
        provider_tokens: Enum.reduce(rows, 0, &(&2 + provider_tokens(&1))),
        estimated_cost_micros: sum_field(rows, :estimated_cost_micros),
        provider_actual_cost_micros: sum_field(rows, :provider_actual_cost_micros)
      }
    end)
    |> case do
      [] ->
        nil

      rows ->
        Enum.max_by(
          rows,
          &{&1.provider_actual_cost_micros, &1.estimated_cost_micros, &1.provider_tokens}
        )
    end
  end

  defp cost_basis([]), do: :no_spend

  defp cost_basis(attempts) do
    if Enum.any?(attempts, &(integer_field(&1, :provider_actual_cost_micros) > 0)) do
      :provider_actual_available
    else
      :local_estimate_only
    end
  end

  defp sum_field(rows, field), do: Enum.reduce(rows, 0, &(&2 + integer_field(&1, field)))

  defp percent(_numerator, 0), do: nil
  defp percent(numerator, denominator), do: min(100, round(numerator * 100 / denominator))

  defp integer_field(map, field), do: map |> field_value(field) |> integer()

  defp integer(value) when is_integer(value) and value >= 0, do: value

  defp integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer >= 0 -> integer
      _other -> 0
    end
  end

  defp integer(_value), do: 0

  defp field_value(%{} = map, field) when is_atom(field) do
    case Map.fetch(map, field) do
      {:ok, value} -> value
      :error -> Map.get(map, Atom.to_string(field))
    end
  end

  defp field_value(_map, _field), do: nil

  defp turn_id(%{turn: %{id: id}}), do: id
  defp turn_id(_audit), do: nil
end
