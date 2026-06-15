defmodule AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhase do
  @moduledoc """
  Planned-answer planner phase execution and planner-only answer completion.

  `AgenticAssistantPlatformVe.Chat` remains the public context facade. Shared provider,
  attempt, workflow-step, and message operations are injected until the later
  runtime slices extract those boundaries.
  """

  alias AgenticAssistantPlatformVe.AgentMemory.MemoryGuard
  alias AgenticAssistantPlatformVe.Chat.PlannerDecision
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.LLM.Usage

  def run(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    planner_prompt = Map.fetch!(opts, :planner_prompt)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)
    workflow_phase = Map.get(opts, :workflow_phase, "planner")
    planner_stage = Map.get(opts, :planner_stage, "initial_plan")
    allowed_next_actions = Map.get(opts, :allowed_next_actions, [])
    prior_attempts = Map.get(opts, :prior_attempts, [])
    attempt_number = Map.get(opts, :attempt_number, length(prior_attempts) + 1)
    allow_initial_final_answer? = Map.get(opts, :allow_initial_final_answer?, false)

    step =
      call!(ops, :start_workflow_step).(
        scope,
        attrs,
        "planner",
        %{
          "workflow_contract" => workflow_contract,
          "workflow_phase" => workflow_phase,
          "planner_stage" => planner_stage,
          "allowed_next_actions" => allowed_next_actions
        }
      )

    request =
      call!(ops, :build_phase_request).(
        scope,
        session,
        planner_prompt,
        attrs,
        grounding_context,
        workflow_phase,
        PlannerDecision.response_format(),
        ReasoningPolicy.for(:planner)
      )
      |> put_planner_stage_metadata(planner_stage, allowed_next_actions)

    llm_opts =
      llm_opts
      |> planner_opts()
      |> put_phase_call_metadata("planner", prior_attempts)

    with :ok <- maybe_cancel_workflow(ops, scope, attrs, "before_planner_provider"),
         {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_strict_phase).(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             llm_opts: llm_opts,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             attempt_number: attempt_number,
             workflow_cancel_check:
               workflow_cancel_check(ops, scope, attrs, "planner_provider_attempt"),
             validator: fn response ->
               validate_planner_response(
                 response,
                 planner_stage,
                 allowed_next_actions,
                 allow_initial_final_answer?
               )
             end
           }),
         {:ok, result} <-
           handle_successful_response(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             llm_opts: llm_opts,
             started_attempt: started_attempt,
             attempts: prior_attempts ++ failed_attempts,
             response: response,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             workflow_phase: workflow_phase,
             planner_stage: planner_stage,
             allowed_next_actions: allowed_next_actions,
             allow_initial_final_answer?: allow_initial_final_answer?,
             ops: ops
           }) do
      workflow_step_metadata =
        %{
          "planner_stage" => planner_stage,
          "allowed_next_actions" => allowed_next_actions
        }
        |> Map.merge(Map.get(result, :planner_context_metadata, %{}))
        |> Map.merge(PlannerDecision.safe_metadata(result.decision))

      call!(ops, :complete_workflow_step).(
        scope,
        step,
        "succeeded",
        result.attempt,
        workflow_step_metadata
      )

      {:ok,
       result
       |> Map.take([:decision, :attempt, :attempts])
       |> Map.put(:workflow_step, step)
       |> Map.put(:planner_stage, planner_stage)
       |> Map.put(:allowed_next_actions, allowed_next_actions)}
    else
      {:cancelled, _turn} = cancelled ->
        call!(ops, :complete_workflow_step).(
          scope,
          step,
          "skipped",
          nil,
          %{"reason" => "cancelled", "cancellation_checkpoint" => "planner"}
        )

        cancelled

      {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
        attempts = merge_attempts(prior_attempts, attempts)

        attempts =
          annotate_failed_planner_attempts(
            scope,
            attempts,
            workflow_phase,
            planner_stage,
            allowed_next_actions
          )

        failed_attempt = List.last(attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)

        {:error,
         %{session: session, user_message: user_message, attempts: attempts, reason: error}}
    end
  end

  defp handle_successful_response(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    started_attempt = Map.fetch!(opts, :started_attempt)
    attempts = Map.fetch!(opts, :attempts)
    response = Map.fetch!(opts, :response)
    workflow_phase = Map.get(opts, :workflow_phase, "planner")
    planner_stage = Map.get(opts, :planner_stage)
    allowed_next_actions = Map.get(opts, :allowed_next_actions, [])
    planner_context_metadata = planner_context_metadata(Map.fetch!(opts, :request))

    case PlannerDecision.from_response(response,
           planner_stage: planner_stage,
           allowed_next_actions: allowed_next_actions,
           allow_initial_final_answer?: Map.get(opts, :allow_initial_final_answer?, false)
         ) do
      {:ok, decision} ->
        decision = maybe_recover_fast_path_boundary(decision)

        {:ok, planner_attempt} =
          Attempts.mark_intermediate_succeeded(
            scope,
            started_attempt,
            response,
            %{"workflow_phase" => workflow_phase, "planner_stage" => planner_stage}
            |> Map.merge(planner_context_metadata)
            |> Map.merge(PlannerDecision.safe_metadata(decision))
          )

        _ignored = StructuredOutputAudits.capture_response(scope, planner_attempt, response)

        {:ok,
         %{
           decision: decision,
           attempt: planner_attempt,
           attempts: attempts ++ [planner_attempt],
           planner_context_metadata: planner_context_metadata
         }}

      {:error, %LLMError{} = error} ->
        error = planner_stage_error(error, planner_stage, allowed_next_actions)

        {:ok, failed_attempt} =
          Attempts.mark_failed_from_response(scope, started_attempt, error, response)

        _ignored =
          StructuredOutputAudits.capture_response(scope, failed_attempt, response,
            contract_failure: error.metadata["contract_failure"]
          )

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}
    end
  end

  defp planner_opts(llm_opts) do
    if Keyword.get(llm_opts, :provider) in [:openrouter, "openrouter"] do
      llm_opts
      |> Keyword.put(:tools_enabled, false)
      |> Keyword.put(:structured_outputs, true)
    else
      llm_opts
    end
  end

  defp put_phase_call_metadata(llm_opts, attempt_type, prior_attempts) do
    llm_opts
    |> Keyword.put(:attempt_type, attempt_type)
    |> Keyword.put(:phase_call_index, successful_attempt_count(prior_attempts) + 1)
    |> Keyword.put_new(:phase_retry_index, 0)
  end

  defp put_planner_stage_metadata(request, planner_stage, allowed_next_actions) do
    %{
      request
      | metadata:
          request.metadata
          |> Map.put("planner_stage", planner_stage)
          |> Map.put("allowed_next_actions", allowed_next_actions)
    }
  end

  defp workflow_cancel_check(ops, scope, attrs, prefix) do
    fn checkpoint ->
      maybe_cancel_workflow(ops, scope, attrs, "#{prefix}:#{checkpoint}")
    end
  end

  defp maybe_cancel_workflow(ops, scope, attrs, checkpoint) do
    case Map.get(ops, :maybe_cancel_workflow) do
      fun when is_function(fun, 3) -> fun.(scope, attrs, checkpoint)
      _other -> :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp validate_planner_response(
         %Response{} = response,
         planner_stage,
         allowed_next_actions,
         allow_initial_final_answer?
       ) do
    case PlannerDecision.from_response(response,
           planner_stage: planner_stage,
           allowed_next_actions: allowed_next_actions,
           allow_initial_final_answer?: allow_initial_final_answer?
         ) do
      {:ok, decision} ->
        case validate_planner_fast_path_decision(decision) do
          :ok ->
            {:ok, decision}

          {:error, %LLMError{} = error} ->
            if RecommendationPresentation.recoverable_planner_fast_path_boundary?(error) do
              {:ok, decision}
            else
              {:error, planner_stage_error(error, planner_stage, allowed_next_actions)}
            end
        end

      {:error, %LLMError{} = error} ->
        {:error, planner_stage_error(error, planner_stage, allowed_next_actions)}
    end
  end

  defp maybe_recover_fast_path_boundary(%{} = decision) do
    case validate_planner_fast_path_decision(decision) do
      {:error, %LLMError{} = error} ->
        if RecommendationPresentation.recoverable_planner_fast_path_boundary?(error) do
          capability_gap_decision(decision, error)
        else
          decision
        end

      _ok ->
        decision
    end
  end

  defp capability_gap_decision(%{} = decision, %LLMError{} = error) do
    metadata = error.metadata

    Map.merge(decision, %{
      turn_action: "capability_gap",
      completion_mode: "needs_evidence",
      needs_tools: false,
      needs_clarification: false,
      simple_answer_text: "",
      clarification_question: "",
      tool_objective: "",
      evidence_gap: "none",
      capability_gap_category:
        RecommendationPresentation.planner_fast_path_capability_gap_category(error),
      capability_gap_recovered: true,
      capability_gap_recovery_reason: metadata["capability_gap_recovery_reason"],
      fast_path_boundary_categories: metadata["unsupported_claim_categories"],
      fast_path_boundary_claim_kinds: metadata["unsupported_claim_kinds"]
    })
  end

  defp validate_planner_fast_path_decision(%{completion_mode: "answer_now"} = decision) do
    RecommendationPresentation.validate_planner_fast_path(
      decision.simple_answer_text,
      "planner_simple_answer"
    )
  end

  defp validate_planner_fast_path_decision(%{completion_mode: "needs_clarification"} = decision) do
    RecommendationPresentation.validate_planner_fast_path(
      decision.clarification_question,
      "planner_clarification"
    )
  end

  defp validate_planner_fast_path_decision(_decision), do: :ok

  defp planner_stage_error(%LLMError{} = error, planner_stage, allowed_next_actions) do
    metadata =
      error.metadata
      |> Map.put("planner_stage", planner_stage)
      |> Map.put("allowed_next_actions", allowed_next_actions)

    %{error | metadata: metadata}
  end

  defp successful_attempt_count(attempts) when is_list(attempts) do
    Enum.count(attempts, &(&1.status == "succeeded"))
  end

  defp merge_attempts(prior_attempts, attempts) do
    (List.wrap(prior_attempts) ++ List.wrap(attempts))
    |> Enum.reverse()
    |> Enum.uniq_by(&attempt_key/1)
    |> Enum.reverse()
  end

  defp attempt_key(%{id: id}) when is_integer(id), do: {:id, id}
  defp attempt_key(attempt), do: {:term, :erlang.phash2(attempt)}

  defp annotate_failed_planner_attempts(
         scope,
         attempts,
         workflow_phase,
         planner_stage,
         allowed_next_actions
       ) do
    Enum.map(attempts, fn
      %{status: "failed", metadata: metadata} = attempt when is_map(metadata) ->
        if failed_planner_attempt?(metadata, workflow_phase) do
          metadata =
            metadata
            |> put_missing_planner_metadata("workflow_phase", workflow_phase)
            |> put_missing_planner_metadata("planner_stage", planner_stage)
            |> put_missing_planner_metadata("allowed_next_actions", allowed_next_actions)
            |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
            |> Map.new()

          case Attempts.merge_metadata(scope, attempt, metadata) do
            {:ok, updated_attempt} -> updated_attempt
            _error -> attempt
          end
        else
          attempt
        end

      attempt ->
        attempt
    end)
  end

  defp failed_planner_attempt?(metadata, workflow_phase) do
    case metadata["workflow_phase"] do
      nil -> workflow_phase == "planner"
      "planner" -> workflow_phase == "planner"
      _other -> false
    end
  end

  defp put_missing_planner_metadata(metadata, key, value) do
    if Map.get(metadata, key) in [nil, "", []] do
      Map.put(metadata, key, value)
    else
      metadata
    end
  end

  defp planner_context_metadata(request) do
    context_manifest = request.metadata["context_manifest"] || %{}
    layers = context_layer_names(context_manifest)
    agent_memory_layers = Enum.filter(layers, &agent_memory_layer?/1)

    %{
      "planner_context_layers" => layers,
      "planner_agent_memory_layers" => agent_memory_layers,
      "planner_agent_memory_context_read_only" =>
        get_in(context_manifest, ["metadata", "agent_memory_context_read_only"]) == true,
      "planner_memory_write_allowed" =>
        get_in(context_manifest, ["metadata", "planner_memory_write_allowed"]) == true
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  defp context_layer_names(%{} = context_manifest) do
    context_manifest
    |> Map.get("layers", [])
    |> Enum.map(fn
      %{"name" => name} when is_binary(name) -> name
      _layer -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp context_layer_names(_context_manifest), do: []

  defp agent_memory_layer?(name) do
    name in [
      "summary",
      "current_state",
      "peer_card",
      "commitments",
      "relevant_conclusions",
      "contradictions",
      "negative_findings"
    ]
  end

  def maybe_complete_fast_path(
        %{
          planner_state: %{decision: %{completion_mode: "answer_now"} = decision}
        } = opts
      ) do
    complete_fast_path(opts, decision.simple_answer_text, "planner_simple_answer")
  end

  def maybe_complete_fast_path(
        %{
          planner_state: %{decision: %{completion_mode: "needs_clarification"} = decision}
        } = opts
      ) do
    complete_fast_path(opts, decision.clarification_question, "planner_clarification")
  end

  def maybe_complete_fast_path(
        %{
          planner_state: %{decision: %{completion_mode: "cannot_answer_safely"} = decision}
        } = opts
      ) do
    complete_fast_path(opts, decision.clarification_question, "planner_cannot_answer_safely")
  end

  def maybe_complete_fast_path(%{}), do: :continue

  defp complete_fast_path(%{} = opts, answer_text, answer_source) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    attrs = Map.fetch!(opts, :attrs)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    ops = Map.fetch!(opts, :ops)

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "answer", %{
        "workflow_contract" => workflow_contract,
        "completion_mode" => planner_state.decision.completion_mode,
        "answer_source" => answer_source
      })

    with :ok <-
           MemoryGuard.validate_planner_answer(%{
             scope: scope,
             session: session,
             user_message: user_message,
             planner_state: planner_state,
             answer_text: answer_text,
             answer_source: answer_source
           }),
         :ok <- RecommendationPresentation.validate_planner_fast_path(answer_text, answer_source),
         planner_attempt <- planner_fast_path_attempt(planner_state.attempts),
         response <- planner_fast_path_response(answer_text, planner_attempt, answer_source),
         {:ok, %{session: session, message: assistant_message}} <-
           call!(ops, :append_assistant_message).(
             scope,
             session,
             response.content,
             metadata: call!(ops, :assistant_metadata).(response, %{})
           ) do
      call!(ops, :complete_workflow_step).(scope, step, "skipped", nil, %{
        "answer_source" => answer_source,
        "completion_mode" => planner_state.decision.completion_mode,
        "final_effort" => "planner_only",
        "reason" => "planner_only"
      })

      {:ok,
       %{
         session: session,
         user_message: user_message,
         assistant_message: assistant_message,
         grounding_context: nil,
         retrieval_trace: nil,
         attempt: planner_attempt,
         attempts: planner_state.attempts,
         runtime_warnings: []
       }}
    else
      {:error, %LLMError{} = error} ->
        failed_attempt = List.last(planner_state.attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: planner_state.attempts,
           reason: error
         }}

      {:error, reason} ->
        error =
          LLMError.invalid_response("Planner fast-path answer could not be stored", %{
            reason: inspect(reason)
          })

        failed_attempt = List.last(planner_state.attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: planner_state.attempts,
           reason: error
         }}
    end
  end

  defp planner_fast_path_response(answer_text, planner_attempt, answer_source) do
    %Response{
      content: answer_text,
      provider: (planner_attempt && planner_attempt.provider) || "planner",
      model: (planner_attempt && planner_attempt.model) || "planner_fast_path",
      usage: Usage.new(%{input_tokens: 0, output_tokens: 0}),
      metadata: %{
        "planner_fast_path" => true,
        "answer_source" => answer_source
      }
    }
  end

  defp planner_fast_path_attempt(attempts) when is_list(attempts) do
    attempts
    |> Enum.reverse()
    |> Enum.find(&(&1.status == "succeeded"))
  end

  defp planner_fast_path_attempt(_attempts), do: nil

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
