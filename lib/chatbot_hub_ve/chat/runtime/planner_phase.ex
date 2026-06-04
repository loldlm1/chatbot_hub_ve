defmodule ChatbotHubVe.Chat.Runtime.PlannerPhase do
  @moduledoc """
  Planned-answer planner phase execution and planner-only answer completion.

  `ChatbotHubVe.Chat` remains the public context facade. Shared provider,
  attempt, workflow-step, and message operations are injected until the later
  runtime slices extract those boundaries.
  """

  alias ChatbotHubVe.AgentMemory.MemoryGuard
  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.OpenRouterModelFallbackRetry
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.StructuredOutputAudits
  alias ChatbotHubVe.LLM.Usage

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

    with {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_phase).(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             llm_opts: llm_opts,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             attempt_number: attempt_number
           }),
         {:ok, result} <-
           handle_successful_response_with_retry(%{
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
             allow_initial_final_answer?: Map.get(opts, :allow_initial_final_answer?, false),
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

  defp handle_successful_response_with_retry(%{} = opts) do
    case handle_successful_response(opts) do
      {:error, %{reason: %LLMError{} = error} = failure} ->
        maybe_retry_openrouter_primary_model_contract(opts, failure, error)

      result ->
        result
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

  defp maybe_retry_openrouter_primary_model_contract(%{} = opts, failure, %LLMError{} = error) do
    cond do
      OpenRouterModelFallbackRetry.eligible?(opts, error) ->
        retry_openrouter_primary_model_contract(opts, failure)

      OpenRouterModelFallbackRetry.ordered_route_fallback_eligible?(
        opts,
        error,
        failure.attempts
      ) ->
        retry_openrouter_ordered_route_fallback(opts, failure, error)

      true ->
        {:error, failure}
    end
  end

  defp retry_openrouter_primary_model_contract(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: llm_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts}
       ) do
    retry_opts =
      opts
      |> OpenRouterModelFallbackRetry.retry_opts(llm_opts)
      |> Keyword.put(:phase_retry_index, retry_index(llm_opts))

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase).(%{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: retry_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt_number: next_attempt_number
         }) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:llm_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response_with_retry()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

  defp retry_openrouter_ordered_route_fallback(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: llm_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts},
         %LLMError{} = error
       ) do
    retry_opts =
      opts
      |> OpenRouterModelFallbackRetry.ordered_route_fallback_opts(llm_opts, attempts, error)
      |> Keyword.put(:phase_retry_index, retry_index(llm_opts))

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase).(%{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           llm_opts: retry_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt_number: next_attempt_number
         }) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:llm_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response_with_retry()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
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

  defp retry_index(llm_opts), do: Keyword.get(llm_opts, :phase_retry_index, 0) + 1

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
