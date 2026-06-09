defmodule ChatbotHubVe.Chat.WorkflowStepStore do
  import Ecto.Query

  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.WorkflowStep
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  def list(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_tenant(scope, turn) do
      WorkflowStep
      |> where([step], step.tenant_id == ^scope.tenant_id and step.chat_turn_id == ^turn.id)
      |> order_by([step], asc: step.step_index, asc: step.id)
      |> Repo.all()
    end
  end

  def start(%Scope{} = scope, attrs, stage, metadata) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn ->
        next_index =
          WorkflowStep
          |> where([step], step.chat_turn_id == ^turn.id)
          |> select([step], coalesce(max(step.step_index), 0))
          |> Repo.one()
          |> Kernel.+(1)

        %WorkflowStep{}
        |> WorkflowStep.create_changeset(%{
          tenant_id: scope.tenant_id,
          chat_turn_id: turn.id,
          step_index: next_index,
          stage: stage,
          metadata: workflow_step_metadata(metadata)
        })
        |> Repo.insert()
        |> case do
          {:ok, step} -> step
          {:error, _changeset} -> nil
        end

      _other ->
        nil
    end
  end

  def complete(_scope, nil, _status, _attempt, _metadata), do: :ok

  def complete(%Scope{} = scope, %WorkflowStep{} = step, status, attempt, metadata) do
    attrs = %{
      status: status,
      llm_attempt_id: attempt && attempt.id,
      metadata: Map.merge(step.metadata || %{}, workflow_step_metadata(metadata))
    }

    case ensure_workflow_step_tenant(scope, step) do
      :ok ->
        step
        |> WorkflowStep.update_changeset(attrs)
        |> Repo.update()
        |> case do
          {:ok, _step} -> :ok
          {:error, _changeset} -> :ok
        end

      {:error, _reason} ->
        :ok
    end
  end

  def fail(%Scope{} = scope, step, %LLMError{} = error, attempt) do
    metadata =
      ((attempt && attempt.metadata) || %{})
      |> Map.merge(error.metadata || %{})

    complete(
      scope,
      step,
      "failed",
      attempt,
      metadata
      |> Map.take([
        "contract_failure",
        "planner_stage",
        "allowed_next_actions",
        "planner_output_length",
        "planner_output_sha256",
        "json_error_position",
        "json_error_token",
        "structured_output_requested",
        "structured_output_strict",
        "structured_output_schema_name",
        "structured_output_schema_sha256",
        "structured_output_schema_bytes",
        "response_format_sent",
        "tools_sent",
        "provider_require_parameters"
      ])
      |> Map.put("error_type", Atom.to_string(error.type))
    )
  end

  defp workflow_step_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), workflow_step_value(value)} end)
    |> Map.new()
    |> Map.take([
      "workflow_contract",
      "planner_stage",
      "planner_stage_echo",
      "allowed_next_actions",
      "answer_kind",
      "completion_mode",
      "catalog_intent",
      "needs_tool",
      "needs_tools",
      "tool_goal",
      "tool_objective",
      "tool_plan",
      "tool_names",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
      "retrieved_candidate_count",
      "tool_results",
      "tools_evidence",
      "needs_clarification",
      "recommended_final_effort",
      "normalized_query",
      "price_filter",
      "ranking_strategy",
      "required_evidence",
      "currency_source",
      "clarification_required",
      "simple_answer_available",
      "evidence_status",
      "server_retrieval_status",
      "evidence_judgement",
      "evidence_gap",
      "evidence_fit_reason",
      "query_revision",
      "query_history",
      "latest_query_change",
      "tool_activity_text",
      "matched_count",
      "filtered_count",
      "usable_match_count",
      "filtered_out_count",
      "price_basis",
      "ranking_basis",
      "ambiguity_status",
      "answer_source",
      "planner_source",
      "planner_fallback_reason",
      "contract_failure",
      "planner_output_length",
      "planner_output_sha256",
      "json_error_position",
      "json_error_token",
      "structured_output_requested",
      "structured_output_strict",
      "structured_output_schema_name",
      "structured_output_schema_sha256",
      "structured_output_schema_bytes",
      "response_format_sent",
      "tools_sent",
      "provider_require_parameters",
      "tool_name",
      "reason",
      "final_effort",
      "error_type",
      "prompt_budget_mode",
      "summary_id",
      "source_start_sequence",
      "source_end_sequence",
      "source_token_estimate",
      "summary_token_estimate",
      "provider",
      "model",
      "cancellation_checkpoint",
      "cancellation_source"
    ])
  end

  defp workflow_step_metadata(_metadata), do: %{}

  defp workflow_step_value(value) when is_binary(value), do: String.slice(value, 0, 160)
  defp workflow_step_value(value) when is_boolean(value), do: value
  defp workflow_step_value(value) when is_integer(value), do: value
  defp workflow_step_value(value) when is_list(value), do: Enum.map(value, &workflow_step_value/1)

  defp workflow_step_value(value) when is_map(value) do
    value
    |> Enum.map(fn {key, value} ->
      {to_string(key), workflow_step_value(value)}
    end)
    |> Map.new()
  end

  defp workflow_step_value(value), do: value |> inspect() |> String.slice(0, 160)

  defp ensure_workflow_step_tenant(%Scope{} = scope, %WorkflowStep{} = step) do
    if step.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_turn_tenant(%Scope{} = scope, %Turn{} = turn) do
    if turn.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end
end
