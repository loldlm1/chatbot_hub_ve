defmodule ChatbotHubVe.AdminOperations.LLMAttemptAudit do
  @moduledoc """
  Tenant-scoped read model for one LLM attempt inspector page.
  """

  import Ecto.Query

  alias ChatbotHubVe.AdminOperations.FailureDiagnosis
  alias ChatbotHubVe.AdminOperations.WorkflowStateAudit
  alias ChatbotHubVe.Chat.ContextManifests
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.WorkflowStep
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.AttemptIOAudits
  alias ChatbotHubVe.LLM.ProviderPathEvents
  alias ChatbotHubVe.LLM.StructuredOutputAudits
  alias ChatbotHubVe.LLM.ToolLoopAudits
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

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
    prompt_budget_mode
    summary_id
    source_start_sequence
    source_end_sequence
    source_token_estimate
    summary_token_estimate
    provider
    model
  )

  def get(%Scope{} = scope, attempt_id) do
    with {:ok, id} <- normalize_attempt_id(attempt_id),
         %Attempt{} = attempt <- attempt(scope, id) do
      attempt_ids = [attempt.id]
      attempt_view = safe_attempt(attempt)
      io_audit = io_audit(scope, attempt)
      sibling_attempts = sibling_attempts(scope, attempt)
      recovered = recovered_after?(attempt, sibling_attempts)

      {:ok,
       %{
         attempt: attempt_view,
         diagnosis:
           FailureDiagnosis.diagnose(
             Map.put(
               attempt_view,
               :provider_http_status,
               io_audit && Map.get(io_audit, :provider_http_status)
             ),
             recovered: recovered
           ),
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
       }}
    else
      {:error, :invalid_id} -> {:error, :not_found}
      nil -> {:error, :not_found}
    end
  end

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
      ordered_route_index: metadata["ordered_route_index"],
      ordered_route_count: metadata["ordered_route_count"],
      route_retry_index: metadata["route_retry_index"],
      route_retry_budget: metadata["route_retry_budget"],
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
      strict_schema_failure_category: metadata["strict_schema_failure_category"],
      structured_output_requested: metadata["structured_output_requested"],
      response_parse_error: metadata["response_parse_error"],
      provider_correlation: metadata["provider_correlation"] || %{},
      openrouter: metadata["openrouter"] || %{},
      provider_pacing: metadata["provider_pacing"] || %{},
      provider_retry: metadata["provider_retry"] || %{},
      metadata: metadata,
      inserted_at: attempt.inserted_at,
      updated_at: attempt.updated_at
    }
  end

  defp safe_attempt_row(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}

    %{
      id: attempt.id,
      attempt_number: attempt.attempt_number,
      workflow_phase: metadata["workflow_phase"],
      provider: attempt.provider,
      model: attempt.model,
      status: attempt.status,
      error_type: attempt.error_type,
      contract_failure: metadata["contract_failure"],
      latency_ms: attempt.latency_ms,
      inserted_at: attempt.inserted_at,
      total_tokens: (attempt.input_tokens || 0) + (attempt.output_tokens || 0),
      provider_actual_cost_micros: attempt.provider_actual_cost_micros,
      usage_source: metadata["usage_source"] || fallback_usage_source(attempt)
    }
  end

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
end
