defmodule ChatbotHubVe.Chat.Runtime.NativeToolOrchestratorPhase do
  @moduledoc """
  OpenRouter-native tool orchestration for planned answers.

  The phase intentionally owns only tool reasoning and bounded tool execution.
  Final customer-facing catalog answers still go through the strict final
  answer phase so product cards and visible text remain backend-validated.
  """

  alias ChatbotHubVe.Chat.EvidenceContract
  alias ChatbotHubVe.Chat.OrchestrationDecision
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.ToolChainSummary
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.ToolPlanExecutor
  alias ChatbotHubVe.LLM.ToolLoopAudits
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @retryable_native_contract_failures ~w(
    invalid_native_orchestration_json
    missing_native_orchestration_fields
    invalid_native_orchestration_field
    missing_native_tool_call
  )

  def run(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    tool_prompt = Map.fetch!(opts, :tool_prompt)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    ops = Map.fetch!(opts, :ops)

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "planner", %{
        "workflow_contract" => workflow_contract,
        "native_tool_orchestration" => true
      })

    request =
      call!(ops, :build_phase_request).(
        scope,
        session,
        tool_prompt,
        attrs,
        grounding_context,
        "tool_orchestrator",
        OrchestrationDecision.response_format(),
        ReasoningPolicy.for(:planner)
      )

    orchestrator_opts = orchestrator_opts(llm_opts)

    case call!(ops, :complete_phase_with_fallback).(
           scope,
           session,
           user_message,
           request,
           orchestrator_opts,
           grounding_context,
           retrieval_trace,
           1
         ) do
      {:ok, response, started_attempt, failed_attempts} ->
        handle_response(
          %{
            scope: scope,
            session: session,
            user_message: user_message,
            request: request,
            attrs: attrs,
            grounding_context: grounding_context,
            retrieval_trace: retrieval_trace,
            llm_opts: llm_opts,
            orchestrator_opts: orchestrator_opts,
            workflow_contract: workflow_contract,
            planner_step: step,
            attempts: failed_attempts,
            tool_results: [],
            tool_names: [],
            tool_rounds: 0,
            tools_evidence: nil,
            ops: ops
          },
          response,
          started_attempt,
          1
        )

      {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
        failed_attempt = List.last(attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)

        {:error,
         %{session: session, user_message: user_message, attempts: attempts, reason: error}}
    end
  end

  defp handle_response(
         %{} = state,
         %Response{tool_calls: [_ | _]} = response,
         started_attempt,
         round
       ) do
    if round > max_native_tool_rounds(state.llm_opts) do
      fail_tool_loop_exhausted(state, response, started_attempt)
    else
      complete_tool_round(state, response, started_attempt, round)
    end
  end

  defp handle_response(%{} = state, %Response{} = response, started_attempt, _round) do
    if state.tool_names == [] do
      complete_direct_response(state, response, started_attempt)
    else
      complete_ready_for_final(state, response, started_attempt)
    end
  end

  defp complete_direct_response(%{} = state, %Response{} = response, started_attempt) do
    case OrchestrationDecision.normalize_response(response) do
      {:ok, decision} ->
        cond do
          missing_required_native_tool_call?(state, decision) ->
            retry_or_fail_orchestrator_response(
              state,
              response,
              started_attempt,
              missing_native_tool_call_error(decision),
              &force_search_catalog_retry/1
            )

          direct_orchestration_answer?(decision) ->
            complete_direct_answer(state, response, started_attempt, decision)

          true ->
            complete_ready_for_final(state, response, started_attempt, decision)
        end

      {:error, %LLMError{} = error} ->
        retry_or_fail_orchestrator_response(state, response, started_attempt, error)
    end
  end

  defp complete_direct_answer(%{} = state, %Response{} = response, started_attempt, decision) do
    with answer_text <- OrchestrationDecision.visible_answer(decision),
         :ok <-
           RecommendationPresentation.validate_planner_fast_path(
             answer_text,
             "native_tool_orchestrator"
           ),
         response <- %{response | content: answer_text},
         {:ok, %{session: session, message: assistant_message}} <-
           call!(state.ops, :append_assistant_message).(
             state.scope,
             state.session,
             response.content,
             metadata: call!(state.ops, :assistant_metadata).(response, %{})
           ),
         {:ok, attempt} <-
           Attempts.mark_succeeded(state.scope, started_attempt, response, assistant_message) do
      call!(state.ops, :complete_workflow_step).(
        state.scope,
        state.planner_step,
        "succeeded",
        attempt,
        %{
          "native_tool_orchestration" => true,
          "native_tool_status" => "no_tool",
          "answer_source" => "native_tool_orchestrator"
        }
      )

      answer_step =
        call!(state.ops, :start_workflow_step).(state.scope, state.attrs, "answer", %{
          "workflow_contract" => state.workflow_contract,
          "answer_source" => "native_tool_orchestrator"
        })

      call!(state.ops, :complete_workflow_step).(state.scope, answer_step, "skipped", nil, %{
        "reason" => "native_tool_orchestrator_only",
        "final_effort" => "planner_only"
      })

      runtime_warnings =
        call!(state.ops, :maybe_update_session_memory).(
          state.scope,
          session,
          state.user_message,
          assistant_message,
          nil
        )

      {:ok,
       %{
         status: :completed,
         result: %{
           session: session,
           user_message: state.user_message,
           assistant_message: assistant_message,
           grounding_context: nil,
           retrieval_trace: nil,
           attempt: attempt,
           attempts: state.attempts ++ [attempt],
           runtime_warnings: runtime_warnings
         }
       }}
    else
      {:error, reason} ->
        error =
          LLMError.invalid_response("Native tool orchestrator answer could not be stored", %{
            reason: inspect(reason)
          })

        fail_orchestrator_response(state, response, started_attempt, error)
    end
  end

  defp complete_ready_for_final(%{} = state, %Response{} = response, started_attempt) do
    with {:ok, tool_loop_assessment} <- OrchestrationDecision.normalize_response(response) do
      complete_ready_for_final(state, response, started_attempt, tool_loop_assessment)
    else
      {:error, %LLMError{} = error} ->
        retry_or_fail_orchestrator_response(state, response, started_attempt, error)
    end
  end

  defp complete_ready_for_final(
         %{} = state,
         %Response{} = response,
         started_attempt,
         %{} = tool_loop_assessment
       ) do
    tool_loop_conclusion =
      tool_loop_assessment
      |> OrchestrationDecision.audit_text()
      |> tool_loop_conclusion()

    tool_chain_summary =
      ToolChainSummary.build(%{
        grounding_context: state.grounding_context,
        tools_evidence: state.tools_evidence,
        tool_results: state.tool_results,
        tool_names: state.tool_names,
        native_rounds: state.tool_rounds
      })

    with {:ok, attempt} <-
           Attempts.mark_intermediate_succeeded(state.scope, started_attempt, response, %{
             "workflow_phase" => "tool_orchestrator",
             "native_tool_orchestration" => true,
             "native_tool_status" => "completed",
             "native_tool_names" => state.tool_names,
             "native_tool_round" => state.tool_rounds,
             "tool_loop_conclusion_present" => is_binary(tool_loop_conclusion),
             "tool_loop_assessment_present" => true,
             "tool_chain_evidence_status" => tool_chain_summary["evidence_status"]
           }) do
      maybe_complete_no_tool_planner_step(state, attempt, tool_chain_summary)

      _ignored =
        ToolLoopAudits.capture_conclusion(state.scope, attempt, %{
          tool_loop_conclusion: tool_loop_conclusion,
          tool_chain_summary:
            Map.put(tool_chain_summary, "orchestration_assessment", tool_loop_assessment),
          native_tool_round: state.tool_rounds
        })

      {:ok,
       %{
         status: :needs_final,
         tool_state: %{
           attempts: state.attempts ++ [attempt],
           tool_messages: [],
           grounding_context: state.grounding_context,
           tools_evidence: state.tools_evidence,
           tool_results: state.tool_results,
           tool_names: state.tool_names,
           tool_loop_conclusion: tool_loop_conclusion,
           tool_loop_assessment: tool_loop_assessment,
           tool_chain_summary: tool_chain_summary,
           candidate_count: candidate_count(state.grounding_context)
         }
       }}
    end
  end

  defp complete_tool_round(%{} = state, %Response{} = response, started_attempt, round) do
    with {:ok, tool_plan, tool_calls} <- tool_plan_from_tool_calls(response.tool_calls),
         {:ok, intermediate_attempt} <-
           Attempts.mark_intermediate_succeeded(state.scope, started_attempt, response, %{
             "workflow_phase" => "tool_orchestrator",
             "native_tool_orchestration" => true,
             "native_tool_round" => round,
             "native_tool_status" => "requested",
             "native_tool_names" => Enum.map(tool_plan, & &1.tool)
           }),
         :ok <- call!(state.ops, :maybe_notify_tool_progress).(state.llm_opts),
         {:ok, tool_result} <- execute_native_tools(state, tool_plan, round),
         loop_grounding_context <- tool_result.grounding_context || state.grounding_context,
         tools_evidence <- tools_evidence(loop_grounding_context, tool_result),
         follow_up_request <-
           follow_up_request(
             state.request,
             state.user_message,
             tool_calls,
             tool_result,
             loop_grounding_context,
             round
           ),
         follow_up_opts <-
           state.orchestrator_opts
           |> Keyword.put(:retry_policy, "native_tool_loop")
           |> Keyword.put(:tool_choice, "auto"),
         next_attempt_number <- length(state.attempts) + 2 do
      call!(state.ops, :complete_workflow_step).(
        state.scope,
        state.planner_step,
        "succeeded",
        intermediate_attempt,
        %{
          "native_tool_orchestration" => true,
          "native_tool_status" => "tool_requested",
          "native_tool_round" => round,
          "native_tool_names" => tool_result.tool_names
        }
      )

      case call!(state.ops, :complete_phase_with_fallback).(
             state.scope,
             state.session,
             state.user_message,
             follow_up_request,
             follow_up_opts,
             loop_grounding_context,
             state.retrieval_trace,
             next_attempt_number
           ) do
        {:ok, next_response, next_started_attempt, failed_attempts} ->
          state
          |> Map.put(:request, follow_up_request)
          |> Map.put(:orchestrator_opts, follow_up_opts)
          |> Map.put(:attempts, state.attempts ++ [intermediate_attempt] ++ failed_attempts)
          |> Map.put(:grounding_context, loop_grounding_context)
          |> Map.put(:tools_evidence, tools_evidence)
          |> Map.put(:tool_results, state.tool_results ++ tool_result.tool_results)
          |> Map.put(:tool_names, Enum.uniq(state.tool_names ++ tool_result.tool_names))
          |> Map.put(:tool_rounds, max(state.tool_rounds, round))
          |> handle_response(next_response, next_started_attempt, round + 1)

        {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
          {:error,
           %{
             session: state.session,
             user_message: state.user_message,
             attempts: state.attempts ++ [intermediate_attempt] ++ attempts,
             reason: error
           }}
      end
    else
      {:error, %LLMError{} = error} ->
        fail_orchestrator_response(state, response, started_attempt, error)
    end
  end

  defp execute_native_tools(%{} = state, tool_plan, round) do
    step =
      call!(state.ops, :start_workflow_step).(state.scope, state.attrs, "tool", %{
        "workflow_contract" => state.workflow_contract,
        "native_tool_orchestration" => true,
        "native_tool_round" => round
      })

    case ToolPlanExecutor.execute(
           state.scope,
           state.grounding_context,
           tool_plan,
           call!(state.ops, :tool_execution_opts).(state.scope, state.attrs, state.llm_opts)
         ) do
      {:ok, tool_result} ->
        call!(state.ops, :complete_workflow_step).(state.scope, step, "succeeded", nil, %{
          "native_tool_round" => round,
          "native_tool_names" => tool_result.tool_names,
          "native_tool_status" => native_tool_status(tool_result),
          "tool_result_count" => tool_result.tool_result_count,
          "failed_tool_count" => tool_result.failed_tool_count,
          "tools_evidence" => tools_evidence(tool_result.grounding_context, tool_result)
        })

        {:ok, tool_result}

      {:error, %LLMError{} = error} ->
        call!(state.ops, :fail_workflow_step).(state.scope, step, error, nil)
        {:error, error}
    end
  end

  defp follow_up_request(
         %Request{} = request,
         user_message,
         tool_calls,
         tool_result,
         context,
         round
       ) do
    tool_messages = tool_result_messages(tool_calls, tool_result, context)

    messages =
      request.messages ++
        [
          LLMMessage.new!(:assistant, "", %{
            context_layer: "native_tool_call_request",
            tool_calls: tool_calls
          })
        ] ++ tool_messages

    context_manifest =
      PromptManifest.build(messages,
        transcript_messages: [user_message],
        metadata: %{
          "prompt_kind" => "native_tool_loop",
          "native_tool_round" => round
        }
      )

    %Request{
      request
      | messages: messages,
        metadata:
          request.metadata
          |> Map.put("tool_round", round)
          |> Map.put("native_tool_round", round)
          |> Map.put("context_manifest", context_manifest)
          |> Map.put("grounding", grounding_metadata(context))
    }
  end

  defp tool_result_messages(tool_calls, tool_result, context) do
    evidence_text =
      context
      |> evidence_contract(tool_result)
      |> EvidenceContract.render_xml()
      |> nonempty_tool_result()

    tool_calls
    |> Enum.with_index()
    |> Enum.map(fn {tool_call, index} ->
      content =
        if index == 0 do
          evidence_text
        else
          json_payload(%{
            "status" => "combined_result",
            "message" =>
              "La evidencia compacta fue enviada en el primer resultado de herramienta."
          })
        end

      LLMMessage.new!(:tool, content, %{
        context_layer: "native_tool_result",
        tool_call_id: tool_call["id"]
      })
    end)
  end

  defp evidence_contract(%RAGContext{} = context, _tool_result),
    do: EvidenceContract.from_context(context)

  defp evidence_contract(_context, tool_result) do
    EvidenceContract.from_tools_evidence(%{
      "evidence_status" => "insufficient",
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "limitations" => ["No se recupero contexto de catalogo para esta herramienta."]
    })
  end

  defp nonempty_tool_result(""),
    do:
      json_payload(%{
        "evidence_status" => "insufficient",
        "limitations" => ["La herramienta no devolvio evidencia util."]
      })

  defp nonempty_tool_result(text) when is_binary(text), do: text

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
      "products" => Enum.map(context.citations, &citation_map/1)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp tools_evidence(_context, tool_result) do
    %{
      "evidence_status" => native_tool_status(tool_result),
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "limitations" => ["No se recupero contexto de catalogo para esta herramienta."]
    }
  end

  defp citation_map(citation) do
    citation
    |> Map.from_struct()
    |> Map.take([
      :title,
      :external_id,
      :sku,
      :currency,
      :price,
      :reference_currency,
      :reference_price,
      :in_stock,
      :available,
      :purchasable,
      :facts_source
    ])
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  defp fail_tool_loop_exhausted(%{} = state, %Response{} = response, started_attempt) do
    error =
      LLMError.invalid_response("Native tool loop requested too many rounds", %{
        "contract_failure" => "native_tool_loop_exhausted",
        "max_native_tool_rounds" => max_native_tool_rounds(state.llm_opts)
      })

    fail_orchestrator_response(state, response, started_attempt, error)
  end

  defp fail_orchestrator_response(%{} = state, response, started_attempt, %LLMError{} = error) do
    {:ok, failed_attempt} =
      Attempts.mark_failed_from_response(state.scope, started_attempt, error, response)

    call!(state.ops, :fail_workflow_step).(state.scope, state.planner_step, error, failed_attempt)

    {:error,
     %{
       session: state.session,
       user_message: state.user_message,
       attempts: state.attempts ++ [failed_attempt],
       reason: error
     }}
  end

  defp retry_or_fail_orchestrator_response(
         %{} = state,
         response,
         started_attempt,
         %LLMError{} = error,
         retry_opts_fun \\ & &1
       ) do
    if retryable_native_contract_failure?(state.orchestrator_opts, error) do
      {:ok, failed_attempt} =
        Attempts.mark_failed_from_response(state.scope, started_attempt, error, response)

      retry_opts =
        state.orchestrator_opts
        |> ResponseRetryBudget.consume()
        |> Keyword.put(:structured_contract_retry, true)
        |> Keyword.put(:retry_policy, "native_tool_contract_retry")
        |> retry_opts_fun.()

      case call!(state.ops, :complete_phase_with_fallback).(
             state.scope,
             state.session,
             state.user_message,
             state.request,
             retry_opts,
             state.grounding_context,
             state.retrieval_trace,
             length(state.attempts) + 2
           ) do
        {:ok, next_response, next_started_attempt, retry_failed_attempts} ->
          state
          |> Map.put(:attempts, state.attempts ++ [failed_attempt] ++ retry_failed_attempts)
          |> Map.put(:orchestrator_opts, retry_opts)
          |> handle_response(next_response, next_started_attempt, max(state.tool_rounds + 1, 1))

        {:error, %{attempts: retry_attempts, reason: %LLMError{} = retry_error}} ->
          failed_attempts = state.attempts ++ [failed_attempt] ++ retry_attempts

          call!(state.ops, :fail_workflow_step).(
            state.scope,
            state.planner_step,
            retry_error,
            List.last(failed_attempts)
          )

          {:error,
           %{
             session: state.session,
             user_message: state.user_message,
             attempts: failed_attempts,
             reason: retry_error
           }}
      end
    else
      fail_orchestrator_response(state, response, started_attempt, error)
    end
  end

  defp orchestrator_opts(llm_opts) do
    llm_opts
    |> Keyword.put(:tools_enabled, true)
    |> Keyword.put(:tool_choice, "auto")
    |> Keyword.put(:allow_tools_with_response_format, true)
    |> Keyword.put(:structured_outputs, true)
    |> Keyword.put(:final_answer_tool_loop_enabled, false)
  end

  defp maybe_complete_no_tool_planner_step(%{tool_rounds: 0} = state, attempt, summary) do
    call!(state.ops, :complete_workflow_step).(
      state.scope,
      state.planner_step,
      "succeeded",
      attempt,
      %{
        "native_tool_orchestration" => true,
        "native_tool_status" => "no_tool_needs_final",
        "tool_chain_evidence_status" => summary["evidence_status"]
      }
    )
  end

  defp maybe_complete_no_tool_planner_step(_state, _attempt, _summary), do: :ok

  defp direct_orchestration_answer?(%{"turn_action" => action}),
    do: action in ["answer_now", "needs_clarification"]

  defp missing_required_native_tool_call?(%{tool_names: []}, %{} = decision) do
    decision["turn_action"] == "tool_assessment" or
      decision["should_answer_with_products"] == true or
      decision["recommendation_intent"] in ["recommend", "compare"]
  end

  defp missing_required_native_tool_call?(_state, _decision), do: false

  defp missing_native_tool_call_error(decision) do
    LLMError.invalid_response(
      "Native tool orchestration requested catalog evidence without tool calls",
      %{
        "contract_failure" => "missing_native_tool_call",
        "turn_action" => decision["turn_action"],
        "recommendation_intent" => decision["recommendation_intent"],
        "should_answer_with_products" => decision["should_answer_with_products"]
      }
    )
  end

  defp retryable_native_contract_failure?(opts, %LLMError{
         type: :invalid_response,
         metadata: %{"contract_failure" => failure}
       })
       when failure in @retryable_native_contract_failures do
    Keyword.get(opts, :structured_contract_retry) != true and ResponseRetryBudget.allowed?(opts)
  end

  defp retryable_native_contract_failure?(_opts, _error), do: false

  defp force_search_catalog_retry(opts) do
    opts
    |> Keyword.put(:retry_policy, "native_tool_required_retry")
    |> Keyword.put(:tool_choice, %{
      "type" => "function",
      "function" => %{"name" => "search_catalog"}
    })
  end

  defp native_tool_status(%{failed_tool_count: failed}) when is_integer(failed) and failed > 0,
    do: "partial"

  defp native_tool_status(%{tool_result_count: count}) when is_integer(count) and count > 0,
    do: "sufficient"

  defp native_tool_status(_tool_result), do: "insufficient"

  defp grounding_metadata(%RAGContext{} = context), do: RAGContext.grounding_metadata(context)
  defp grounding_metadata(_context), do: %{}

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

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp max_native_tool_rounds(llm_opts) do
    llm_opts
    |> Keyword.get(:max_native_tool_rounds, 3)
    |> normalize_rounds()
  end

  defp normalize_rounds(value) when is_integer(value), do: value |> max(0) |> min(3)
  defp normalize_rounds(_value), do: 3

  defp json_payload(payload) do
    payload
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
  end

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
