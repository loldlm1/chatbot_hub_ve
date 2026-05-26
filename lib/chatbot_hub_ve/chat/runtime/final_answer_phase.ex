defmodule ChatbotHubVe.Chat.Runtime.FinalAnswerPhase do
  @moduledoc """
  Final answer phase execution for planned answers.

  The module owns final prompt decoration, structured answer normalization,
  assistant message persistence, trace completion, memory update triggering, and
  workflow-step status for the planned final-answer provider call.
  """

  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.OpenRouterModelFallbackRetry
  alias ChatbotHubVe.Chat.Runtime.ResponseRetryBudget
  alias ChatbotHubVe.Chat.EvidenceContract
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.ModelCatalog
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.StructuredOutputAudits
  alias ChatbotHubVe.LLM.ToolPlanExecutor
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  @retryable_final_contract_failures ~w(
    blank_answer_text
    invalid_answer_text
    invalid_json
    missing_required_fields
    invalid_presentation_contract
    invalid_selected_products
    unexpected_final_tool_calls
  )

  def run(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    final_prompt = Map.fetch!(opts, :final_prompt)
    attrs = Map.fetch!(opts, :attrs)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    workflow_contract = Map.fetch!(opts, :workflow_contract)
    planner_state = Map.fetch!(opts, :planner_state)
    tool_state = Map.fetch!(opts, :tool_state)
    ops = Map.fetch!(opts, :ops)

    step =
      call!(ops, :start_workflow_step).(scope, attrs, "answer", %{
        "workflow_contract" => workflow_contract
      })

    final_prompt =
      final_prompt
      |> maybe_append_planner_state(planner_state)
      |> append_prompt_messages(tool_state.tool_messages)

    reasoning =
      planner_state.decision.recommended_final_effort
      |> reasoning_for_planner_decision(llm_opts)

    request =
      call!(ops, :build_phase_request).(
        scope,
        session,
        final_prompt,
        attrs,
        grounding_context,
        "answer",
        RecommendationPresentation.response_format(),
        reasoning
      )

    answer_opts = final_answer_opts(llm_opts)
    answer_attempt_number = length(tool_state.attempts) + 1

    with {:ok, response, started_attempt, failed_attempts} <-
           call!(ops, :complete_phase_with_fallback).(
             scope,
             session,
             user_message,
             request,
             answer_opts,
             grounding_context,
             retrieval_trace,
             answer_attempt_number
           ),
         {:ok, final_attempt_state} <-
           maybe_complete_final_tool_loop(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: request,
             answer_opts: answer_opts,
             started_attempt: started_attempt,
             attempts: tool_state.attempts ++ failed_attempts,
             response: response,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             attrs: attrs,
             llm_opts: llm_opts,
             ops: ops
           }),
         {:ok, result} <-
           handle_successful_response_with_retry(%{
             scope: scope,
             session: session,
             user_message: user_message,
             request: final_attempt_state.request,
             answer_opts: final_attempt_state.answer_opts,
             started_attempt: final_attempt_state.started_attempt,
             attempts: final_attempt_state.attempts,
             response: final_attempt_state.response,
             grounding_context: final_attempt_state.grounding_context,
             retrieval_trace: retrieval_trace,
             planner_state: planner_state,
             ops: ops
           }) do
      call!(ops, :complete_workflow_step).(scope, step, "succeeded", result.attempt, %{
        "recommended_final_effort" => planner_state.decision.recommended_final_effort,
        "final_effort" => reasoning.effort,
        "evidence_status" => get_in(tool_state, [:tools_evidence, "evidence_status"]),
        "matched_count" => get_in(tool_state, [:tools_evidence, "matched_count"]),
        "filtered_count" => get_in(tool_state, [:tools_evidence, "filtered_count"]),
        "answer_source" => "final_provider"
      })

      {:ok, result}
    else
      {:error, %{attempts: attempts, reason: %LLMError{} = error} = failure} ->
        failed_attempt = List.last(attempts)
        call!(ops, :fail_workflow_step).(scope, step, error, failed_attempt)
        {:error, failure}
    end
  end

  def handle_successful_response(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    started_attempt = Map.fetch!(opts, :started_attempt)
    attempts = Map.fetch!(opts, :attempts)
    response = Map.fetch!(opts, :response)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    ops = Map.fetch!(opts, :ops)
    raw_response = response

    if response.tool_calls not in [nil, []] do
      {:error,
       %{
         session: session,
         user_message: user_message,
         attempts: attempts,
         reason:
           LLMError.invalid_response("Assistant answer returned unexpected tool calls", %{
             "contract_failure" => "unexpected_final_tool_calls"
           })
       }}
    else
      do_handle_successful_response(%{
        scope: scope,
        session: session,
        user_message: user_message,
        started_attempt: started_attempt,
        attempts: attempts,
        response: response,
        raw_response: raw_response,
        grounding_context: grounding_context,
        retrieval_trace: retrieval_trace,
        planner_state: Map.get(opts, :planner_state, %{}),
        ops: ops
      })
    end
  end

  defp do_handle_successful_response(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    started_attempt = Map.fetch!(opts, :started_attempt)
    attempts = Map.fetch!(opts, :attempts)
    response = Map.fetch!(opts, :response)
    raw_response = Map.fetch!(opts, :raw_response)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    planner_state = Map.get(opts, :planner_state, %{})
    ops = Map.fetch!(opts, :ops)

    with {:ok, response, presentation} <-
           RecommendationPresentation.normalize_response(response, grounding_context),
         public_grounding <-
           RecommendationPresentation.public_grounding_metadata(
             grounding_context,
             presentation
           ),
         {:ok, %{session: session, message: assistant_message}} <-
           call!(ops, :append_assistant_message).(
             scope,
             session,
             response.content,
             metadata: call!(ops, :assistant_metadata).(response, public_grounding)
           ) do
      {:ok, attempt} =
        Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

      _ignored = StructuredOutputAudits.capture_response(scope, attempt, raw_response)

      call!(ops, :maybe_mark_trace_completed).(
        scope,
        retrieval_trace,
        assistant_message,
        attempt
      )

      runtime_warnings =
        call!(ops, :maybe_update_session_memory).(
          scope,
          session,
          user_message,
          assistant_message,
          memory_update_context(grounding_context, planner_state)
        )

      {:ok,
       %{
         session: session,
         user_message: user_message,
         assistant_message: assistant_message,
         grounding_context: grounding_context,
         retrieval_trace: retrieval_trace,
         attempt: attempt,
         attempts: attempts ++ [attempt],
         runtime_warnings: runtime_warnings
       }}
    else
      {:error, %LLMError{} = error} ->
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

      {:error, reason} ->
        error =
          LLMError.invalid_response("Assistant message could not be stored", %{
            reason: inspect(reason)
          })

        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}
    end
  end

  defp maybe_complete_final_tool_loop(%{response: %{tool_calls: tool_calls}} = opts)
       when is_list(tool_calls) and tool_calls != [] do
    if final_tool_loop_enabled?(opts.answer_opts) do
      complete_final_tool_loop(Map.put(opts, :final_tool_source, "native_tool_call"))
    else
      fail_unexpected_tool_calls(opts)
    end
  end

  defp maybe_complete_final_tool_loop(%{response: response} = opts) do
    case structured_final_tool_call(response) do
      {:ok, tool_call} ->
        if final_tool_loop_enabled?(opts.answer_opts) do
          opts
          |> Map.put(:final_tool_call, tool_call)
          |> Map.put(:final_tool_source, "structured_tool_request")
          |> complete_final_tool_loop()
        else
          fail_unexpected_tool_calls(%{opts | response: %{response | tool_calls: [tool_call]}})
        end

      :none ->
        final_attempt_state(opts)

      {:error, %LLMError{} = error} ->
        fail_final_tool_request_contract(opts, error)
    end
  end

  defp final_attempt_state(opts) do
    {:ok,
     %{
       request: opts.request,
       answer_opts: opts.answer_opts,
       started_attempt: opts.started_attempt,
       attempts: opts.attempts,
       response: opts.response,
       grounding_context: opts.grounding_context
     }}
  end

  defp complete_final_tool_loop(%{} = opts) do
    with {:ok, tool_call} <- final_tool_call(opts),
         {:ok, tool_plan} <- tool_plan_from_tool_call(tool_call),
         {:ok, tool_result} <-
           ToolPlanExecutor.execute(
             opts.scope,
             opts.grounding_context,
             tool_plan,
             call!(opts.ops, :tool_execution_opts).(opts.scope, opts.attrs, opts.llm_opts)
           ),
         loop_grounding_context <-
           final_tool_grounding_context(tool_result, opts.grounding_context),
         {:ok, intermediate_attempt} <-
           Attempts.mark_intermediate_succeeded(
             opts.scope,
             opts.started_attempt,
             opts.response,
             %{
               "final_answer_tool_loop" => opts[:final_tool_source] || "tool_request",
               "tool_call_count" => final_tool_call_count(opts),
               "tool_names" => tool_result.tool_names
             }
           ),
         follow_up_request <-
           final_tool_follow_up_request(opts, tool_call, tool_result, loop_grounding_context),
         follow_up_opts <- final_tool_follow_up_opts(opts.answer_opts),
         next_attempt_number <- length(opts.attempts) + 2,
         {:ok, response, started_attempt, failed_attempts} <-
           call!(opts.ops, :complete_phase_with_fallback).(
             opts.scope,
             opts.session,
             opts.user_message,
             follow_up_request,
             follow_up_opts,
             loop_grounding_context,
             opts.retrieval_trace,
             next_attempt_number
           ) do
      if response.tool_calls in [nil, []] do
        {:ok,
         %{
           request: follow_up_request,
           answer_opts: follow_up_opts,
           started_attempt: started_attempt,
           attempts: opts.attempts ++ [intermediate_attempt] ++ failed_attempts,
           response: response,
           grounding_context: loop_grounding_context
         }}
      else
        fail_tool_loop_exhausted(
          Map.merge(opts, %{
            attempts: opts.attempts ++ [intermediate_attempt] ++ failed_attempts,
            started_attempt: started_attempt,
            response: response,
            grounding_context: loop_grounding_context
          })
        )
      end
    else
      {:error, %LLMError{} = error} ->
        {:ok, failed_attempt} = Attempts.mark_failed(opts.scope, opts.started_attempt, error)

        {:error,
         %{
           session: opts.session,
           user_message: opts.user_message,
           attempts: opts.attempts ++ [failed_attempt],
           reason: error
         }}

      {:error, %{attempts: attempts, reason: %LLMError{}} = failure} ->
        {:error, %{failure | attempts: opts.attempts ++ attempts}}
    end
  end

  defp fail_unexpected_tool_calls(%{} = opts) do
    error =
      LLMError.invalid_response("Assistant answer returned unexpected tool calls", %{
        "contract_failure" => "unexpected_final_tool_calls"
      })

    {:ok, failed_attempt} =
      Attempts.mark_failed_from_response(opts.scope, opts.started_attempt, error, opts.response)

    {:error,
     %{
       session: opts.session,
       user_message: opts.user_message,
       attempts: opts.attempts ++ [failed_attempt],
       reason: error
     }}
  end

  defp fail_tool_loop_exhausted(%{} = opts) do
    error =
      LLMError.invalid_response("Assistant answer requested too many tool rounds", %{
        "contract_failure" => "final_answer_tool_loop_exhausted"
      })

    {:ok, failed_attempt} =
      Attempts.mark_failed_from_response(opts.scope, opts.started_attempt, error, opts.response)

    {:error,
     %{
       session: opts.session,
       user_message: opts.user_message,
       attempts: opts.attempts ++ [failed_attempt],
       reason: error
     }}
  end

  defp fail_final_tool_request_contract(%{} = opts, %LLMError{} = error) do
    {:ok, failed_attempt} =
      Attempts.mark_failed_from_response(opts.scope, opts.started_attempt, error, opts.response)

    {:error,
     %{
       session: opts.session,
       user_message: opts.user_message,
       attempts: opts.attempts ++ [failed_attempt],
       reason: error
     }}
  end

  defp final_tool_call(%{final_tool_call: tool_call}) when is_map(tool_call), do: {:ok, tool_call}
  defp final_tool_call(%{} = opts), do: first_tool_call(opts.response)

  defp final_tool_call_count(%{final_tool_call: tool_call}) when is_map(tool_call), do: 1
  defp final_tool_call_count(%{response: response}), do: length(response.tool_calls || [])

  defp first_tool_call(%{tool_calls: [tool_call | _rest]}) when is_map(tool_call),
    do: {:ok, tool_call}

  defp first_tool_call(_response),
    do:
      {:error,
       LLMError.invalid_response("Assistant tool call is missing", %{
         "contract_failure" => "missing_final_tool_call"
       })}

  defp tool_plan_from_tool_call(%{"function" => %{"name" => name, "arguments" => args}})
       when is_binary(name) do
    case decode_tool_arguments(args) do
      {:ok, arguments} -> {:ok, [%{tool: name, arguments: arguments}]}
      {:error, %LLMError{} = error} -> {:error, error}
    end
  end

  defp tool_plan_from_tool_call(_tool_call),
    do:
      {:error,
       LLMError.invalid_response("Assistant tool call is invalid", %{
         "contract_failure" => "invalid_final_tool_call"
       })}

  defp decode_tool_arguments(arguments) when is_map(arguments), do: {:ok, arguments}

  defp decode_tool_arguments(arguments) when is_binary(arguments) do
    case Jason.decode(arguments) do
      {:ok, %{} = decoded} ->
        {:ok, decoded}

      _error ->
        {:error,
         LLMError.invalid_response("Assistant tool call arguments are invalid", %{
           "contract_failure" => "invalid_final_tool_arguments"
         })}
    end
  end

  defp decode_tool_arguments(_arguments),
    do:
      {:error,
       LLMError.invalid_response("Assistant tool call arguments are invalid", %{
         "contract_failure" => "invalid_final_tool_arguments"
       })}

  defp structured_final_tool_call(%{content: content}) when is_binary(content) do
    with {:ok, %{} = envelope} <- Jason.decode(content),
         true <- structured_tool_request?(envelope),
         {:ok, request} <- structured_tool_request(envelope) do
      {:ok,
       %{
         "id" => "structured_final_tool_1",
         "type" => "function",
         "function" => %{
           "name" => request.tool,
           "arguments" => request.arguments
         }
       }}
    else
      false ->
        :none

      {:error, %Jason.DecodeError{}} ->
        :none

      {:error, %LLMError{} = error} ->
        {:error, error}

      _other ->
        {:error,
         LLMError.invalid_response("Assistant structured tool request is invalid", %{
           "contract_failure" => "invalid_structured_tool_request"
         })}
    end
  end

  defp structured_final_tool_call(_response), do: :none

  defp structured_tool_request?(%{"status" => "needs_tool"}), do: true
  defp structured_tool_request?(%{"answer_mode" => "needs_tool"}), do: true
  defp structured_tool_request?(_envelope), do: false

  defp structured_tool_request(%{"tool_request" => %{} = request}) do
    tool = request["tool"]
    arguments = request["arguments"]

    cond do
      tool != "search_products" ->
        {:error,
         LLMError.invalid_response("Assistant requested an unknown final tool", %{
           "contract_failure" => "unknown_final_tool"
         })}

      not is_map(arguments) ->
        {:error,
         LLMError.invalid_response("Assistant final tool arguments are invalid", %{
           "contract_failure" => "invalid_final_tool_arguments"
         })}

      true ->
        {:ok, %{tool: tool, arguments: arguments}}
    end
  end

  defp structured_tool_request(_envelope) do
    {:error,
     LLMError.invalid_response("Assistant structured tool request is missing", %{
       "contract_failure" => "missing_structured_tool_request"
     })}
  end

  defp final_tool_follow_up_request(%{} = opts, tool_call, tool_result, grounding_context) do
    evidence_xml =
      grounding_context
      |> final_tool_evidence_contract(tool_result)
      |> EvidenceContract.render_xml()

    messages = [
      LLMMessage.new!(
        :system,
        """
        <final_tool_result_contract>
        Finaliza este turno usando JSON estricto assistant_answer.
        Usa solo catalog_evidence como fuente de verdad para productos y hechos.
        Selecciona selected_products solo con external_id o sku presentes en catalog_evidence.
        No pidas mas herramientas en esta ronda.
        </final_tool_result_contract>
        """
        |> String.trim(),
        %{context_layer: "final_tool_contract"}
      ),
      LLMMessage.new!(
        :user,
        """
        <latest_user_message>
        #{json_payload(%{"content" => opts.user_message.content_redacted})}
        </latest_user_message>
        """
        |> String.trim(),
        %{
          context_layer: "latest_user_message"
        }
      ),
      LLMMessage.new!(:assistant, "", %{
        context_layer: "final_tool_request",
        tool_calls: [tool_call]
      }),
      LLMMessage.new!(:tool, evidence_xml, %{
        context_layer: "final_tool_result",
        tool_call_id: tool_call["id"]
      })
    ]

    context_manifest =
      PromptManifest.build(messages,
        transcript_messages: [opts.user_message],
        metadata: %{
          "prompt_kind" => "final_answer_tool_result",
          "prompt_budget_mode" => "minimal_tool_follow_up"
        }
      )

    %Request{
      opts.request
      | messages: messages,
        metadata:
          opts.request.metadata
          |> Map.put("tool_round", 1)
          |> Map.put("prompt_budget_mode", "minimal_tool_follow_up")
          |> Map.put("context_manifest", context_manifest)
          |> Map.put("grounding", grounding_metadata(grounding_context))
    }
  end

  defp grounding_metadata(%{trace_public_id: trace_public_id} = context) do
    %{
      "trace_public_id" => trace_public_id,
      "evidence_status" => get_in(context.metadata || %{}, ["evidence_status"])
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp grounding_metadata(_context), do: %{}

  defp final_tool_grounding_context(tool_result, fallback_context) do
    case tool_result.grounding_context || fallback_context do
      %RAGContext{} = context ->
        metadata =
          context.metadata
          |> Kernel.||(%{})
          |> Map.put_new("evidence_status", final_tool_evidence_status(context, tool_result))
          |> Map.put("final_answer_tool_loop", "enabled")
          |> Map.put("final_answer_tool_names", tool_result.tool_names)
          |> maybe_put_final_tool_limitations(context, tool_result)

        %{context | metadata: metadata}

      other ->
        other
    end
  end

  defp final_tool_evidence_status(%RAGContext{} = context, tool_result) do
    cond do
      context.citations == [] ->
        "insufficient"

      (tool_result.failed_tool_count || 0) > 0 ->
        "partial"

      true ->
        "sufficient"
    end
  end

  defp maybe_put_final_tool_limitations(metadata, %RAGContext{} = context, _tool_result)
       when context.citations != [],
       do: metadata

  defp maybe_put_final_tool_limitations(metadata, _context, _tool_result) do
    Map.put_new(metadata, "limitations", [
      "La herramienta final no devolvio productos del catalogo conectado."
    ])
  end

  defp final_tool_evidence_contract(%RAGContext{} = context, _tool_result),
    do: EvidenceContract.from_context(context)

  defp final_tool_evidence_contract(_context, tool_result) do
    EvidenceContract.from_tools_evidence(%{
      "evidence_status" => "insufficient",
      "tool_names" => tool_result.tool_names,
      "tool_result_count" => tool_result.tool_result_count,
      "failed_tool_count" => tool_result.failed_tool_count,
      "limitations" => ["No se recupero contexto de catalogo para esta herramienta final."]
    })
  end

  defp json_payload(payload) do
    payload
    |> Jason.encode!()
    |> String.replace("&", "\\u0026")
    |> String.replace("<", "\\u003C")
    |> String.replace(">", "\\u003E")
  end

  defp final_answer_opts(llm_opts) do
    cond do
      native_tool_orchestration?(llm_opts) ->
        llm_opts
        |> Keyword.put(:tools_enabled, false)
        |> Keyword.put(:final_answer_tool_loop_enabled, false)
        |> Keyword.put(:structured_outputs, true)

      openrouter_final_tool_loop_enabled?(llm_opts) ->
        llm_opts
        |> Keyword.put(:tools_enabled, true)
        |> Keyword.put(:allow_tools_with_response_format, true)
        |> Keyword.put(:max_tool_rounds, max_final_tool_rounds(llm_opts))

      true ->
        Keyword.put(llm_opts, :tools_enabled, false)
    end
  end

  defp final_tool_follow_up_opts(answer_opts) do
    answer_opts
    |> Keyword.put(:tools_enabled, true)
    |> Keyword.put(:allow_tools_with_response_format, true)
    |> Keyword.put(:retry_policy, "final_answer_tool_result")
  end

  defp final_tool_loop_enabled?(answer_opts) do
    Keyword.get(answer_opts, :tools_enabled) == true and max_final_tool_rounds(answer_opts) > 0
  end

  defp openrouter_final_tool_loop_enabled?(llm_opts) do
    provider = Keyword.get(llm_opts, :provider)

    provider in [:openrouter, "openrouter"] and
      Keyword.get(llm_opts, :native_tool_orchestration) != true and
      Keyword.get(llm_opts, :final_answer_tool_loop_enabled, true) == true and
      openrouter_final_tool_loop_model_eligible?(llm_opts) and
      max_final_tool_rounds(llm_opts) > 0
  end

  defp maybe_append_planner_state(final_prompt, %{native_tool_orchestration: true}),
    do: final_prompt

  defp maybe_append_planner_state(final_prompt, %{decision: decision}) when is_map(decision),
    do: PromptBuilder.append_planner_state(final_prompt, decision)

  defp maybe_append_planner_state(final_prompt, _planner_state), do: final_prompt

  defp native_tool_orchestration?(llm_opts),
    do: Keyword.get(llm_opts, :native_tool_orchestration) == true

  defp openrouter_final_tool_loop_model_eligible?(llm_opts) do
    case first_openrouter_model(llm_opts) do
      nil -> true
      model -> ModelCatalog.strict_approved?(model)
    end
  end

  defp first_openrouter_model(llm_opts) do
    cond do
      is_binary(Keyword.get(llm_opts, :model)) ->
        Keyword.get(llm_opts, :model)

      is_list(Keyword.get(llm_opts, :models)) ->
        llm_opts |> Keyword.get(:models) |> Enum.find(&is_binary/1)

      is_list(Keyword.get(llm_opts, :route_ids)) ->
        llm_opts
        |> Keyword.get(:route_ids)
        |> Enum.find_value(&openrouter_route_model/1)

      true ->
        nil
    end
  end

  defp openrouter_route_model("openrouter/" <> model) when model != "", do: model
  defp openrouter_route_model(_route_id), do: nil

  defp max_final_tool_rounds(llm_opts) do
    llm_opts
    |> Keyword.get(:max_final_answer_tool_rounds, 1)
    |> normalize_tool_rounds()
  end

  defp normalize_tool_rounds(value) when is_integer(value), do: value |> max(0) |> min(2)
  defp normalize_tool_rounds(_value), do: 1

  defp handle_successful_response_with_retry(%{} = opts) do
    case handle_successful_response(opts) do
      {:error, %{reason: %LLMError{} = error} = failure} ->
        maybe_retry_openrouter_primary_model_contract(opts, failure, error)

      result ->
        result
    end
  end

  defp maybe_retry_openrouter_primary_model_contract(%{} = opts, failure, %LLMError{} = error) do
    if OpenRouterModelFallbackRetry.eligible?(opts, error) do
      retry_openrouter_primary_model_contract(opts, failure)
    else
      maybe_retry_structured_contract_failure(opts, failure, error)
    end
  end

  defp retry_openrouter_primary_model_contract(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           answer_opts: answer_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts}
       ) do
    retry_opts = OpenRouterModelFallbackRetry.retry_opts(opts, answer_opts)
    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase_with_fallback).(
           scope,
           session,
           user_message,
           request,
           retry_opts,
           grounding_context,
           retrieval_trace,
           next_attempt_number
         ) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:answer_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response_with_retry()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

  defp maybe_retry_structured_contract_failure(
         %{answer_opts: answer_opts} = opts,
         failure,
         %LLMError{
           type: :invalid_response,
           metadata: %{"contract_failure" => contract_failure}
         }
       )
       when contract_failure in @retryable_final_contract_failures do
    if Keyword.get(answer_opts, :structured_contract_retry) == true or
         not ResponseRetryBudget.allowed?(answer_opts) do
      {:error, failure}
    else
      retry_structured_contract_failure(opts, failure)
    end
  end

  defp maybe_retry_structured_contract_failure(_opts, failure, _error), do: {:error, failure}

  defp retry_structured_contract_failure(
         %{
           scope: scope,
           session: session,
           user_message: user_message,
           request: request,
           answer_opts: answer_opts,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           ops: ops
         } = opts,
         %{attempts: attempts}
       ) do
    retry_opts =
      answer_opts
      |> ResponseRetryBudget.consume()
      |> Keyword.put(:structured_contract_retry, true)
      |> Keyword.put(:retry_policy, "structured_contract_retry")

    next_attempt_number = length(attempts) + 1

    case call!(ops, :complete_phase_with_fallback).(
           scope,
           session,
           user_message,
           request,
           retry_opts,
           grounding_context,
           retrieval_trace,
           next_attempt_number
         ) do
      {:ok, response, started_attempt, retry_failed_attempts} ->
        opts
        |> Map.put(:answer_opts, retry_opts)
        |> Map.put(:started_attempt, started_attempt)
        |> Map.put(:attempts, attempts ++ retry_failed_attempts)
        |> Map.put(:response, response)
        |> handle_successful_response()

      {:error, %{attempts: retry_attempts} = retry_failure} ->
        {:error, %{retry_failure | attempts: attempts ++ retry_attempts}}
    end
  end

  defp append_prompt_messages(prompt, []), do: prompt

  defp append_prompt_messages(prompt, messages) when is_list(messages) do
    messages = prompt.messages ++ messages

    prompt = %{
      prompt
      | messages: messages,
        input_hash: input_hash(messages),
        input_message_count: length(messages)
    }

    %{prompt | context_manifest: PromptManifest.rebuild(messages, prompt.context_manifest)}
  end

  defp reasoning_for_planner_decision(effort, llm_opts) do
    recommended =
      case effort do
        "low" -> "low"
        "medium" -> "medium"
        "high" -> "high"
        _effort -> "medium"
      end

    effective =
      ReasoningPolicy.clamp_effort(
        recommended,
        Keyword.get(llm_opts, :final_answer_reasoning_min_effort, "medium"),
        Keyword.get(llm_opts, :final_answer_reasoning_max_effort, "high")
      )

    ReasoningPolicy.for(:grounded_answer, effort: effective)
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end

  defp memory_update_context(grounding_context, %{decision: decision}) when is_map(decision) do
    patch = Map.get(decision, :memory_patch)
    status = Map.get(decision, :memory_patch_status)

    if patch in [nil, %{}] and status in [nil, "absent"] do
      grounding_context
    else
      {grounding_context, [planner_memory_patch: patch, planner_memory_patch_status: status]}
    end
  end

  defp memory_update_context(grounding_context, _planner_state), do: grounding_context

  defp call!(ops, name), do: Map.fetch!(ops, name)
end
