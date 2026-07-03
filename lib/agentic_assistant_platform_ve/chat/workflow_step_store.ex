defmodule AgenticAssistantPlatformVe.Chat.WorkflowStepStore do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def list(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_scope(scope, turn) do
      WorkflowStep
      |> where([step], step.tenant_id == ^scope.tenant_id and step.chat_turn_id == ^turn.id)
      |> order_by([step], asc: step.step_index, asc: step.id)
      |> Repo.all()
    end
  end

  def list(%RuntimeScope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_scope(scope, turn) do
      WorkflowStep
      |> scope_runtime_step(scope)
      |> where([step], step.chat_turn_id == ^turn.id)
      |> order_by([step], asc: step.step_index, asc: step.id)
      |> Repo.all()
    end
  end

  def start(scope, attrs, stage, metadata) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn ->
        with :ok <- ensure_turn_scope(scope, turn),
             {:ok, owner_attrs} <- owner_attrs(scope) do
          next_index =
            WorkflowStep
            |> where([step], step.chat_turn_id == ^turn.id)
            |> select([step], coalesce(max(step.step_index), 0))
            |> Repo.one()
            |> Kernel.+(1)

          %WorkflowStep{}
          |> WorkflowStep.create_changeset(
            owner_attrs
            |> Map.merge(%{
              chat_turn_id: turn.id,
              step_index: next_index,
              stage: stage,
              metadata: workflow_step_metadata(metadata)
            })
          )
          |> Repo.insert()
          |> case do
            {:ok, step} -> step
            {:error, _changeset} -> nil
          end
        else
          {:error, _reason} -> nil
        end

      _other ->
        nil
    end
  end

  def complete(_scope, nil, _status, _attempt, _metadata), do: :ok

  def complete(scope, %WorkflowStep{} = step, status, attempt, metadata) do
    attrs = %{
      status: status,
      llm_attempt_id: attempt && attempt.id,
      metadata: Map.merge(step.metadata || %{}, workflow_step_metadata(metadata))
    }

    case ensure_complete_scope(scope, step, attempt) do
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

  def fail(scope, step, %LLMError{} = error, attempt) do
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
      "workflow_runtime_source",
      "workflow_key",
      "workflow_public_id",
      "workflow_version_public_id",
      "assignment_public_id",
      "environment",
      "rollout_scope",
      "gate_decision_public_id",
      "eval_run_public_id",
      "live_eval_run_public_id",
      "graph_hash",
      "sidecar_hash",
      "compiled_hash",
      "compiler_version",
      "adoption_decision",
      "canary_strategy",
      "canary_selection",
      "observation_status",
      "rollback_recommendation",
      "blocked_reason",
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

  defp ensure_workflow_step_scope(%Scope{} = scope, %WorkflowStep{} = step) do
    if step.scope_type in [nil, "tenant"] and step.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_workflow_step_scope(
         %RuntimeScope{scope_type: "tenant"} = scope,
         %WorkflowStep{} = step
       ) do
    if step.scope_type == "tenant" and step.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_workflow_step_scope(
         %RuntimeScope{scope_type: "organization"} = scope,
         %WorkflowStep{} = step
       ) do
    if step.scope_type == "organization" and
         step.organization_id == scope.organization_id and
         step.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_workflow_step_scope(_scope, _step), do: {:error, :not_found}

  defp ensure_complete_scope(scope, %WorkflowStep{} = step, nil),
    do: ensure_workflow_step_scope(scope, step)

  defp ensure_complete_scope(scope, %WorkflowStep{} = step, %Attempt{} = attempt) do
    with :ok <- ensure_workflow_step_scope(scope, step),
         :ok <- ensure_attempt_scope(scope, attempt),
         %Turn{} = turn <- Repo.get(Turn, step.chat_turn_id),
         :ok <- ensure_turn_scope(scope, turn),
         :ok <- ensure_attempt_turn(attempt, turn) do
      :ok
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp ensure_complete_scope(_scope, _step, _attempt), do: {:error, :not_found}

  defp ensure_attempt_scope(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.scope_type in [nil, "tenant"] and attempt.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(%RuntimeScope{scope_type: "tenant"} = scope, %Attempt{} = attempt) do
    if attempt.scope_type == "tenant" and attempt.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Attempt{} = attempt
       ) do
    if attempt.scope_type == "organization" and
         attempt.organization_id == scope.organization_id and
         attempt.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_attempt_scope(_scope, _attempt), do: {:error, :not_found}

  defp ensure_attempt_turn(%Attempt{} = attempt, %Turn{} = turn) do
    cond do
      attempt.chat_session_id != turn.chat_session_id ->
        {:error, :not_found}

      not is_nil(attempt.user_message_id) and attempt.user_message_id != turn.user_message_id ->
        {:error, :not_found}

      true ->
        :ok
    end
  end

  defp ensure_turn_scope(%Scope{} = scope, %Turn{} = turn) do
    if turn.scope_type in [nil, "tenant"] and turn.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(%RuntimeScope{scope_type: "tenant"} = scope, %Turn{} = turn) do
    if turn.scope_type == "tenant" and turn.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(%RuntimeScope{scope_type: "organization"} = scope, %Turn{} = turn) do
    if turn.scope_type == "organization" and
         turn.organization_id == scope.organization_id and
         turn.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(_scope, _turn), do: {:error, :not_found}

  defp owner_attrs(%Scope{} = scope) do
    {:ok,
     %{
       scope_type: "tenant",
       tenant_id: scope.tenant_id,
       organization_id: nil
     }}
  end

  defp owner_attrs(%RuntimeScope{} = scope), do: {:ok, RuntimeScope.owner_attrs(scope)}
  defp owner_attrs(_scope), do: {:error, :not_found}

  defp scope_runtime_step(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(query, [step], step.scope_type == "tenant" and step.tenant_id == ^scope.tenant_id)
  end

  defp scope_runtime_step(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [step],
      step.scope_type == "organization" and
        step.organization_id == ^scope.organization_id and
        step.assistant_id == ^scope.assistant_id
    )
  end

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end
end
