defmodule AgenticAssistantPlatformVe.Chat.Runtime.LegacyDirectWorkflow do
  @moduledoc """
  Compatibility runtime for the older one-step assistant path.

  Widget settings and evaluator traffic should use the planned-answer workflow.
  This module keeps the historical public `AgenticAssistantPlatformVe.Chat` direct response
  behavior isolated for older API callers and characterization tests.
  """

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunner
  alias AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhase
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.BudgetPolicy
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.LLM.RetryPolicy
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.LLM.ToolExecutor
  alias AgenticAssistantPlatformVe.LLM.ToolLoop
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def run(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    request = Map.fetch!(opts, :request)
    prompt = Map.fetch!(opts, :prompt)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    tool_opts = Map.fetch!(opts, :tool_opts)
    ops = Map.fetch!(opts, :ops)

    case LLM.prepare(request, llm_opts) do
      {:ok, route} ->
        case AttemptRunner.check_budget(scope, route, llm_opts) do
          :ok ->
            do_run(
              scope,
              session,
              user_message,
              route,
              llm_opts,
              max_attempts(llm_opts),
              1,
              grounding_context,
              retrieval_trace,
              [],
              tool_opts,
              0,
              ops
            )

          {:error, %LLMError{} = error} ->
            attempt =
              AttemptRunner.create_failed_route(
                scope,
                session,
                user_message,
                route,
                grounding_context,
                retrieval_trace,
                error
              )

            error_result(session, user_message, attempt, error)
        end

      {:error, %LLMError{} = error} ->
        attempt =
          AttemptRunner.create_failed_configuration(
            scope,
            session,
            user_message,
            request,
            prompt,
            grounding_context,
            error
          )

        error_result(session, user_message, attempt, error)
    end
  end

  def stream(%{} = opts) do
    llm_opts = Map.fetch!(opts, :llm_opts)

    if ToolLoop.enabled?(llm_opts) do
      stream_buffered_tool_loop(opts)
    else
      do_stream(opts)
    end
  end

  defp stream_buffered_tool_loop(opts) do
    case run(opts) do
      {:ok, result} ->
        response = response_from_assistant(result)
        tool_progress_events = buffered_tool_progress_events(result.attempts)

        {:ok,
         %{
           session: result.session,
           user_message: result.user_message,
           grounding_context: result.grounding_context,
           retrieval_trace: result.retrieval_trace,
           stream:
             [StreamEvent.started(%{"mode" => "buffered_tool_loop"})] ++
               tool_progress_events ++
               [
                 StreamEvent.completed(response, %{
                   "session" => result.session,
                   "user_message" => result.user_message,
                   "assistant_message" => result.assistant_message,
                   "attempt" => result.attempt,
                   "grounding" => stored_public_grounding(result.assistant_message)
                 })
               ]
         }}

      {:error, error} ->
        {:error, error}
    end
  end

  defp do_stream(%{} = opts) do
    scope = Map.fetch!(opts, :scope)
    session = Map.fetch!(opts, :session)
    user_message = Map.fetch!(opts, :user_message)
    request = Map.fetch!(opts, :request)
    prompt = Map.fetch!(opts, :prompt)
    grounding_context = Map.fetch!(opts, :grounding_context)
    retrieval_trace = Map.fetch!(opts, :retrieval_trace)
    llm_opts = Map.fetch!(opts, :llm_opts)
    ops = Map.fetch!(opts, :ops)

    with {:ok, route} <- LLM.prepare(request, llm_opts),
         :ok <- AttemptRunner.check_budget(scope, route, llm_opts) do
      {:ok, started_attempt} =
        AttemptRunner.create_started(
          scope,
          session,
          user_message,
          route,
          1,
          grounding_context,
          retrieval_trace,
          llm_opts
        )

      llm_opts = AttemptRunner.with_attempt_io(llm_opts, started_attempt)

      case AttemptRunner.stream_with_capacity(scope, route, llm_opts) do
        {:ok, provider_stream} ->
          stream =
            provider_stream
            |> Stream.map(fn
              %StreamEvent{type: :completed, response: response} = event ->
                complete_stream_response(
                  scope,
                  session,
                  user_message,
                  started_attempt,
                  response,
                  grounding_context,
                  retrieval_trace,
                  event,
                  ops
                )

              %StreamEvent{type: :failed, error: %LLMError{} = error} = event ->
                {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)
                %{event | metadata: Map.put(event.metadata, "attempt", failed_attempt)}

              %StreamEvent{} = event ->
                event
            end)
            |> close_stream_attempt_on_halt(scope, started_attempt)

          {:ok,
           %{
             session: session,
             user_message: user_message,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
             stream: stream
           }}

        {:error, %LLMError{} = error} ->
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          {:error,
           %{
             session: session,
             user_message: user_message,
             attempts: [failed_attempt],
             reason: error
           }}
      end
    else
      {:error, %LLMError{} = error} ->
        attempt =
          AttemptRunner.create_failed_route_or_configuration(
            scope,
            session,
            user_message,
            request,
            prompt,
            grounding_context,
            retrieval_trace,
            error
          )

        error_result(session, user_message, attempt, error)
    end
  end

  defp do_run(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         route,
         llm_opts,
         max_attempts,
         attempt_number,
         grounding_context,
         retrieval_trace,
         attempts,
         tool_opts,
         tool_round,
         ops
       ) do
    {:ok, started_attempt} =
      AttemptRunner.create_started(
        scope,
        session,
        user_message,
        route,
        attempt_number,
        grounding_context,
        retrieval_trace,
        llm_opts
      )

    llm_opts = AttemptRunner.with_attempt_io(llm_opts, started_attempt)

    case AttemptRunner.complete_with_capacity(scope, route, llm_opts) do
      {:ok, response} ->
        if ToolLoop.enabled?(llm_opts) and response.tool_calls != [] do
          handle_tool_call_response(
            scope,
            session,
            user_message,
            started_attempt,
            attempts,
            response,
            route,
            llm_opts,
            max_attempts,
            attempt_number,
            grounding_context,
            retrieval_trace,
            tool_opts,
            tool_round,
            ops
          )
        else
          FinalAnswerPhase.handle_successful_response(%{
            scope: scope,
            session: session,
            user_message: user_message,
            started_attempt: started_attempt,
            attempts: attempts,
            response: response,
            grounding_context: grounding_context,
            retrieval_trace: retrieval_trace,
            ops: ops
          })
        end

      {:error, %LLMError{} = error} ->
        if RetryPolicy.retry?(error, attempt_number, max_attempts) do
          {:ok, retrying_attempt} =
            Attempts.mark_failed(scope, started_attempt, error, "retrying")

          do_run(
            scope,
            session,
            user_message,
            route,
            llm_opts,
            max_attempts,
            attempt_number + 1,
            grounding_context,
            retrieval_trace,
            attempts ++ [retrying_attempt],
            tool_opts,
            tool_round,
            ops
          )
        else
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          error_result(session, user_message, attempts ++ [failed_attempt], error)
        end
    end
  end

  defp complete_stream_response(
         scope,
         session,
         user_message,
         started_attempt,
         response,
         grounding_context,
         retrieval_trace,
         event,
         ops
       ) do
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

      call!(ops, :maybe_mark_trace_completed).(
        scope,
        retrieval_trace,
        assistant_message,
        attempt
      )

      StreamEvent.completed(response, %{
        "session" => session,
        "user_message" => user_message,
        "assistant_message" => assistant_message,
        "attempt" => attempt,
        "grounding" => public_grounding
      })
    else
      {:error, %LLMError{} = error} ->
        {:ok, failed_attempt} =
          Attempts.mark_failed_from_response(scope, started_attempt, error, response)

        %{event | type: :failed, error: error, metadata: %{"attempt" => failed_attempt}}

      {:error, reason} ->
        error =
          LLMError.invalid_response("Assistant message could not be stored", %{
            reason: inspect(reason)
          })

        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)
        %{event | type: :failed, error: error, metadata: %{"attempt" => failed_attempt}}
    end
  end

  defp handle_tool_call_response(
         scope,
         session,
         user_message,
         started_attempt,
         attempts,
         response,
         route,
         llm_opts,
         max_attempts,
         attempt_number,
         grounding_context,
         retrieval_trace,
         tool_opts,
         tool_round,
         ops
       ) do
    cond do
      tool_round >= ToolLoop.max_rounds(llm_opts) ->
        error = LLMError.invalid_request("Maximum tool rounds exceeded")
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        error_result(session, user_message, attempts ++ [failed_attempt], error)

      length(response.tool_calls) != 1 ->
        error = LLMError.invalid_request("Exactly one tool call is required")
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        error_result(session, user_message, attempts ++ [failed_attempt], error)

      true ->
        [raw_tool_call] = response.tool_calls

        with {:ok, tool_call} <- ToolLoop.normalize_tool_call(raw_tool_call),
             :ok <- maybe_notify_tool_progress(llm_opts),
             {:ok, tool_result} <-
               ToolExecutor.execute(scope, tool_call.name, tool_call.arguments, tool_opts),
             {:ok, follow_up_request} <-
               build_tool_follow_up_request(route.request, response, tool_call, tool_result),
             {:ok, follow_up_route} <- LLM.prepare(follow_up_request, llm_opts),
             :ok <- AttemptRunner.check_budget(scope, follow_up_route, llm_opts),
             {:ok, intermediate_attempt} <-
               Attempts.mark_intermediate_succeeded(scope, started_attempt, response, %{
                 "tool_round" => tool_round + 1,
                 "tool_call_count" => 1,
                 "tool_names" => [tool_call.name]
               }) do
          do_run(
            scope,
            session,
            user_message,
            follow_up_route,
            llm_opts,
            max_attempts,
            attempt_number + 1,
            grounding_context,
            retrieval_trace,
            attempts ++ [intermediate_attempt],
            tool_opts,
            tool_round + 1,
            ops
          )
        else
          {:error, %LLMError{} = error} ->
            {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

            error_result(session, user_message, attempts ++ [failed_attempt], error)
        end
    end
  end

  defp close_stream_attempt_on_halt(stream, %Scope{} = scope, started_attempt) do
    Stream.transform(
      stream,
      fn -> false end,
      fn %StreamEvent{} = event, terminal? ->
        terminal? = terminal? or event.type in [:completed, :failed]
        {[event], terminal?}
      end,
      fn terminal? ->
        unless terminal? do
          error =
            LLMError.stream_aborted("LLM stream ended before a terminal event", %{
              reason: "consumer_closed_before_terminal_event"
            })

          _ignored = Attempts.mark_failed(scope, started_attempt, error)
        end

        :ok
      end
    )
  end

  defp build_tool_follow_up_request(request, response, tool_call, tool_result) do
    messages =
      request.messages ++
        [
          LLMMessage.new!(:assistant, response.content, %{tool_calls: response.tool_calls}),
          LLMMessage.new!(:tool, Jason.encode!(tool_result), %{tool_call_id: tool_call.id})
        ]

    LLM.Request.new(request.tenant_scope, %{
      session_public_id: request.session_public_id,
      messages: messages,
      model: request.model,
      max_output_tokens: request.max_output_tokens,
      metadata:
        request.metadata
        |> Map.put("input_hash", input_hash(messages))
        |> Map.put("input_message_count", length(messages))
        |> Map.put("tool_round", Map.get(request.metadata, "tool_round", 0) + 1)
    })
  end

  defp response_from_assistant(result) do
    metadata = result.assistant_message.metadata || %{}

    %LLM.Response{
      content: result.assistant_message.content_redacted,
      provider: metadata["provider"],
      model: metadata["model"],
      usage:
        AgenticAssistantPlatformVe.LLM.Usage.new(%{
          input_tokens: metadata["input_tokens"] || 0,
          output_tokens: metadata["output_tokens"] || 0,
          estimated_cost_micros: metadata["estimated_cost_micros"] || 0
        })
    }
  end

  defp buffered_tool_progress_events(attempts) do
    Enum.flat_map(attempts, fn attempt ->
      case get_in(attempt.metadata || %{}, ["tool_names"]) do
        names when is_list(names) and names != [] ->
          tool_calls =
            Enum.map(names, fn name ->
              %{"function" => %{"name" => name}}
            end)

          [StreamEvent.tool_call_delta(%{"tool_calls" => tool_calls})]

        _other ->
          []
      end
    end)
  end

  defp stored_public_grounding(%Message{metadata: metadata}) when is_map(metadata),
    do: metadata["grounding"] || %{}

  defp stored_public_grounding(_message), do: %{}

  defp maybe_notify_tool_progress(llm_opts) do
    metadata = ToolActivity.metadata(Keyword.get(llm_opts, :tool_activity_text))

    case Keyword.get(llm_opts, :on_tool_progress) do
      fun when is_function(fun, 1) ->
        _ignored = fun.(metadata)
        :ok

      fun when is_function(fun, 0) ->
        _ignored = fun.()
        :ok

      _other ->
        :ok
    end
  end

  defp max_attempts(llm_opts) do
    if BudgetPolicy.live_qa_enabled?(llm_opts) do
      1
    else
      RetryPolicy.max_attempts(llm_opts)
    end
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end

  defp error_result(session, user_message, attempts, %LLMError{} = error) do
    {:error,
     %{
       session: session,
       user_message: user_message,
       attempts: List.wrap(attempts),
       reason: error
     }}
  end

  defp call!(ops, key), do: Map.fetch!(ops, key)
end
