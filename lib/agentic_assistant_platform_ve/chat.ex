defmodule AgenticAssistantPlatformVe.Chat do
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.ContextRecall
  alias AgenticAssistantPlatformVe.Chat.MessageStore
  alias AgenticAssistantPlatformVe.Chat.PromptBuilder
  alias AgenticAssistantPlatformVe.Chat.RecommendationPresentation
  alias AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow
  alias AgenticAssistantPlatformVe.Chat.Runtime.AttemptRunner
  alias AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapter
  alias AgenticAssistantPlatformVe.Chat.Runtime.FailureMetadata
  alias AgenticAssistantPlatformVe.Chat.Runtime.LegacyDirectWorkflow
  alias AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowStepRecorder
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.SessionStore
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.Chat.TurnStore
  alias AgenticAssistantPlatformVe.Chat.Workers.TurnDeadlineWorker
  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.Chat.WorkflowStepStore
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.LLM
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.LLM.PromptBudget
  alias AgenticAssistantPlatformVe.LLM.ReasoningPolicy
  alias AgenticAssistantPlatformVe.LLM.Request, as: LLMRequest
  alias AgenticAssistantPlatformVe.LLM.StreamEvent
  alias AgenticAssistantPlatformVe.LLM.ToolLoop
  alias AgenticAssistantPlatformVe.RAG
  alias AgenticAssistantPlatformVe.RAG.Context, as: RAGContext
  alias AgenticAssistantPlatformVe.RAG.RetrievalTrace
  alias AgenticAssistantPlatformVe.RAG.Traces
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Widget

  def start_session(scope, attrs \\ %{})

  def start_session(%Scope{} = scope, attrs) do
    SessionStore.start_session(scope, attrs)
  end

  def start_session(%RuntimeScope{} = scope, attrs) do
    SessionStore.start_session(scope, attrs)
  end

  def get_session(%Scope{} = scope, id) do
    SessionStore.get(scope, id)
  end

  def get_session(%RuntimeScope{} = scope, id) do
    SessionStore.get(scope, id)
  end

  def get_session_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    SessionStore.get_by_public_id(scope, public_id)
  end

  def get_session_by_public_id(%Scope{}, _public_id), do: nil

  def get_session_by_public_id(%RuntimeScope{} = scope, public_id) when is_binary(public_id) do
    SessionStore.get_by_public_id(scope, public_id)
  end

  def get_session_by_public_id(%RuntimeScope{}, _public_id), do: nil

  def resume_session(scope, public_id, attrs \\ %{})

  def resume_session(%Scope{} = scope, public_id, attrs) when is_binary(public_id) do
    SessionStore.resume(scope, public_id, attrs)
  end

  def resume_session(%RuntimeScope{} = scope, public_id, attrs) when is_binary(public_id) do
    SessionStore.resume(scope, public_id, attrs)
  end

  def resume_widget_session(%Scope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    SessionStore.resume_widget(scope, public_id, origin)
  end

  def resume_widget_session(%Scope{}, _public_id, _origin), do: {:error, :not_found}

  def resume_widget_session(%RuntimeScope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    SessionStore.resume_widget(scope, public_id, origin)
  end

  def resume_widget_session(%RuntimeScope{}, _public_id, _origin), do: {:error, :not_found}

  def close_session(%Scope{} = scope, public_id) do
    SessionStore.close(scope, public_id)
  end

  def close_session(%RuntimeScope{} = scope, public_id) do
    SessionStore.close(scope, public_id)
  end

  def append_user_message(scope, session_or_public_id, content, attrs \\ [])

  def append_user_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_user(scope, session, content, attrs)
  end

  def append_user_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_user(scope, session_public_id, content, attrs)
  end

  def append_user_message(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_user(scope, session, content, attrs)
  end

  def append_user_message(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_user(scope, session_public_id, content, attrs)
  end

  def append_assistant_message(scope, session_or_public_id, content, attrs \\ [])

  def append_assistant_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_assistant(scope, session, content, attrs)
  end

  def append_assistant_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_assistant(scope, session_public_id, content, attrs)
  end

  def append_assistant_message(%RuntimeScope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_assistant(scope, session, content, attrs)
  end

  def append_assistant_message(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    MessageStore.append_assistant(scope, session_public_id, content, attrs)
  end

  def respond_to_user_message(%Scope{} = scope, session_or_public_id, content, attrs \\ []) do
    with {:ok, %{session: session, message: user_message}} <-
           append_user_message(scope, session_or_public_id, content,
             metadata: fetch_attr(attrs, :metadata, %{})
           ) do
      attrs = maybe_put_workflow_contract(attrs, workflow_contract_for_attrs(attrs))

      if planned_workflow_attrs?(attrs) do
        generate_assistant_response(scope, session, user_message, nil, attrs, nil, nil)
      else
        with {:ok, grounding_context, retrieval_trace} <-
               build_grounding_context(scope, session, user_message, attrs),
             {:ok, prompt} <- build_prompt(scope, session, grounding_context, attrs, user_message) do
          generate_assistant_response(
            scope,
            session,
            user_message,
            prompt,
            attrs,
            grounding_context,
            retrieval_trace
          )
        end
      end
    end
  end

  def respond_to_user_message_stream(%Scope{} = scope, session_or_public_id, content, attrs \\ []) do
    with {:ok, %{session: session, message: user_message}} <-
           append_user_message(scope, session_or_public_id, content,
             metadata: fetch_attr(attrs, :metadata, %{})
           ) do
      attrs = maybe_put_workflow_contract(attrs, workflow_contract_for_attrs(attrs))

      if planned_workflow_attrs?(attrs) do
        generate_planned_response_stream(scope, session, user_message, attrs)
      else
        with {:ok, grounding_context, retrieval_trace} <-
               build_grounding_context(scope, session, user_message, attrs),
             {:ok, prompt} <- build_prompt(scope, session, grounding_context, attrs, user_message) do
          generate_assistant_response_stream(
            scope,
            session,
            user_message,
            prompt,
            attrs,
            grounding_context,
            retrieval_trace
          )
        end
      end
    end
  end

  def start_widget_turn(scope, session_public_id, content, attrs \\ [])

  def start_widget_turn(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    TurnStore.start(scope, session_public_id, content, attrs)
  end

  def start_widget_turn(%Scope{}, _session_public_id, _content, _attrs), do: {:error, :not_found}

  def start_runtime_turn(scope, session_public_id, content, attrs \\ [])

  def start_runtime_turn(%RuntimeScope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    TurnStore.start(scope, session_public_id, content, attrs)
  end

  def start_runtime_turn(%RuntimeScope{}, _session_public_id, _content, _attrs),
    do: {:error, :not_found}

  def retry_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    TurnStore.retry(scope, session_public_id, turn_public_id)
  end

  def retry_widget_turn(%Scope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def retry_runtime_turn(%RuntimeScope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    TurnStore.retry(scope, session_public_id, turn_public_id)
  end

  def retry_runtime_turn(%RuntimeScope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def cancel_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    case TurnStore.request_cancellation(scope, session_public_id, turn_public_id) do
      {:ok, %Turn{} = turn, :requested} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelling_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :cancelled} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :noop} ->
        {:ok, turn}

      {:error, _reason} = error ->
        error
    end
  end

  def cancel_widget_turn(%Scope{}, _session_public_id, _turn_public_id), do: {:error, :not_found}

  def cancel_runtime_turn(%RuntimeScope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    case TurnStore.request_cancellation(scope, session_public_id, turn_public_id) do
      {:ok, %Turn{} = turn, :requested} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelling_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :cancelled} ->
        safe_turn_event_broadcast(turn, TurnEvents.cancelled_event(turn))
        {:ok, turn}

      {:ok, %Turn{} = turn, :noop} ->
        {:ok, turn}

      {:error, _reason} = error ->
        error
    end
  end

  def cancel_runtime_turn(%RuntimeScope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def get_turn(%Scope{} = scope, id) when is_integer(id) do
    TurnStore.get(scope, id)
  end

  def get_turn(%Scope{}, _id), do: nil

  def get_turn(%RuntimeScope{} = scope, id) when is_integer(id) do
    TurnStore.get(scope, id)
  end

  def get_turn(%RuntimeScope{}, _id), do: nil

  def get_turn_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    TurnStore.get_by_public_id(scope, session, public_id)
  end

  def get_turn_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def get_turn_by_public_id(%RuntimeScope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    TurnStore.get_by_public_id(scope, session, public_id)
  end

  def get_turn_by_public_id(%RuntimeScope{}, %Session{}, _public_id), do: nil

  def list_recent_turns(scope, session, opts \\ [])

  def list_recent_turns(%Scope{} = scope, %Session{} = session, opts) do
    TurnStore.list_recent(scope, session, opts)
  end

  def list_recent_turns(%RuntimeScope{} = scope, %Session{} = session, opts) do
    TurnStore.list_recent(scope, session, opts)
  end

  def list_workflow_steps(%Scope{} = scope, %Turn{} = turn) do
    WorkflowStepStore.list(scope, turn)
  end

  def stream_widget_turn(%Turn{} = turn) do
    TurnEvents.stream(turn, &turn_initial_events/1)
  end

  def run_widget_turn(%Scope{} = scope, %Turn{} = turn, attrs_override \\ []) do
    with {:ok, %Turn{} = turn} <- TurnLifecycle.mark_running(scope, turn),
         {:ok, _deadline_job} <-
           TurnDeadlineWorker.enqueue(turn.tenant_id, turn.id, turn.deadline_at),
         {:ok, attrs} <- widget_turn_attrs(scope, turn),
         attrs <- merge_widget_turn_attrs(attrs, attrs_override),
         attrs <- maybe_put_workflow_contract(attrs, workflow_contract_for_attrs(attrs)) do
      turn = publish_turn_started(scope, turn)

      result =
        if planned_workflow_attrs?(attrs) do
          generate_assistant_response(
            scope,
            turn.session,
            turn.user_message,
            nil,
            attrs,
            nil,
            nil
          )
        else
          with {:ok, grounding_context, retrieval_trace} <-
                 build_grounding_context(scope, turn.session, turn.user_message, attrs),
               {:ok, prompt} <-
                 build_prompt(scope, turn.session, grounding_context, attrs, turn.user_message) do
            generate_assistant_response(
              scope,
              turn.session,
              turn.user_message,
              prompt,
              attrs,
              grounding_context,
              retrieval_trace
            )
          end
        end

      case result do
        {:cancelled, %Turn{} = turn} ->
          {:ok, turn}

        {:ok, result} ->
          case maybe_cancel_workflow(scope, attrs, "before_turn_completion") do
            {:cancelled, %Turn{} = turn} ->
              {:ok, turn}

            :ok ->
              with {:ok, turn} <-
                     TurnLifecycle.mark_completed(scope, turn, result.assistant_message,
                       runtime_warnings: result.runtime_warnings
                     ) do
                if turn.status == "completed" do
                  TurnEvents.broadcast(turn, completed_turn_event(turn, result.assistant_message))
                end

                {:ok, turn}
              end
          end

        {:error, %{reason: %LLMError{} = error}} ->
          fail_widget_turn(scope, turn, error)

        {:error, reason} ->
          fail_widget_turn(scope, turn, FailureMetadata.assistant_turn_failed(reason))
      end
    else
      {:skip, %Turn{} = turn} ->
        {:ok, turn}

      {:error, %LLMError{} = error} ->
        fail_widget_turn(scope, turn, error)

      {:error, reason} ->
        fail_widget_turn(scope, turn, FailureMetadata.assistant_turn_failed(reason))
    end
  end

  def run_runtime_turn(%RuntimeScope{} = scope, %Turn{} = turn, attrs_override \\ []) do
    with {:ok, %Turn{} = turn} <- TurnLifecycle.mark_running(scope, turn),
         {:ok, attrs} <- runtime_turn_attrs(scope, turn),
         attrs <- merge_widget_turn_attrs(attrs, attrs_override) do
      turn = publish_turn_started(scope, turn)
      :ok = publish_turn_workflow_progress(scope, turn, "checking_catalog")

      result =
        with :ok <- maybe_cancel_workflow(scope, attrs, "before_retrieval"),
             {:ok, grounding_context, retrieval_trace} <-
               build_grounding_context(scope, turn.session, turn.user_message, attrs),
             :ok <- maybe_cancel_workflow(scope, attrs, "after_retrieval") do
          generate_runtime_response_or_fallback(
            scope,
            turn.session,
            turn.user_message,
            attrs,
            grounding_context,
            retrieval_trace
          )
        end

      case result do
        {:cancelled, %Turn{} = turn} ->
          {:ok, turn}

        {:ok, result} ->
          case maybe_cancel_workflow(scope, attrs, "before_turn_completion") do
            {:cancelled, %Turn{} = turn} ->
              {:ok, turn}

            :ok ->
              with {:ok, turn} <-
                     TurnLifecycle.mark_completed(scope, turn, result.assistant_message,
                       runtime_warnings: result.runtime_warnings
                     ) do
                if turn.status == "completed" do
                  TurnEvents.broadcast(turn, completed_turn_event(turn, result.assistant_message))
                end

                {:ok, turn}
              end
          end

        {:error, %{reason: %LLMError{} = error}} ->
          fail_runtime_turn(scope, turn, error)

        {:error, %LLMError{} = error} ->
          fail_runtime_turn(scope, turn, error)

        {:error, reason} ->
          fail_runtime_turn(scope, turn, FailureMetadata.assistant_turn_failed(reason))
      end
    else
      {:skip, %Turn{} = turn} ->
        {:ok, turn}

      {:error, %LLMError{} = error} ->
        fail_runtime_turn(scope, turn, error)

      {:error, reason} ->
        fail_runtime_turn(scope, turn, FailureMetadata.assistant_turn_failed(reason))
    end
  end

  def list_recent_messages(scope, session, opts \\ [])

  def list_recent_messages(%Scope{} = scope, %Session{} = session, opts) do
    MessageStore.list_recent(scope, session, opts)
  end

  def list_recent_messages(%RuntimeScope{} = scope, %Session{} = session, opts) do
    MessageStore.list_recent(scope, session, opts)
  end

  defp publish_turn_started(%Scope{} = scope, %Turn{} = turn) do
    metadata = ToolActivity.progress_metadata("understanding")

    turn =
      case TurnLifecycle.update_public_status(scope, turn, "thinking", metadata) do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    safe_turn_event_broadcast(turn, TurnEvents.started_event())
    safe_turn_event_broadcast(turn, TurnEvents.progress_event("understanding"))
    turn
  end

  defp publish_turn_started(%RuntimeScope{} = scope, %Turn{} = turn) do
    metadata = ToolActivity.progress_metadata("understanding")

    turn =
      case TurnLifecycle.update_public_status(scope, turn, "thinking", metadata) do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    safe_turn_event_broadcast(turn, TurnEvents.started_event())
    safe_turn_event_broadcast(turn, TurnEvents.progress_event("understanding"))
    turn
  end

  defp publish_turn_tool_progress(%Scope{} = scope, %Turn{} = turn, metadata) do
    turn =
      case TurnLifecycle.update_public_status(scope, turn, "tool_running", metadata) do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    safe_turn_event_broadcast(turn, TurnEvents.tool_event(metadata))
    safe_turn_event_broadcast(turn, TurnEvents.progress_event("checking_catalog", metadata))
    turn
  end

  defp publish_turn_workflow_progress(%Scope{} = scope, %Turn{} = turn, phase_id) do
    metadata = ToolActivity.progress_metadata(phase_id)
    public_status = public_status_for_progress(phase_id)

    turn =
      case TurnLifecycle.update_public_status(scope, turn, public_status, metadata) do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    safe_turn_event_broadcast(turn, TurnEvents.progress_event(phase_id))
    :ok
  end

  defp publish_turn_workflow_progress(%RuntimeScope{} = scope, %Turn{} = turn, phase_id) do
    metadata = ToolActivity.progress_metadata(phase_id)
    public_status = public_status_for_progress(phase_id)

    turn =
      case TurnLifecycle.update_public_status(scope, turn, public_status, metadata) do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    safe_turn_event_broadcast(turn, TurnEvents.progress_event(phase_id))
    :ok
  end

  defp public_status_for_progress("checking_catalog"), do: "tool_running"
  defp public_status_for_progress(_phase_id), do: "thinking"

  defp safe_turn_event_broadcast(%Turn{} = turn, %StreamEvent{} = event) do
    _ignored = TurnEvents.broadcast(turn, event)
    :ok
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp maybe_cancel_workflow(%Scope{} = scope, attrs, checkpoint) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn ->
        if TurnLifecycle.cancellation_requested?(scope, turn) do
          case TurnLifecycle.mark_cancelled(scope, turn,
                 checkpoint: checkpoint,
                 source: "widget"
               ) do
            {:ok, %Turn{status: "cancelled"} = cancelled_turn} ->
              safe_turn_event_broadcast(
                cancelled_turn,
                TurnEvents.cancelled_event(cancelled_turn)
              )

              {:cancelled, cancelled_turn}

            {:ok, _turn} ->
              :ok

            {:error, _reason} ->
              :ok
          end
        else
          :ok
        end

      _other ->
        :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp maybe_cancel_workflow(%RuntimeScope{} = scope, attrs, checkpoint) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn ->
        if TurnLifecycle.cancellation_requested?(scope, turn) do
          case TurnLifecycle.mark_cancelled(scope, turn,
                 checkpoint: checkpoint,
                 source: "widget"
               ) do
            {:ok, %Turn{status: "cancelled"} = cancelled_turn} ->
              safe_turn_event_broadcast(
                cancelled_turn,
                TurnEvents.cancelled_event(cancelled_turn)
              )

              {:cancelled, cancelled_turn}

            {:ok, _turn} ->
              :ok

            {:error, _reason} ->
              :ok
          end
        else
          :ok
        end

      _other ->
        :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp fail_widget_turn(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    FailureMetadata.fail_widget_turn(scope, turn, error)
  end

  defp fail_runtime_turn(%RuntimeScope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with {:ok, %Turn{} = failed_turn} <- TurnLifecycle.fail(scope, turn, error) do
      safe_turn_event_broadcast(failed_turn, TurnEvents.failed_event(failed_turn))
      {:ok, failed_turn}
    end
  end

  defp widget_turn_attrs(%Scope{} = scope, %Turn{} = turn) do
    with {:ok, attrs} <- Widget.chat_response_attrs(scope) do
      attrs =
        attrs
        |> Keyword.put(:turn, turn)
        |> Keyword.update(:llm_opts, [], fn llm_opts ->
          Keyword.put(llm_opts, :on_tool_progress, fn metadata ->
            publish_turn_tool_progress(scope, turn, metadata)
          end)
        end)

      {:ok, attrs}
    end
  end

  defp runtime_turn_attrs(%RuntimeScope{} = _scope, %Turn{} = turn) do
    workflow_contract = "planned_tool_answer"

    {:ok,
     [
       turn: turn,
       workflow_contract: workflow_contract,
       rag_opts: [use_embeddings: false],
       llm_opts: [
         workflow_contract: workflow_contract,
         native_tool_orchestration: true
       ]
     ]}
  end

  defp merge_widget_turn_attrs(attrs, override) when override in [nil, [], %{}], do: attrs

  defp merge_widget_turn_attrs(attrs, override) do
    override = Keyword.new(override)
    base_llm_opts = fetch_attr(attrs, :llm_opts, [])
    override_llm_opts = fetch_attr(override, :llm_opts, [])

    attrs
    |> Keyword.merge(override)
    |> Keyword.put(:turn, fetch_attr(attrs, :turn))
    |> Keyword.put(:llm_opts, Keyword.merge(base_llm_opts, override_llm_opts))
  end

  defp turn_initial_events(
         %Turn{status: "completed", assistant_message: %Message{} = message} = turn
       ) do
    [completed_turn_event(turn, message)]
  end

  defp turn_initial_events(%Turn{} = turn), do: TurnEvents.initial_events(turn)

  defp completed_turn_event(%Turn{} = turn, %Message{} = assistant_message) do
    response =
      %AgenticAssistantPlatformVe.LLM.Response{
        content: assistant_message.content_redacted,
        provider: assistant_message.metadata["provider"] || "unknown",
        model: assistant_message.metadata["model"] || "unknown",
        usage: %AgenticAssistantPlatformVe.LLM.Usage{}
      }

    StreamEvent.completed(response, %{
      "assistant_message" => assistant_message,
      "grounding" => stored_public_grounding(assistant_message),
      "turn" => turn
    })
  end

  defp build_prompt(
         %Scope{} = scope,
         %Session{} = session,
         grounding_context,
         attrs,
         user_message
       ) do
    case list_recent_messages(scope, session) do
      messages when is_list(messages) ->
        prompt_budget = prompt_budget(attrs)

        recall_context =
          ContextRecall.select(messages, user_message,
            recent_messages: messages,
            enabled: context_recall_enabled?(attrs),
            top_k: context_recall_top_k(attrs),
            token_cap: context_recall_token_cap(attrs),
            threshold: context_recall_threshold(attrs)
          )

        PromptBuilder.build(scope, session, messages,
          grounding_context: grounding_context,
          tools_evidence: fetch_attr(attrs, :tools_evidence),
          tool_chain_summary: fetch_attr(attrs, :tool_chain_summary),
          tool_loop_conclusion: fetch_attr(attrs, :tool_loop_conclusion),
          tool_loop_assessment: fetch_attr(attrs, :tool_loop_assessment),
          workflow_state: fetch_attr(attrs, :workflow_state),
          llm_opts: fetch_attr(attrs, :llm_opts, []),
          workflow_contract: fetch_attr(attrs, :workflow_contract),
          prompt_budget: prompt_budget,
          assistant_profile: assistant_profile(scope, attrs),
          recall_context: recall_context
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp build_prompt(
         %RuntimeScope{} = scope,
         %Session{} = session,
         grounding_context,
         attrs,
         _user_message
       ) do
    case list_recent_messages(scope, session) do
      messages when is_list(messages) ->
        PromptBuilder.build(scope, session, messages,
          grounding_context: grounding_context,
          tools_evidence: fetch_attr(attrs, :tools_evidence),
          tool_chain_summary: fetch_attr(attrs, :tool_chain_summary),
          tool_loop_conclusion: fetch_attr(attrs, :tool_loop_conclusion),
          tool_loop_assessment: fetch_attr(attrs, :tool_loop_assessment),
          workflow_state: fetch_attr(attrs, :workflow_state),
          llm_opts: fetch_attr(attrs, :llm_opts, []),
          workflow_contract: fetch_attr(attrs, :workflow_contract),
          prompt_budget: prompt_budget(attrs),
          assistant_profile: assistant_profile(scope, attrs)
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp assistant_profile(%Scope{} = scope, attrs) do
    attrs = Map.new(attrs)

    if Map.has_key?(attrs, :assistant_profile) or Map.has_key?(attrs, "assistant_profile") do
      fetch_attr(attrs, :assistant_profile)
    else
      Tenants.get_assistant_profile(scope)
    end
  end

  defp assistant_profile(%RuntimeScope{} = scope, attrs) do
    attrs = Map.new(attrs)

    if Map.has_key?(attrs, :assistant_profile) or Map.has_key?(attrs, "assistant_profile") do
      fetch_attr(attrs, :assistant_profile)
    else
      with assistant when not is_nil(assistant) <- Assistants.get_assistant(scope.assistant_id) do
        Assistants.get_expertise_profile(assistant)
      end
    end
  end

  defp build_grounding_context(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         attrs
       ) do
    rag_opts = fetch_attr(attrs, :rag_opts, [])

    case RAG.build_grounding(scope, session, user_message, rag_opts) do
      {:ok, %RAGContext{} = context, %RetrievalTrace{} = trace} ->
        {:ok, context, trace}

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _reason} ->
        {:ok, nil, nil}
    end
  end

  defp build_grounding_context(
         %RuntimeScope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         attrs
       ) do
    rag_opts = fetch_attr(attrs, :rag_opts, [])

    case RAG.build_grounding(scope, session, user_message, rag_opts) do
      {:ok, %RAGContext{} = context, %RetrievalTrace{} = trace} ->
        {:ok, context, trace}

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _reason} ->
        {:ok, nil, nil}
    end
  end

  defp generate_runtime_response_or_fallback(
         %RuntimeScope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    if planned_workflow_attrs?(attrs) do
      with {:ok, prompt} <- build_prompt(scope, session, grounding_context, attrs, user_message),
           {:ok, result} <-
             generate_assistant_response(
               scope,
               session,
               user_message,
               prompt,
               attrs,
               grounding_context,
               retrieval_trace
             ) do
        {:ok, result}
      else
        {:cancelled, %Turn{}} = cancelled ->
          cancelled

        {:error, _reason} ->
          generate_runtime_rag_response(
            scope,
            session,
            user_message,
            attrs,
            grounding_context,
            retrieval_trace
          )
      end
    else
      generate_runtime_rag_response(
        scope,
        session,
        user_message,
        attrs,
        grounding_context,
        retrieval_trace
      )
    end
  end

  defp generate_runtime_rag_response(
         %RuntimeScope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    answer_text = runtime_rag_answer(grounding_context)
    presentation = runtime_rag_presentation(grounding_context)

    public_grounding =
      RecommendationPresentation.public_grounding_metadata(grounding_context, presentation)

    response =
      %LLM.Response{
        content: answer_text,
        provider: "agentic_assistant_platform",
        model: "organization-rag-grounded-v1",
        usage: LLM.Usage.estimate([%{content: user_message.content_redacted}], answer_text),
        metadata: %{
          "scope_type" => scope.scope_type,
          "assistant_role" => scope.role,
          "allowed_tenant_count" => length(scope.allowed_tenant_ids || []),
          "retrieval_mode" => grounding_context && grounding_context.retrieval_mode
        }
      }

    with {:ok, %{message: assistant_message}} <-
           append_assistant_message(scope, session, response.content,
             metadata: assistant_metadata(response, public_grounding)
           ) do
      maybe_mark_trace_completed(scope, retrieval_trace, nil, response)

      {:ok,
       %{
         session: session,
         user_message: user_message,
         assistant_message: assistant_message,
         response: response,
         grounding_context: grounding_context,
         retrieval_trace: retrieval_trace,
         runtime_warnings: runtime_rag_warnings(grounding_context, attrs)
       }}
    end
  end

  defp runtime_rag_answer(%RAGContext{citations: citations})
       when is_list(citations) and citations != [] do
    product_names =
      citations
      |> Enum.map(& &1.title)
      |> Enum.filter(&is_binary/1)
      |> Enum.take(3)

    case product_names do
      [] ->
        "Encontre opciones en las tiendas conectadas. Revisa las recomendaciones para comparar disponibilidad y precio segun la informacion sincronizada."

      [single] ->
        "Encontre una opcion relevante en las tiendas conectadas: #{single}. Revisa la tarjeta para ver la informacion sincronizada disponible."

      names ->
        "Encontre opciones relevantes en las tiendas conectadas: #{Enum.join(names, ", ")}. Revisa las recomendaciones para comparar la informacion sincronizada disponible."
    end
  end

  defp runtime_rag_answer(_grounding_context) do
    "No encontre productos relevantes en las tiendas conectadas para esa busqueda. Puedo intentar con otra descripcion, categoria o marca."
  end

  defp runtime_rag_presentation(%RAGContext{citations: citations})
       when is_list(citations) and citations != [] do
    %{
      mode: "recommended",
      selected_products: [],
      selected_citation_keys:
        citations
        |> Enum.map(& &1.key)
        |> Enum.filter(&is_binary/1)
        |> Enum.take(5)
    }
  end

  defp runtime_rag_presentation(_grounding_context), do: RecommendationPresentation.none()

  defp runtime_rag_warnings(%RAGContext{citations: citations}, _attrs)
       when is_list(citations) and citations != [],
       do: []

  defp runtime_rag_warnings(_grounding_context, _attrs), do: ["organization_rag_no_results"]

  defp generate_assistant_response(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         prompt,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    workflow_contract = workflow_contract_for_attrs(attrs)

    attrs =
      if is_nil(workflow_contract),
        do: attrs,
        else: put_workflow_contract(attrs, workflow_contract)

    llm_opts =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> Keyword.new()
      |> maybe_enable_live_facts_tool(attrs)

    llm_opts =
      if is_nil(workflow_contract),
        do: llm_opts,
        else: Keyword.put(llm_opts, :workflow_contract, workflow_contract)

    cond do
      Workflow.planner?(workflow_contract) ->
        run_planned_workflow(
          scope,
          session,
          user_message,
          prompt,
          attrs,
          grounding_context,
          retrieval_trace,
          llm_opts,
          workflow_contract
        )

      true ->
        generate_direct_assistant_response(
          scope,
          session,
          user_message,
          prompt,
          attrs,
          grounding_context,
          retrieval_trace,
          llm_opts
        )
    end
  end

  defp generate_assistant_response(
         %RuntimeScope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         prompt,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    workflow_contract = workflow_contract_for_attrs(attrs)

    attrs =
      if is_nil(workflow_contract),
        do: attrs,
        else: put_workflow_contract(attrs, workflow_contract)

    llm_opts =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> Keyword.new()
      |> maybe_enable_live_facts_tool(attrs)

    llm_opts =
      if is_nil(workflow_contract),
        do: llm_opts,
        else: Keyword.put(llm_opts, :workflow_contract, workflow_contract)

    if Workflow.planner?(workflow_contract) do
      run_planned_workflow(
        scope,
        session,
        user_message,
        prompt,
        attrs,
        grounding_context,
        retrieval_trace,
        llm_opts,
        workflow_contract
      )
    else
      generate_runtime_rag_response(
        scope,
        session,
        user_message,
        attrs,
        grounding_context,
        retrieval_trace
      )
    end
  end

  defp generate_direct_assistant_response(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         prompt,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts
       ) do
    request = build_llm_request(scope, session, prompt, attrs, grounding_context)
    tool_opts = tool_execution_opts(scope, attrs, llm_opts)

    LegacyDirectWorkflow.run(%{
      scope: scope,
      session: session,
      user_message: user_message,
      request: request,
      prompt: prompt,
      grounding_context: grounding_context,
      retrieval_trace: retrieval_trace,
      llm_opts: llm_opts,
      tool_opts: tool_opts,
      ops: legacy_direct_workflow_ops()
    })
  end

  defp run_planned_workflow(
         scope,
         session,
         user_message,
         _final_prompt,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts,
         workflow_contract
       ) do
    opts = %{
      scope: scope,
      session: session,
      user_message: user_message,
      attrs: attrs,
      grounding_context: grounding_context,
      retrieval_trace: retrieval_trace,
      llm_opts: llm_opts,
      workflow_contract: workflow_contract,
      ops: planned_workflow_ops()
    }

    case resolve_planned_runtime(scope, workflow_contract) do
      {:static, _metadata} ->
        PlannedWorkflow.run(opts)

      {:assignment, loaded_workflow, metadata} ->
        AssignmentBackedPlannedWorkflow.run(
          Map.merge(opts, %{
            loaded_workflow: loaded_workflow,
            runtime_adoption_metadata: metadata
          })
        )

      {:error, reason, metadata} ->
        assignment_runtime_unavailable(opts, reason, metadata)
    end
  end

  defp resolve_planned_runtime(%RuntimeScope{} = runtime_scope, workflow_contract) do
    LiveAssignmentResolver.resolve(runtime_scope, workflow_contract: workflow_contract)
  end

  defp resolve_planned_runtime(%Scope{} = scope, workflow_contract) do
    config = AdoptionPolicy.config()

    if runtime_adoption_enabled?(config) do
      case RuntimeScope.from_tenant_scope(scope) do
        {:ok, %RuntimeScope{} = runtime_scope} ->
          LiveAssignmentResolver.resolve(runtime_scope,
            workflow_contract: workflow_contract,
            config: config
          )

        {:error, reason} ->
          metadata =
            %{
              workflow_runtime_source: "assignment",
              workflow_key: workflow_contract,
              environment: AdoptionPolicy.default_environment(config),
              rollout_scope: AdoptionPolicy.default_rollout_scope(config)
            }
            |> AdoptionMetadata.blocked("invalid_scope")

          {:error, reason, metadata}
      end
    else
      {:static, %{}}
    end
  end

  defp assignment_runtime_unavailable(%{} = opts, reason, metadata) do
    error =
      LLMError.provider_unavailable("Assignment-backed workflow unavailable", %{
        "workflow_runtime_source" => "assignment",
        "runtime_failure" => to_string(reason),
        "agentic_workflow_runtime" => AdoptionMetadata.project(metadata)
      })

    {:error,
     %{
       session: Map.get(opts, :session),
       user_message: Map.get(opts, :user_message),
       attempts: [],
       reason: error
     }}
  end

  defp runtime_adoption_enabled?(config), do: config_option(config, :enabled, false) == true

  defp config_option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} ->
        value

      :error ->
        case List.keyfind(opts, to_string(key), 0) do
          {_key, value} -> value
          nil -> default
        end
    end
  end

  defp config_option(%{} = opts, key, default),
    do: Map.get(opts, key, Map.get(opts, to_string(key), default))

  defp config_option(_opts, _key, default), do: default

  defp planned_workflow_ops do
    %{
      append_assistant_message: &append_assistant_message/4,
      assistant_metadata: &assistant_metadata/2,
      assistant_profile: &assistant_profile/2,
      build_final_prompt: &build_prompt/5,
      build_phase_request: &build_phase_request/8,
      complete_phase: &AttemptRunner.complete_phase/1,
      complete_strict_phase: &ChatAttemptRuntimeAdapter.complete_phase/1,
      complete_workflow_step: &WorkflowStepRecorder.complete/5,
      fail_workflow_step: &WorkflowStepRecorder.fail/4,
      list_recent_messages: &list_recent_messages/2,
      maybe_mark_trace_completed: &maybe_mark_trace_completed/4,
      maybe_cancel_workflow: &maybe_cancel_workflow/3,
      maybe_notify_tool_progress: &maybe_notify_tool_progress/1,
      notify_workflow_progress: &notify_workflow_progress/3,
      prompt_budget: &prompt_budget/1,
      start_workflow_step: &WorkflowStepRecorder.start/4,
      tool_execution_opts: &tool_execution_opts/3
    }
  end

  defp legacy_direct_workflow_ops, do: planned_workflow_ops()

  defp generate_assistant_response_stream(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         prompt,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    llm_opts =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> maybe_enable_live_facts_tool(attrs)

    request = build_llm_request(scope, session, prompt, attrs, grounding_context)

    LegacyDirectWorkflow.stream(%{
      scope: scope,
      session: session,
      user_message: user_message,
      request: request,
      prompt: prompt,
      grounding_context: grounding_context,
      retrieval_trace: retrieval_trace,
      llm_opts: llm_opts,
      tool_opts: tool_execution_opts(scope, attrs, llm_opts),
      ops: legacy_direct_workflow_ops()
    })
  end

  defp generate_planned_response_stream(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         attrs
       ) do
    case generate_assistant_response(scope, session, user_message, nil, attrs, nil, nil) do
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
             [StreamEvent.started(%{"mode" => "buffered_planned_tool_answer"})] ++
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

  defp build_llm_request(%Scope{} = scope, %Session{} = session, prompt, attrs, grounding_context) do
    reasoning = chat_reasoning_policy(grounding_context)

    build_phase_request(
      scope,
      session,
      prompt,
      attrs,
      grounding_context,
      "answer",
      RecommendationPresentation.response_format(),
      reasoning
    )
  end

  defp build_phase_request(
         scope,
         %Session{} = session,
         prompt,
         attrs,
         grounding_context,
         phase,
         response_format,
         reasoning
       ) do
    LLMRequest.new!(scope, %{
      session_public_id: session.public_id,
      messages: prompt.messages,
      model: fetch_attr(attrs, :model, nil),
      metadata:
        %{
          input_hash: prompt.input_hash,
          input_message_count: prompt.input_message_count,
          grounding: internal_grounding_metadata(grounding_context),
          prompt_budget_mode: prompt_budget_mode(prompt_budget(attrs), attrs),
          reasoning: reasoning,
          reasoning_effort: reasoning.effort,
          workflow_phase: phase,
          workflow_contract: fetch_attr(attrs, :workflow_contract),
          context_manifest: prompt.context_manifest
        }
        |> maybe_put_response_format(response_format)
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

  defp assistant_metadata(response, public_grounding) do
    %{
      provider: response.provider,
      model: response.model,
      input_tokens: response.usage.input_tokens,
      output_tokens: response.usage.output_tokens,
      estimated_cost_micros: response.usage.estimated_cost_micros,
      grounding: public_grounding
    }
  end

  defp internal_grounding_metadata(nil), do: %{}

  defp internal_grounding_metadata(%RAGContext{} = context),
    do: RAGContext.grounding_metadata(context)

  defp stored_public_grounding(%Message{metadata: metadata}) when is_map(metadata),
    do: metadata["grounding"] || %{}

  defp stored_public_grounding(_message), do: %{}

  defp maybe_enable_live_facts_tool(llm_opts, attrs) do
    rag_opts = fetch_attr(attrs, :rag_opts, [])

    if ToolLoop.enabled?(llm_opts) and Keyword.has_key?(rag_opts, :live_facts) do
      Keyword.put(llm_opts, :live_facts_enabled, true)
    else
      llm_opts
    end
  end

  defp maybe_put_response_format(metadata, nil), do: metadata

  defp maybe_put_response_format(metadata, response_format),
    do: Map.put(metadata, :response_format, response_format)

  defp tool_execution_opts(%Scope{} = scope, attrs, llm_opts) do
    rag_opts = fetch_attr(attrs, :rag_opts, [])

    case Keyword.fetch(rag_opts, :live_facts) do
      {:ok, live_facts} -> Keyword.put(llm_opts, :live_facts, live_facts)
      :error -> maybe_put_default_live_facts_for_provider(scope, llm_opts)
    end
  end

  defp tool_execution_opts(%RuntimeScope{} = _scope, attrs, llm_opts) do
    rag_opts = fetch_attr(attrs, :rag_opts, [])

    case Keyword.fetch(rag_opts, :live_facts) do
      {:ok, live_facts} -> Keyword.put(llm_opts, :live_facts, live_facts)
      :error -> llm_opts
    end
  end

  defp maybe_put_default_live_facts_for_provider(scope, llm_opts) do
    if Keyword.get(llm_opts, :provider) in [:fake, "fake"] do
      llm_opts
    else
      maybe_put_default_live_facts(scope, llm_opts)
    end
  end

  defp maybe_put_default_live_facts(%Scope{} = scope, llm_opts) do
    case Ecommerce.list_connection_settings(scope, status: "active") do
      [setting | _rest] -> Keyword.put(llm_opts, :live_facts, %{setting: setting})
      [] -> llm_opts
    end
  end

  defp buffered_tool_progress_events(attempts) do
    attempts
    |> Enum.reduce({[], nil}, fn attempt, {events, activity_text} ->
      metadata = attempt.metadata || %{}
      activity_text = metadata["tool_activity_text"] || activity_text

      case metadata["tool_names"] || metadata["native_tool_names"] do
        names when is_list(names) and names != [] ->
          tool_calls =
            Enum.map(names, fn name ->
              %{"function" => %{"name" => name}}
            end)

          event_metadata =
            %{"tool_calls" => tool_calls}
            |> Map.merge(ToolActivity.metadata(activity_text))

          {events ++ [StreamEvent.tool_call_delta(event_metadata)], activity_text}

        _other ->
          {events, activity_text}
      end
    end)
    |> elem(0)
  end

  defp prompt_budget(attrs) do
    case fetch_attr(attrs, :prompt_budget) do
      %PromptBudget{} = budget ->
        budget

      opts when is_list(opts) ->
        PromptBudget.new(opts)

      _other ->
        PromptBudget.new(mode: fetch_attr(attrs, :prompt_budget_mode, "8k") || "8k")
    end
  end

  defp prompt_budget_mode(%PromptBudget{} = budget, attrs) do
    budget.metadata[:budget_mode] || budget.metadata["budget_mode"] ||
      fetch_attr(attrs, :prompt_budget_mode) || "8k"
  end

  defp chat_reasoning_policy(%RAGContext{citations: citations}) when length(citations) > 1 do
    ReasoningPolicy.for(:product_comparison)
  end

  defp chat_reasoning_policy(%RAGContext{}), do: ReasoningPolicy.for(:grounded_answer)
  defp chat_reasoning_policy(_grounding_context), do: ReasoningPolicy.for(:simple_chat)

  defp maybe_mark_trace_completed(
         %Scope{} = scope,
         %RetrievalTrace{} = trace,
         %Message{} = assistant_message,
         attempt
       ) do
    case Traces.mark_completed(scope, trace, assistant_message, attempt) do
      {:ok, _trace} -> :ok
      {:error, _reason} -> :ok
    end
  end

  defp maybe_mark_trace_completed(_scope, _trace, _assistant_message, _attempt), do: :ok

  defp maybe_notify_tool_progress(llm_opts) do
    metadata = ToolActivity.metadata(Keyword.get(llm_opts, :tool_activity_text))

    case Keyword.get(llm_opts, :on_tool_progress) do
      fun when is_function(fun, 1) ->
        safe_progress_callback(fn -> fun.(metadata) end)

      fun when is_function(fun, 0) ->
        safe_progress_callback(fun)

      _other ->
        :ok
    end
  end

  defp notify_workflow_progress(%Scope{} = scope, attrs, phase_id) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn -> publish_turn_workflow_progress(scope, turn, phase_id)
      _other -> :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp notify_workflow_progress(%RuntimeScope{} = scope, attrs, phase_id) do
    case fetch_attr(attrs, :turn) do
      %Turn{} = turn -> publish_turn_workflow_progress(scope, turn, phase_id)
      _other -> :ok
    end
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp safe_progress_callback(fun) when is_function(fun, 0) do
    _ignored = fun.()
    :ok
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  defp context_recall_enabled?(attrs) do
    attrs
    |> fetch_attr(:context_recall, [])
    |> context_recall_value(:enabled, false)
  end

  defp context_recall_top_k(attrs) do
    attrs
    |> fetch_attr(:context_recall, [])
    |> context_recall_value(:top_k, 2)
  end

  defp context_recall_token_cap(attrs) do
    attrs
    |> fetch_attr(:context_recall, [])
    |> context_recall_value(:token_cap, 220)
  end

  defp context_recall_threshold(attrs) do
    attrs
    |> fetch_attr(:context_recall, [])
    |> context_recall_value(:threshold, 0.22)
  end

  defp context_recall_value(opts, key, default) when is_list(opts),
    do: Keyword.get(opts, key, default)

  defp context_recall_value(opts, key, default) when is_map(opts),
    do: Map.get(opts, key, Map.get(opts, to_string(key), default))

  defp context_recall_value(_opts, _key, default), do: default

  defp planned_workflow_attrs?(attrs), do: Workflow.planner?(workflow_contract_for_attrs(attrs))

  defp workflow_contract_for_attrs(attrs) do
    llm_opts =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> Keyword.new()

    case fetch_attr(attrs, :workflow_contract) || Keyword.get(llm_opts, :workflow_contract) do
      nil -> nil
      workflow_contract -> Workflow.normalize_contract(workflow_contract)
    end
  end

  defp put_workflow_contract(attrs, workflow_contract) do
    llm_opts =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> Keyword.new()
      |> Keyword.put(:workflow_contract, workflow_contract)

    attrs
    |> put_attr(:workflow_contract, workflow_contract)
    |> put_attr(:llm_opts, llm_opts)
  end

  defp maybe_put_workflow_contract(attrs, nil), do: attrs

  defp maybe_put_workflow_contract(attrs, workflow_contract),
    do: put_workflow_contract(attrs, workflow_contract)

  defp put_attr(attrs, key, value) when is_list(attrs), do: Keyword.put(attrs, key, value)
  defp put_attr(attrs, key, value) when is_map(attrs), do: Map.put(attrs, key, value)
  defp put_attr(_attrs, key, value), do: [{key, value}]

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end
end
