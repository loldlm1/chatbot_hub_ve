defmodule ChatbotHubVe.Chat do
  alias ChatbotHubVe.Chat.CompactionCoordinator
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.MemoryCoordinator
  alias ChatbotHubVe.Chat.MessageStore
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Runtime.AttemptRunner
  alias ChatbotHubVe.Chat.Runtime.FailureMetadata
  alias ChatbotHubVe.Chat.Runtime.LegacyDirectWorkflow
  alias ChatbotHubVe.Chat.Runtime.PlannedWorkflow
  alias ChatbotHubVe.Chat.Runtime.WorkflowStepRecorder
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionStore
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.TurnEvents
  alias ChatbotHubVe.Chat.TurnLifecycle
  alias ChatbotHubVe.Chat.TurnStore
  alias ChatbotHubVe.Chat.Workers.TurnDeadlineWorker
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.Chat.WorkflowStepStore
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Request, as: LLMRequest
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.ToolLoop
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.RAG.Traces
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Widget

  def start_session(%Scope{} = scope, attrs \\ %{}) do
    SessionStore.start_session(scope, attrs)
  end

  def get_session(%Scope{} = scope, id) do
    SessionStore.get(scope, id)
  end

  def get_session_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    SessionStore.get_by_public_id(scope, public_id)
  end

  def get_session_by_public_id(%Scope{}, _public_id), do: nil

  def resume_session(%Scope{} = scope, public_id, attrs \\ %{}) when is_binary(public_id) do
    SessionStore.resume(scope, public_id, attrs)
  end

  def resume_widget_session(%Scope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    SessionStore.resume_widget(scope, public_id, origin)
  end

  def resume_widget_session(%Scope{}, _public_id, _origin), do: {:error, :not_found}

  def close_session(%Scope{} = scope, public_id) do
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

  def append_assistant_message(scope, session_or_public_id, content, attrs \\ [])

  def append_assistant_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    MessageStore.append_assistant(scope, session, content, attrs)
  end

  def append_assistant_message(%Scope{} = scope, session_public_id, content, attrs)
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

  def retry_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    TurnStore.retry(scope, session_public_id, turn_public_id)
  end

  def retry_widget_turn(%Scope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def get_turn(%Scope{} = scope, id) when is_integer(id) do
    TurnStore.get(scope, id)
  end

  def get_turn(%Scope{}, _id), do: nil

  def get_turn_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    TurnStore.get_by_public_id(scope, session, public_id)
  end

  def get_turn_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def list_recent_turns(%Scope{} = scope, %Session{} = session, opts \\ []) do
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
        {:ok, result} ->
          with {:ok, turn} <-
                 TurnLifecycle.mark_completed(scope, turn, result.assistant_message,
                   runtime_warnings: result.runtime_warnings
                 ) do
            if turn.status == "completed" do
              TurnEvents.broadcast(turn, completed_turn_event(turn, result.assistant_message))
            end

            {:ok, turn}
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

  def list_recent_messages(%Scope{} = scope, %Session{} = session, opts \\ []) do
    MessageStore.list_recent(scope, session, opts)
  end

  def get_current_summary(%Scope{} = scope, %Session{} = session) do
    CompactionCoordinator.get_current_summary(scope, session)
  end

  def list_session_summaries(%Scope{} = scope, %Session{} = session) do
    CompactionCoordinator.list_session_summaries(scope, session)
  end

  def get_session_memory(%Scope{} = scope, %Session{} = session) do
    MemoryCoordinator.get(scope, session)
  end

  def get_or_create_session_memory(%Scope{} = scope, %Session{} = session) do
    MemoryCoordinator.get_or_create(scope, session)
  end

  def update_session_memory(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Message{} = assistant_message,
        opts \\ []
      ) do
    MemoryCoordinator.update(scope, session, user_message, assistant_message, opts)
  end

  def repair_session_memory(%Scope{} = scope, %Session{} = session) do
    with messages when is_list(messages) <- list_recent_messages(scope, session) do
      MemoryCoordinator.repair(scope, session, messages)
    end
  end

  def compact_session(%Scope{} = scope, %Session{} = session, opts \\ []) do
    CompactionCoordinator.compact_session(scope, session, opts)
  end

  defp publish_turn_started(%Scope{} = scope, %Turn{} = turn) do
    turn =
      case TurnLifecycle.update_public_status(scope, turn, "thinking") do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    TurnEvents.broadcast(turn, TurnEvents.started_event())
    turn
  end

  defp publish_turn_tool_progress(%Scope{} = scope, %Turn{} = turn, metadata) do
    turn =
      case TurnLifecycle.update_public_status(scope, turn, "tool_running") do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    TurnEvents.broadcast(turn, TurnEvents.tool_event(metadata))
    turn
  end

  defp fail_widget_turn(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    FailureMetadata.fail_widget_turn(scope, turn, error)
  end

  defp widget_turn_attrs(%Scope{} = scope, %Turn{} = turn) do
    with {:ok, attrs} <- Widget.chat_response_attrs(scope) do
      attrs =
        attrs
        |> Keyword.put(:turn, turn)
        |> Keyword.update(:llm_opts, [max_attempts: 1], fn llm_opts ->
          llm_opts
          |> Keyword.put(:max_attempts, 1)
          |> Keyword.put(:on_tool_progress, fn metadata ->
            publish_turn_tool_progress(scope, turn, metadata)
          end)
        end)

      {:ok, attrs}
    end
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
      %ChatbotHubVe.LLM.Response{
        content: assistant_message.content_redacted,
        provider: assistant_message.metadata["provider"] || "unknown",
        model: assistant_message.metadata["model"] || "unknown",
        usage: %ChatbotHubVe.LLM.Usage{}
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
        with {:ok, session, prompt_messages, current_summary} <-
               CompactionCoordinator.prepare_context(
                 scope,
                 session,
                 messages,
                 attrs,
                 user_message
               ) do
          prompt_budget = prompt_budget(attrs)
          memory = get_session_memory(scope, session)

          recall_context =
            ContextRecall.select(messages, user_message,
              recent_messages: prompt_messages,
              enabled: context_recall_enabled?(attrs),
              top_k: context_recall_top_k(attrs),
              token_cap: context_recall_token_cap(attrs),
              threshold: context_recall_threshold(attrs)
            )

          PromptBuilder.build(scope, session, prompt_messages,
            grounding_context: grounding_context,
            tools_evidence: fetch_attr(attrs, :tools_evidence),
            tool_chain_summary: fetch_attr(attrs, :tool_chain_summary),
            tool_loop_conclusion: fetch_attr(attrs, :tool_loop_conclusion),
            tool_loop_assessment: fetch_attr(attrs, :tool_loop_assessment),
            workflow_state: fetch_attr(attrs, :workflow_state),
            prompt_budget: prompt_budget,
            current_summary: current_summary,
            assistant_profile: assistant_profile(scope, attrs),
            memory: memory,
            recall_context: recall_context
          )
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp assistant_profile(scope, attrs) do
    attrs = Map.new(attrs)

    if Map.has_key?(attrs, :assistant_profile) or Map.has_key?(attrs, "assistant_profile") do
      fetch_attr(attrs, :assistant_profile)
    else
      Tenants.get_assistant_profile(scope)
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
    PlannedWorkflow.run(%{
      scope: scope,
      session: session,
      user_message: user_message,
      attrs: attrs,
      grounding_context: grounding_context,
      retrieval_trace: retrieval_trace,
      llm_opts: llm_opts,
      workflow_contract: workflow_contract,
      ops: planned_workflow_ops()
    })
  end

  defp planned_workflow_ops do
    %{
      append_assistant_message: &append_assistant_message/4,
      assistant_metadata: &assistant_metadata/2,
      assistant_profile: &assistant_profile/2,
      build_final_prompt: &build_prompt/5,
      build_phase_request: &build_phase_request/8,
      complete_phase: &AttemptRunner.complete_phase/1,
      complete_phase_with_fallback: &AttemptRunner.complete_phase_with_fallback/8,
      complete_workflow_step: &WorkflowStepRecorder.complete/5,
      fail_workflow_step: &WorkflowStepRecorder.fail/4,
      get_session_memory: &get_session_memory/2,
      list_recent_messages: &list_recent_messages/2,
      maybe_mark_trace_completed: &maybe_mark_trace_completed/4,
      maybe_notify_tool_progress: &maybe_notify_tool_progress/1,
      maybe_update_session_memory: &MemoryCoordinator.maybe_update/5,
      prepare_compaction_context: &CompactionCoordinator.prepare_context/5,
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
         %Scope{} = scope,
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
        ChatbotHubVe.LLM.Usage.new(%{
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
            |> maybe_put_tool_activity_text(activity_text)

          {events ++ [StreamEvent.tool_call_delta(event_metadata)], activity_text}

        _other ->
          {events, activity_text}
      end
    end)
    |> elem(0)
  end

  defp maybe_put_tool_activity_text(metadata, text) when is_binary(text) and text != "",
    do: Map.put(metadata, "tool_activity_text", String.slice(text, 0, 140))

  defp maybe_put_tool_activity_text(metadata, _text), do: metadata

  defp prompt_budget(attrs) do
    CompactionCoordinator.prompt_budget(attrs)
  end

  defp prompt_budget_mode(%PromptBudget{} = budget, attrs) do
    CompactionCoordinator.prompt_budget_mode(budget, attrs)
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
    metadata =
      llm_opts
      |> Keyword.get(:tool_activity_text)
      |> tool_activity_metadata()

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

  defp tool_activity_metadata(text) when is_binary(text) do
    text = String.trim(text)

    if text == "" do
      %{}
    else
      %{"tool_activity_text" => String.slice(text, 0, 140)}
    end
  end

  defp tool_activity_metadata(_text), do: %{}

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
