defmodule AgenticAssistantPlatformVe.Chat.Runtime.NativeToolOrchestratorPhase do
  @moduledoc """
  OpenRouter-native read-only tool orchestration for planned answers.

  Phase 42 keeps this module focused on one duty: ask the model for native
  tool calls, execute those calls server-side, and return compact tool state to
  the structured planner. It does not parse a structured response schema and it
  never writes customer-facing answers.
  """

  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.Runtime.ToolChainSummary
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudits
  alias AgenticAssistantPlatformVe.LLM.ToolPlanExecutor
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext

  def run(%{} = opts) do
    state = %{
      scope: Map.fetch!(opts, :scope),
      session: Map.fetch!(opts, :session),
      user_message: Map.fetch!(opts, :user_message),
      tool_prompt: Map.fetch!(opts, :tool_prompt),
      attrs: Map.fetch!(opts, :attrs),
      grounding_context: Map.fetch!(opts, :grounding_context),
      retrieval_trace: Map.fetch!(opts, :retrieval_trace),
      llm_opts: Map.fetch!(opts, :llm_opts),
      workflow_contract: Map.fetch!(opts, :workflow_contract),
      ops: Map.fetch!(opts, :ops),
      attempts: Map.get(opts, :prior_attempts, []),
      tool_round: Map.get(opts, :tool_round, 1)
    }

    if state.tool_round > max_native_tool_rounds(state.llm_opts) do
      fail_without_attempt(state, tool_loop_exhausted_error(state))
    else
      run_tool_attempt(state)
    end
  end

  defp run_tool_attempt(%{} = state) do
    step =
      call!(state.ops, :start_workflow_step).(state.scope, state.attrs, "tool", %{
        "workflow_contract" => state.workflow_contract,
        "workflow_phase" => "tool_orchestrator",
        "native_tool_orchestration" => true,
        "native_tool_round" => state.tool_round
      })

    request =
      call!(state.ops, :build_phase_request).(
        state.scope,
        state.session,
        state.tool_prompt,
        state.attrs,
        state.grounding_context,
        "tool_orchestrator",
        nil,
        ReasoningPolicy.for(:planner)
      )

    orchestrator_opts =
      state.llm_opts
      |> opts()
      |> put_phase_call_metadata("tool_orchestrator", state.attempts)

    state =
      Map.merge(state, %{step: step, request: request, orchestrator_opts: orchestrator_opts})

    case call!(state.ops, :complete_phase).(%{
           scope: state.scope,
           session: state.session,
           user_message: state.user_message,
           request: request,
           llm_opts: state.orchestrator_opts,
           grounding_context: state.grounding_context,
           retrieval_trace: state.retrieval_trace,
           attempt_number: length(state.attempts) + 1
         }) do
      {:ok, response, started_attempt, failed_attempts} ->
        state
        |> Map.put(:attempts, state.attempts ++ failed_attempts)
        |> handle_response(response, started_attempt)

      {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
        attempts = state.attempts ++ attempts
        failed_attempt = List.last(attempts)
        call!(state.ops, :fail_workflow_step).(state.scope, step, error, failed_attempt)

        {:error,
         %{
           session: state.session,
           user_message: state.user_message,
           attempts: attempts,
           reason: error
         }}
    end
  end

  defp handle_response(%{} = state, %Response{tool_calls: [_ | _]} = response, started_attempt) do
    with {:ok, tool_plan, _tool_calls} <- tool_plan_from_tool_calls(response.tool_calls),
         :ok <- call!(state.ops, :maybe_notify_tool_progress).(state.llm_opts),
         {:ok, tool_result} <- execute_native_tools(state, tool_plan),
         {:ok, intermediate_attempt} <-
           Attempts.mark_intermediate_succeeded(state.scope, started_attempt, response, %{
             "workflow_phase" => "tool_orchestrator",
             "native_tool_orchestration" => true,
             "native_tool_round" => state.tool_round,
             "native_tool_status" => native_tool_status(tool_result),
             "native_tool_names" => tool_result.tool_names
           }),
         grounding_context <- tool_result.grounding_context || state.grounding_context,
         tools_evidence <- tools_evidence(grounding_context, tool_result),
         tool_chain_summary <-
           ToolChainSummary.build(%{
             grounding_context: grounding_context,
             tools_evidence: tools_evidence,
             tool_results: tool_result.tool_results,
             tool_names: tool_result.tool_names,
             native_rounds: state.tool_round
           }) do
      call!(state.ops, :complete_workflow_step).(
        state.scope,
        state.step,
        "succeeded",
        intermediate_attempt,
        %{
          "native_tool_orchestration" => true,
          "native_tool_status" => native_tool_status(tool_result),
          "native_tool_round" => state.tool_round,
          "native_tool_names" => tool_result.tool_names,
          "tool_result_count" => tool_result.tool_result_count,
          "failed_tool_count" => tool_result.failed_tool_count,
          "tool_chain_evidence_status" => tool_chain_summary["evidence_status"],
          "tools_evidence" => tools_evidence
        }
      )

      capture_tool_audit(state, intermediate_attempt, nil, tool_chain_summary)

      {:ok,
       %{
         status: :needs_planner,
         tool_state: %{
           attempts: state.attempts ++ [intermediate_attempt],
           attempt: intermediate_attempt,
           workflow_step: state.step,
           tool_messages: [],
           grounding_context: grounding_context,
           tools_evidence: tools_evidence,
           tool_results: tool_result.tool_results,
           tool_names: tool_result.tool_names,
           tool_loop_conclusion: nil,
           tool_loop_assessment: %{},
           tool_chain_summary: tool_chain_summary,
           tool_rounds: state.tool_round,
           tool_round_limit_reached: tool_round_limit_reached?(state),
           candidate_count: candidate_count(grounding_context)
         }
       }}
    else
      {:error, %LLMError{} = error} ->
        fail_from_response(state, response, started_attempt, error)
    end
  end

  defp handle_response(%{} = state, %Response{} = response, started_attempt) do
    case tool_loop_conclusion(response.content) do
      nil ->
        fail_from_response(state, response, started_attempt, missing_message_content_error())

      conclusion ->
        complete_conclusion(state, response, started_attempt, conclusion)
    end
  end

  defp complete_conclusion(%{} = state, %Response{} = response, started_attempt, conclusion) do
    tool_chain_summary =
      ToolChainSummary.build(%{
        grounding_context: state.grounding_context,
        tools_evidence: %{"evidence_status" => "unknown"},
        tool_results: [],
        tool_names: [],
        native_rounds: state.tool_round
      })

    with {:ok, attempt} <-
           Attempts.mark_intermediate_succeeded(state.scope, started_attempt, response, %{
             "workflow_phase" => "tool_orchestrator",
             "native_tool_orchestration" => true,
             "native_tool_status" => "no_tool_conclusion",
             "native_tool_round" => state.tool_round,
             "tool_loop_conclusion_present" => true
           }) do
      call!(state.ops, :complete_workflow_step).(
        state.scope,
        state.step,
        "succeeded",
        attempt,
        %{
          "native_tool_orchestration" => true,
          "native_tool_status" => "no_tool_conclusion",
          "native_tool_round" => state.tool_round,
          "tool_loop_conclusion_present" => true
        }
      )

      capture_tool_audit(state, attempt, conclusion, tool_chain_summary)

      {:ok,
       %{
         status: :needs_planner,
         tool_state: %{
           attempts: state.attempts ++ [attempt],
           attempt: attempt,
           workflow_step: state.step,
           tool_messages: [],
           grounding_context: state.grounding_context,
           tools_evidence: nil,
           tool_results: [],
           tool_names: [],
           tool_loop_conclusion: conclusion,
           tool_loop_assessment: %{},
           tool_chain_summary: tool_chain_summary,
           tool_rounds: state.tool_round,
           tool_round_limit_reached: tool_round_limit_reached?(state),
           candidate_count: candidate_count(state.grounding_context)
         }
       }}
    end
  end

  defp execute_native_tools(%{} = state, tool_plan) do
    ToolPlanExecutor.execute(
      state.scope,
      state.grounding_context,
      tool_plan,
      call!(state.ops, :tool_execution_opts).(state.scope, state.attrs, state.llm_opts)
    )
  end

  defp tool_plan_from_tool_calls(tool_calls) when is_list(tool_calls) do
    tool_calls
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, [], []}, fn {tool_call, index}, {:ok, plan, calls} ->
      with {:ok, tool_call} <- normalize_tool_call(tool_call, index),
           {:ok, request} <- tool_request_from_tool_call(tool_call) do
        {:cont, {:ok, plan ++ [request], calls ++ [tool_call]}}
      else
        {:error, %LLMError{} = error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp normalize_tool_call(%{"function" => %{} = function} = tool_call, index) do
    id =
      case tool_call["id"] do
        id when is_binary(id) and id != "" -> id
        _other -> "native_tool_call_#{index}"
      end

    {:ok,
     tool_call
     |> Map.put("id", id)
     |> Map.put_new("type", "function")
     |> Map.put("function", function)}
  end

  defp normalize_tool_call(_tool_call, _index) do
    {:error,
     LLMError.invalid_response("Native tool call is invalid", %{
       "contract_failure" => "invalid_native_tool_call"
     })}
  end

  defp tool_request_from_tool_call(%{"function" => %{"name" => name, "arguments" => arguments}})
       when is_binary(name) do
    case decode_tool_arguments(arguments) do
      {:ok, arguments} -> {:ok, %{tool: name, arguments: arguments}}
      {:error, %LLMError{} = error} -> {:error, error}
    end
  end

  defp tool_request_from_tool_call(_tool_call) do
    {:error,
     LLMError.invalid_response("Native tool call function is invalid", %{
       "contract_failure" => "invalid_native_tool_call"
     })}
  end

  defp decode_tool_arguments(arguments) when is_map(arguments), do: {:ok, arguments}

  defp decode_tool_arguments(arguments) when is_binary(arguments) do
    case Jason.decode(arguments) do
      {:ok, %{} = decoded} ->
        {:ok, decoded}

      _error ->
        {:error,
         LLMError.invalid_response("Native tool call arguments are invalid", %{
           "contract_failure" => "invalid_native_tool_arguments"
         })}
    end
  end

  defp decode_tool_arguments(_arguments) do
    {:error,
     LLMError.invalid_response("Native tool call arguments are invalid", %{
       "contract_failure" => "invalid_native_tool_arguments"
     })}
  end

  defp tools_evidence(%RAGContext{} = context, tool_result) do
    metadata = context.metadata || %{}

    %{
      "evidence_status" => metadata["evidence_status"] || native_tool_status(tool_result),
      "server_retrieval_status" =>
        metadata["server_retrieval_status"] ||
          native_server_retrieval_status(context, tool_result),
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "candidate_count" => metadata["candidate_count"] || length(context.citations),
      "matched_count" => metadata["matched_count"] || length(context.citations),
      "filtered_count" => metadata["filtered_count"],
      "retrieved_candidate_count" =>
        metadata["retrieved_candidate_count"] || metadata["candidate_count"] ||
          length(context.citations),
      "usable_match_count" =>
        metadata["usable_match_count"] || metadata["matched_count"] || length(context.citations),
      "filtered_out_count" => metadata["filtered_out_count"] || metadata["filtered_count"],
      "ranking_strategy" => metadata["ranking_strategy"],
      "ranking_basis" => metadata["ranking_basis"],
      "price_filter" => metadata["price_filter"] || %{},
      "required_evidence" => metadata["required_evidence"] || [],
      "limitations" => metadata["limitations"] || [],
      "products" =>
        context.results
        |> Enum.zip(context.citations)
        |> Enum.map(fn {result, citation} -> citation_map(citation, result) end)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp tools_evidence(_context, tool_result) do
    %{
      "evidence_status" => native_tool_status(tool_result),
      "server_retrieval_status" => native_server_retrieval_status(nil, tool_result),
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "limitations" => ["No se recupero contexto de catalogo para esta herramienta."]
    }
  end

  defp citation_map(citation, result) do
    citation
    |> Map.from_struct()
    |> Map.take([
      :title,
      :description_excerpt,
      :external_id,
      :sku,
      :currency,
      :price,
      :price_ves,
      :price_usd,
      :reference_currency,
      :reference_price,
      :in_stock,
      :available,
      :purchasable,
      :facts_source
    ])
    |> Map.put(:match_signals, match_signals(result))
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp match_signals(%{score: score, retrieval_mode: retrieval_mode}) do
    %{
      "score" => if(is_number(score), do: Float.round(score, 4)),
      "retrieval_mode" => retrieval_mode
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp match_signals(_result), do: %{}

  defp capture_tool_audit(%{} = state, attempt, conclusion, tool_chain_summary) do
    _ignored =
      ToolLoopAudits.capture_conclusion(state.scope, attempt, %{
        tool_loop_conclusion: conclusion,
        tool_chain_summary: tool_chain_summary,
        native_tool_round: state.tool_round
      })

    :ok
  end

  defp opts(llm_opts) do
    llm_opts
    |> Keyword.put(:tools_enabled, true)
    |> Keyword.put(:tool_choice, "auto")
    |> Keyword.put(:final_answer_tool_loop_enabled, false)
    |> Keyword.delete(:allow_tools_with_response_format)
    |> Keyword.delete(:structured_outputs)
  end

  defp fail_from_response(%{} = state, response, started_attempt, %LLMError{} = error) do
    {:ok, failed_attempt} =
      Attempts.mark_failed_from_response(state.scope, started_attempt, error, response)

    call!(state.ops, :fail_workflow_step).(state.scope, state.step, error, failed_attempt)

    {:error,
     %{
       session: state.session,
       user_message: state.user_message,
       attempts: state.attempts ++ [failed_attempt],
       reason: error
     }}
  end

  defp fail_without_attempt(%{} = state, %LLMError{} = error) do
    {:error,
     %{
       session: state.session,
       user_message: state.user_message,
       attempts: state.attempts,
       reason: error
     }}
  end

  defp missing_message_content_error do
    LLMError.invalid_response("Native tool orchestrator returned no tool calls or content", %{
      "contract_failure" => "missing_message_content"
    })
  end

  defp tool_loop_exhausted_error(%{} = state) do
    LLMError.invalid_response("Native tool loop requested too many rounds", %{
      "contract_failure" => "native_tool_loop_exhausted",
      "max_native_tool_rounds" => max_native_tool_rounds(state.llm_opts)
    })
  end

  defp native_tool_status(%{failed_tool_count: failed}) when is_integer(failed) and failed > 0,
    do: "partial"

  defp native_tool_status(%{tool_result_count: count}) when is_integer(count) and count > 0,
    do: "sufficient"

  defp native_tool_status(_tool_result), do: "insufficient"

  defp native_server_retrieval_status(_context, %{failed_tool_count: failed})
       when is_integer(failed) and failed > 0,
       do: "tool_failure"

  defp native_server_retrieval_status(%RAGContext{} = context, _tool_result) do
    if Enum.empty?(context.citations || []) do
      "no_candidates"
    else
      "candidates_found"
    end
  end

  defp native_server_retrieval_status(_context, _tool_result), do: "no_candidates"

  defp candidate_count(%RAGContext{} = context), do: length(context.citations)
  defp candidate_count(_context), do: 0

  defp tool_loop_conclusion(content) when is_binary(content) do
    content = String.trim(content)

    if content == "" do
      nil
    else
      {redacted, _metadata} = Redactor.redact(content)
      redacted |> String.trim() |> String.slice(0, 1_200) |> blank_to_nil()
    end
  end

  defp tool_loop_conclusion(_content), do: nil

  defp max_native_tool_rounds(llm_opts) do
    llm_opts
    |> Keyword.get(:max_native_tool_rounds, 3)
    |> normalize_rounds()
  end

  defp normalize_rounds(value) when is_integer(value), do: value |> max(0) |> min(3)
  defp normalize_rounds(_value), do: 3

  defp tool_round_limit_reached?(%{} = state),
    do: state.tool_round >= max_native_tool_rounds(state.llm_opts)

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp put_phase_call_metadata(llm_opts, attempt_type, prior_attempts) do
    llm_opts
    |> Keyword.put(:attempt_type, attempt_type)
    |> Keyword.put(:phase_call_index, successful_attempt_count(prior_attempts) + 1)
    |> Keyword.put_new(:phase_retry_index, 0)
  end

  defp successful_attempt_count(attempts) when is_list(attempts) do
    Enum.count(attempts, &(&1.status == "succeeded"))
  end

  defp successful_attempt_count(_attempts), do: 0

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
