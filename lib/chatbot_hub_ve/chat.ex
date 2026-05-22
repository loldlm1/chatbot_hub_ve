defmodule ChatbotHubVe.Chat do
  import Ecto.Query

  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.ContextManifests
  alias ChatbotHubVe.Chat.ContextRecall
  alias ChatbotHubVe.Chat.EvidenceBuilder
  alias ChatbotHubVe.Chat.LocalCompactor
  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.PlannerDecision
  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.PromptManifest
  alias ChatbotHubVe.Chat.RecommendationPresentation
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.Chat.SummaryPromptBuilder
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Chat.TurnEvents
  alias ChatbotHubVe.Chat.Workflow
  alias ChatbotHubVe.Chat.WorkflowStep
  alias ChatbotHubVe.Chat.Workers.TurnWorker
  alias ChatbotHubVe.Ecommerce
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.LLM.ConcurrencyLimiter
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.LLM.ProviderPacer
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Request, as: LLMRequest
  alias ChatbotHubVe.LLM.RouteCatalog
  alias ChatbotHubVe.LLM.RetryPolicy
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.LLM.ToolExecutor
  alias ChatbotHubVe.LLM.ToolLoop
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.RAG.Traces
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Scope
  alias ChatbotHubVe.Usage
  alias ChatbotHubVe.Widget

  @session_collision_attempts 3
  @client_turn_id_pattern ~r/^[A-Za-z0-9_-]+$/
  @deterministic_planner_greeting_texts [
    "hola",
    "buenas",
    "buen dia",
    "buenos dias",
    "buenas tardes",
    "buenas noches",
    "hello",
    "hi",
    "gracias",
    "muchas gracias",
    "ok gracias",
    "listo gracias",
    "adios",
    "chao",
    "hasta luego"
  ]

  def start_session(%Scope{} = scope, attrs \\ %{}) do
    do_start_session(scope, attrs, @session_collision_attempts)
  end

  def get_session(%Scope{} = scope, id) do
    Repo.get_by(Session, id: id, tenant_id: scope.tenant_id)
  end

  def get_session_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    Repo.get_by(Session, public_id: public_id, tenant_id: scope.tenant_id)
  end

  def get_session_by_public_id(%Scope{}, _public_id), do: nil

  def resume_session(%Scope{} = scope, public_id, attrs \\ %{}) when is_binary(public_id) do
    case get_session_by_public_id(scope, public_id) do
      %Session{} = session -> touch_session(session, attrs)
      nil -> {:error, :not_found}
    end
  end

  def resume_widget_session(%Scope{} = scope, public_id, origin)
      when is_binary(public_id) and is_binary(origin) do
    with {:ok, %Session{} = session} <- resume_session(scope, public_id),
         :ok <- ensure_session_origin(session, origin) do
      {:ok, session}
    end
  end

  def resume_widget_session(%Scope{}, _public_id, _origin), do: {:error, :not_found}

  def close_session(%Scope{} = scope, public_id) do
    case get_session_by_public_id(scope, public_id) do
      %Session{} = session ->
        session
        |> Session.update_changeset(%{status: "closed"})
        |> Repo.update()

      nil ->
        {:error, :not_found}
    end
  end

  def append_user_message(scope, session_or_public_id, content, attrs \\ [])

  def append_user_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- ensure_session_tenant(scope, session),
         {:ok, session} <- ensure_session_active(session),
         {:ok, content} <- validate_user_message(content) do
      do_append_message(scope, session, "user", content, attrs)
    end
  end

  def append_user_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case get_session_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_user_message(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
  end

  def append_assistant_message(scope, session_or_public_id, content, attrs \\ [])

  def append_assistant_message(%Scope{} = scope, %Session{} = session, content, attrs) do
    with :ok <- ensure_session_tenant(scope, session),
         {:ok, session} <- ensure_session_active(session),
         {:ok, content} <- validate_assistant_message(normalize_assistant_output(content)) do
      do_append_message(scope, session, "assistant", content, attrs)
    end
  end

  def append_assistant_message(%Scope{} = scope, session_public_id, content, attrs)
      when is_binary(session_public_id) do
    case get_session_by_public_id(scope, session_public_id) do
      %Session{} = session -> append_assistant_message(scope, session, content, attrs)
      nil -> {:error, :not_found}
    end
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
    with %Session{} = session <- get_session_by_public_id(scope, session_public_id),
         {:ok, client_turn_id} <- validate_client_turn_id(fetch_attr(attrs, :client_turn_id)),
         {:ok, content} <- validate_user_message(content) do
      create_or_get_widget_turn(scope, session, content, client_turn_id, attrs)
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def start_widget_turn(%Scope{}, _session_public_id, _content, _attrs), do: {:error, :not_found}

  def retry_widget_turn(%Scope{} = scope, session_public_id, turn_public_id)
      when is_binary(session_public_id) and is_binary(turn_public_id) do
    with %Session{} = session <- get_session_by_public_id(scope, session_public_id),
         %Turn{} = turn <- get_turn_by_public_id(scope, session, turn_public_id),
         {:ok, turn} <- requeue_failed_turn(scope, turn),
         {:ok, _job} <- TurnWorker.enqueue(scope.tenant_id, turn.id) do
      {:ok, turn}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  def retry_widget_turn(%Scope{}, _session_public_id, _turn_public_id),
    do: {:error, :not_found}

  def get_turn(%Scope{} = scope, id) when is_integer(id) do
    Turn
    |> where([turn], turn.tenant_id == ^scope.tenant_id and turn.id == ^id)
    |> preload([:session, :user_message, :assistant_message])
    |> Repo.one()
  end

  def get_turn(%Scope{}, _id), do: nil

  def get_turn_by_public_id(%Scope{} = scope, %Session{} = session, public_id)
      when is_binary(public_id) do
    Turn
    |> where(
      [turn],
      turn.tenant_id == ^scope.tenant_id and turn.chat_session_id == ^session.id and
        turn.public_id == ^public_id
    )
    |> preload([:session, :user_message, :assistant_message])
    |> Repo.one()
  end

  def get_turn_by_public_id(%Scope{}, %Session{}, _public_id), do: nil

  def list_recent_turns(%Scope{} = scope, %Session{} = session, opts \\ []) do
    with :ok <- ensure_session_tenant(scope, session) do
      Turn
      |> where([turn], turn.tenant_id == ^scope.tenant_id)
      |> where([turn], turn.chat_session_id == ^session.id)
      |> order_by([turn], desc: turn.inserted_at, desc: turn.id)
      |> limit(^Keyword.get(opts, :limit, 12))
      |> preload([:user_message, :assistant_message])
      |> Repo.all()
    end
  end

  def list_workflow_steps(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_tenant(scope, turn) do
      WorkflowStep
      |> where([step], step.tenant_id == ^scope.tenant_id and step.chat_turn_id == ^turn.id)
      |> order_by([step], asc: step.step_index, asc: step.id)
      |> Repo.all()
    end
  end

  def stream_widget_turn(%Turn{} = turn) do
    TurnEvents.stream(turn, &turn_initial_events/1)
  end

  def run_widget_turn(%Scope{} = scope, %Turn{} = turn, attrs_override \\ []) do
    with {:ok, %Turn{} = turn} <- mark_turn_running(scope, turn),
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
                 mark_turn_completed(scope, turn, result.assistant_message,
                   runtime_warnings: result.runtime_warnings
                 ) do
            TurnEvents.broadcast(turn, completed_turn_event(turn, result.assistant_message))
            {:ok, turn}
          end

        {:error, %{reason: %LLMError{} = error}} ->
          fail_widget_turn(scope, turn, error)

        {:error, reason} ->
          fail_widget_turn(
            scope,
            turn,
            LLMError.provider_unavailable("Assistant turn failed", %{reason: inspect(reason)})
          )
      end
    else
      {:skip, %Turn{} = turn} ->
        {:ok, turn}

      {:error, %LLMError{} = error} ->
        fail_widget_turn(scope, turn, error)

      {:error, reason} ->
        fail_widget_turn(
          scope,
          turn,
          LLMError.provider_unavailable("Assistant turn failed", %{reason: inspect(reason)})
        )
    end
  end

  def list_recent_messages(%Scope{} = scope, %Session{} = session, opts \\ []) do
    with :ok <- ensure_session_tenant(scope, session) do
      base_query =
        Message
        |> where([message], message.tenant_id == ^scope.tenant_id)
        |> where([message], message.chat_session_id == ^session.id)

      case Keyword.get(opts, :limit) do
        limit when is_integer(limit) and limit > 0 ->
          base_query
          |> order_by([message], desc: message.sequence)
          |> limit(^limit)
          |> Repo.all()
          |> Enum.reverse()

        _other ->
          base_query
          |> order_by([message], asc: message.sequence)
          |> Repo.all()
      end
    end
  end

  def get_current_summary(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      SessionSummary
      |> where([summary], summary.tenant_id == ^scope.tenant_id)
      |> where([summary], summary.chat_session_id == ^session.id)
      |> where([summary], summary.status == "current")
      |> order_by([summary], desc: summary.inserted_at)
      |> limit(1)
      |> Repo.one()
    end
  end

  def list_session_summaries(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      SessionSummary
      |> where([summary], summary.tenant_id == ^scope.tenant_id)
      |> where([summary], summary.chat_session_id == ^session.id)
      |> order_by([summary], desc: summary.inserted_at)
      |> Repo.all()
    end
  end

  def get_session_memory(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      Repo.get_by(SessionMemory, tenant_id: scope.tenant_id, chat_session_id: session.id)
    end
  end

  def get_or_create_session_memory(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      case get_session_memory(scope, session) do
        %SessionMemory{} = memory ->
          {:ok, memory}

        nil ->
          %SessionMemory{}
          |> SessionMemory.create_changeset(
            Memory.empty_attrs()
            |> Map.put(:tenant_id, scope.tenant_id)
            |> Map.put(:chat_session_id, session.id)
          )
          |> Repo.insert()
          |> case do
            {:ok, memory} ->
              {:ok, memory}

            {:error, changeset} ->
              if Keyword.has_key?(changeset.errors, :chat_session_id) do
                {:ok,
                 Repo.get_by!(SessionMemory,
                   tenant_id: scope.tenant_id,
                   chat_session_id: session.id
                 )}
              else
                {:error, changeset}
              end
          end
      end
    end
  end

  def update_session_memory(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Message{} = assistant_message,
        opts \\ []
      ) do
    with {:ok, memory} <- get_or_create_session_memory(scope, session) do
      attrs = Memory.update_attrs(memory, user_message, assistant_message, opts)

      memory
      |> SessionMemory.update_changeset(attrs)
      |> Repo.update()
    end
  end

  def repair_session_memory(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session),
         {:ok, memory} <- get_or_create_session_memory(scope, session),
         messages when is_list(messages) <- list_recent_messages(scope, session) do
      traces =
        RetrievalTrace
        |> where([trace], trace.tenant_id == ^scope.tenant_id)
        |> where([trace], trace.chat_session_id == ^session.id)
        |> order_by([trace], asc: trace.inserted_at, asc: trace.id)
        |> Repo.all()

      attrs = Memory.rebuild_attrs(messages, traces)

      memory
      |> SessionMemory.update_changeset(attrs)
      |> Repo.update()
    end
  end

  def compact_session(%Scope{} = scope, %Session{} = session, opts \\ []) do
    with :ok <- ensure_session_tenant(scope, session),
         messages when is_list(messages) <- list_recent_messages(scope, session) do
      policy = compaction_policy(opts)
      current_summary = get_current_summary(scope, session)

      with {:ok, compact_request} <-
             SummaryPromptBuilder.build(scope, session, messages,
               policy: policy,
               current_summary: current_summary
             ),
           {:ok, result} <-
             generate_compact_summary(scope, session, messages, compact_request, policy, opts) do
        case validate_compact_result(result, policy, opts) do
          {:ok, summary_text_redacted, structured_summary} ->
            persist_session_summary(
              scope,
              session,
              compact_request,
              result,
              summary_text_redacted,
              structured_summary,
              opts
            )

          {:error, reason} ->
            error =
              LLMError.invalid_response("Compaction summary did not match the contract", %{
                "failure_category" => "invalid_compaction_summary",
                "reason" => inspect(reason)
              })

            maybe_mark_compaction_attempt_failed(scope, result, error)

            maybe_fallback_to_local_compaction(
              scope,
              session,
              compact_request,
              policy,
              opts,
              error
            )
        end
      end
    end
  end

  defp maybe_fallback_to_local_compaction(
         %Scope{} = scope,
         %Session{} = session,
         compact_request,
         policy,
         opts,
         %LLMError{} = error
       ) do
    if Keyword.get(opts, :allow_local_fallback, true) do
      with {:ok, result} <-
             LocalCompactor.compact(compact_request.source_messages,
               policy: policy,
               source_messages: compact_request.source_messages
             ) do
        result =
          put_in(
            result.metadata["fallback_reason"],
            "#{error.type}: #{error.message}"
          )

        case validate_compact_result(result, policy, opts) do
          {:ok, summary_text_redacted, structured_summary} ->
            persist_session_summary(
              scope,
              session,
              compact_request,
              result,
              summary_text_redacted,
              structured_summary,
              opts
            )

          {:error, _reason} ->
            {:error, error}
        end
      else
        {:error, _reason} -> {:error, error}
      end
    else
      {:error, error}
    end
  end

  defp do_start_session(%Scope{} = scope, attrs, attempts) when attempts > 0 do
    now = utc_now()

    %Session{tenant_id: scope.tenant_id}
    |> Session.create_changeset(%{
      origin: fetch_attr(attrs, :origin),
      anonymous_ref: fetch_attr(attrs, :anonymous_ref),
      metadata: safe_metadata(fetch_attr(attrs, :metadata, %{})),
      last_seen_at: now,
      expires_at: session_expires_at(now)
    })
    |> Repo.insert()
    |> case do
      {:ok, session} ->
        {:ok, session}

      {:error, changeset} = error ->
        if public_id_collision?(changeset) and attempts > 1 do
          do_start_session(scope, attrs, attempts - 1)
        else
          error
        end
    end
  end

  defp do_start_session(_scope, _attrs, 0), do: {:error, :public_id_collision}

  defp touch_session(%Session{} = session, attrs) do
    with {:ok, session} <- ensure_session_active(session) do
      now = utc_now()

      session
      |> Session.touch_changeset(%{
        status: "active",
        last_seen_at: now,
        expires_at: fetch_attr(attrs, :expires_at, session_expires_at(now))
      })
      |> Repo.update()
    end
  end

  defp do_append_message(%Scope{} = scope, %Session{} = session, role, content, attrs) do
    Repo.transaction(fn ->
      session = Repo.get!(Session, session.id)

      case ensure_session_active(session) do
        {:ok, session} ->
          sequence = next_sequence(session)
          {content_redacted, redaction_metadata} = Redactor.redact(content)
          now = utc_now()

          message_attrs = %{
            tenant_id: scope.tenant_id,
            chat_session_id: session.id,
            role: role,
            sequence: sequence,
            content_redacted: content_redacted,
            content_hash: :crypto.hash(:sha256, content_redacted),
            redaction_metadata: redaction_metadata,
            metadata: safe_message_metadata(role, fetch_attr(attrs, :metadata, %{})),
            retention_until: retention_until(now)
          }

          with {:ok, message} <-
                 %Message{}
                 |> Message.create_changeset(message_attrs)
                 |> Repo.insert(),
               {:ok, session} <-
                 session
                 |> Session.touch_changeset(%{
                   status: "active",
                   last_seen_at: now,
                   expires_at: session_expires_at(now)
                 })
                 |> Repo.update() do
            %{session: session, message: message}
          else
            {:error, error} -> Repo.rollback(error)
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, result} ->
        _ignored = Usage.record_message(scope, result.message)
        {:ok, result}

      {:error, error} ->
        {:error, error}
    end
  end

  defp create_or_get_widget_turn(
         %Scope{} = scope,
         %Session{} = session,
         content,
         client_turn_id,
         attrs
       ) do
    Repo.transaction(fn ->
      session =
        Session
        |> where([candidate], candidate.id == ^session.id)
        |> lock("FOR UPDATE")
        |> Repo.one!()

      with {:ok, session} <- ensure_session_active(session) do
        case Repo.get_by(Turn,
               tenant_id: scope.tenant_id,
               chat_session_id: session.id,
               client_turn_id: client_turn_id
             ) do
          %Turn{} = turn ->
            {:existing, preload_turn(turn)}

          nil ->
            now = utc_now()
            {content_redacted, redaction_metadata} = Redactor.redact(content)

            message_attrs =
              widget_user_message_attrs(
                scope,
                session,
                next_sequence(session),
                content_redacted,
                redaction_metadata,
                now,
                attrs
              )

            with {:ok, user_message} <-
                   %Message{}
                   |> Message.create_changeset(message_attrs)
                   |> Repo.insert(),
                 {:ok, turn} <-
                   %Turn{}
                   |> Turn.create_changeset(%{
                     tenant_id: scope.tenant_id,
                     chat_session_id: session.id,
                     user_message_id: user_message.id,
                     client_turn_id: client_turn_id,
                     metadata: safe_turn_metadata(fetch_attr(attrs, :metadata, %{}))
                   })
                   |> Repo.insert(),
                 {:ok, session} <-
                   session
                   |> Session.touch_changeset(%{
                     status: "active",
                     last_seen_at: now,
                     expires_at: session_expires_at(now)
                   })
                   |> Repo.update() do
              {:created, preload_turn(turn), session, user_message}
            else
              {:error, reason} -> Repo.rollback(reason)
            end
        end
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {:existing, turn}} ->
        {:ok, %{turn: turn, created?: false}}

      {:ok, {:created, turn, _session, user_message}} ->
        _ignored = Usage.record_message(scope, user_message)

        if fetch_attr(attrs, :enqueue?, true) == false do
          {:ok, %{turn: turn, created?: true}}
        else
          with {:ok, _job} <- TurnWorker.enqueue(scope.tenant_id, turn.id) do
            {:ok, %{turn: turn, created?: true}}
          end
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp widget_user_message_attrs(
         %Scope{} = scope,
         %Session{} = session,
         sequence,
         content_redacted,
         redaction_metadata,
         now,
         attrs
       ) do
    %{
      tenant_id: scope.tenant_id,
      chat_session_id: session.id,
      role: "user",
      sequence: sequence,
      content_redacted: content_redacted,
      content_hash: :crypto.hash(:sha256, content_redacted),
      redaction_metadata: redaction_metadata,
      metadata: safe_message_metadata("user", fetch_attr(attrs, :metadata, %{})),
      retention_until: retention_until(now)
    }
  end

  defp requeue_failed_turn(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_tenant(scope, turn),
         %Turn{} = turn <- preload_turn(turn),
         true <- turn.status == "failed" do
      turn
      |> Turn.update_changeset(%{
        status: "queued",
        public_status: "searching",
        retry_count: turn.retry_count + 1,
        error_type: nil,
        error_message: nil,
        started_at: nil,
        completed_at: nil,
        metadata: clear_turn_failure_metadata(turn.metadata || %{})
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload_turn(turn)}
        error -> error
      end
    else
      false -> {:error, :turn_not_retryable}
      {:error, _reason} = error -> error
    end
  end

  defp mark_turn_running(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_turn_tenant(scope, turn),
         %Turn{} = turn <- preload_turn(turn),
         true <- turn.status in ["queued", "failed"] do
      turn
      |> Turn.update_changeset(%{
        status: "running",
        public_status: "searching",
        started_at: utc_now(),
        completed_at: nil,
        error_type: nil,
        error_message: nil,
        metadata: clear_turn_failure_metadata(turn.metadata || %{})
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload_turn(turn)}
        error -> error
      end
    else
      false -> {:skip, preload_turn(turn)}
      {:error, _reason} = error -> error
    end
  end

  defp publish_turn_started(%Scope{} = scope, %Turn{} = turn) do
    turn =
      case update_turn_public_status(scope, turn, "thinking") do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    TurnEvents.broadcast(turn, TurnEvents.started_event())
    turn
  end

  defp publish_turn_tool_progress(%Scope{} = scope, %Turn{} = turn) do
    turn =
      case update_turn_public_status(scope, turn, "tool_running") do
        {:ok, updated_turn} -> updated_turn
        {:error, _reason} -> turn
      end

    TurnEvents.broadcast(turn, TurnEvents.tool_event())
    turn
  end

  defp update_turn_public_status(%Scope{} = scope, %Turn{} = turn, public_status) do
    with :ok <- ensure_turn_tenant(scope, turn) do
      turn
      |> Turn.update_changeset(%{public_status: public_status})
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload_turn(turn)}
        error -> error
      end
    end
  end

  defp mark_turn_completed(
         %Scope{} = scope,
         %Turn{} = turn,
         %Message{} = assistant_message,
         opts
       ) do
    with :ok <- ensure_turn_tenant(scope, turn) do
      turn
      |> Turn.update_changeset(%{
        assistant_message_id: assistant_message.id,
        status: "completed",
        public_status: "completed",
        completed_at: utc_now(),
        error_type: nil,
        error_message: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_turn_failure_metadata()
          |> put_runtime_warnings(Keyword.get(opts, :runtime_warnings, []))
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload_turn(turn)}
        error -> error
      end
    end
  end

  defp fail_widget_turn(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with :ok <- ensure_turn_tenant(scope, turn),
         {:ok, turn} <-
           turn
           |> Turn.update_changeset(%{
             status: "failed",
             public_status: "failed",
             completed_at: utc_now(),
             error_type: Atom.to_string(error.type),
             error_message: LLMError.sanitize_message(error.message),
             metadata: put_turn_failure_metadata(turn.metadata || %{}, error)
           })
           |> Repo.update() do
      turn = preload_turn(turn)
      TurnEvents.broadcast(turn, TurnEvents.failed_event(turn))
      {:error, %{turn: turn, reason: error}}
    end
  end

  defp widget_turn_attrs(%Scope{} = scope, %Turn{} = turn) do
    with {:ok, attrs} <- Widget.chat_response_attrs(scope) do
      attrs =
        attrs
        |> Keyword.put(:turn, turn)
        |> Keyword.update(:llm_opts, [max_attempts: 1], fn llm_opts ->
          llm_opts
          |> Keyword.put(:max_attempts, 1)
          |> Keyword.put(:on_tool_progress, fn -> publish_turn_tool_progress(scope, turn) end)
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

  defp put_turn_failure_metadata(metadata, %LLMError{} = error) do
    metadata
    |> clear_turn_failure_metadata()
    |> Map.put("failure_category", LLMError.failure_category(error))
    |> maybe_put_turn_metadata("provider_retry", public_provider_retry_metadata(error))
  end

  defp maybe_put_turn_metadata(metadata, _key, value) when value in [nil, "", []], do: metadata

  defp maybe_put_turn_metadata(metadata, _key, value) when is_map(value) and map_size(value) == 0,
    do: metadata

  defp maybe_put_turn_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp clear_turn_failure_metadata(metadata) when is_map(metadata) do
    Map.drop(metadata, ["failure_category", "provider_retry"])
  end

  defp public_provider_retry_metadata(%LLMError{metadata: metadata}) when is_map(metadata) do
    metadata
    |> Map.get("provider_retry", %{})
    |> case do
      retry when is_map(retry) ->
        retry
        |> Map.take(["cooldown_ms", "retry_after_ms", "source"])
        |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
        |> Map.new()

      _other ->
        %{}
    end
  end

  defp public_provider_retry_metadata(_error), do: %{}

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

  defp preload_turn(%Turn{} = turn),
    do: Repo.preload(turn, [:session, :user_message, :assistant_message])

  defp safe_turn_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "locale",
      "external_visitor_id",
      "assistant_evaluation",
      "evaluation_case_id",
      "evaluation_kind",
      "evaluation_runner",
      "daily_attempt_limit",
      "prompt_budget_mode"
    ])
  end

  defp safe_turn_metadata(_metadata), do: %{}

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
               prepare_compaction_context(scope, session, messages, attrs, user_message) do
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

    case LLM.prepare(request, llm_opts) do
      {:ok, route} ->
        case maybe_check_llm_budget(scope, route, llm_opts) do
          :ok ->
            max_attempts = max_attempts(llm_opts)

            do_generate_assistant_response(
              scope,
              session,
              user_message,
              route,
              llm_opts,
              max_attempts,
              1,
              grounding_context,
              retrieval_trace,
              [],
              tool_opts,
              0
            )

          {:error, %LLMError{} = error} ->
            attempt =
              create_failed_route_attempt(
                scope,
                session,
                user_message,
                route,
                grounding_context,
                retrieval_trace,
                error
              )

            {:error,
             %{
               session: session,
               user_message: user_message,
               attempts: List.wrap(attempt),
               reason: error
             }}
        end

      {:error, %LLMError{} = error} ->
        attempt =
          create_failed_configuration_attempt(
            scope,
            session,
            user_message,
            request,
            prompt,
            grounding_context,
            error
          )

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: List.wrap(attempt),
           reason: error
         }}
    end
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
    with {:ok, session, planner_messages, current_summary} <-
           prepare_planner_context(scope, session, attrs, user_message) do
      case maybe_run_deterministic_planner_phase(scope, attrs, workflow_contract, user_message) do
        {:ok, planner_state} ->
          complete_planned_workflow_from_planner(
            scope,
            session,
            user_message,
            attrs,
            grounding_context,
            retrieval_trace,
            llm_opts,
            workflow_contract,
            planner_state
          )

        :continue ->
          with {:ok, planner_prompt} <-
                 PromptBuilder.build_planner(scope, session, user_message,
                   assistant_profile: assistant_profile(scope, attrs),
                   memory: get_session_memory(scope, session),
                   prompt_budget: prompt_budget(attrs),
                   current_summary: current_summary,
                   recent_messages: planner_messages
                 ),
               {:ok, planner_state} <-
                 run_planner_phase(
                   scope,
                   session,
                   user_message,
                   planner_prompt,
                   attrs,
                   grounding_context,
                   retrieval_trace,
                   llm_opts,
                   workflow_contract
                 ) do
            complete_planned_workflow_from_planner(
              scope,
              session,
              user_message,
              attrs,
              grounding_context,
              retrieval_trace,
              llm_opts,
              workflow_contract,
              planner_state
            )
          end
      end
    else
      {:error, %{session: _session, user_message: _message} = error} -> {:error, error}
      {:error, %LLMError{} = error} -> workflow_error(session, user_message, [], error)
      {:error, reason} -> workflow_error(session, user_message, [], reason)
    end
  end

  defp complete_planned_workflow_from_planner(
         scope,
         session,
         user_message,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts,
         workflow_contract,
         planner_state
       ) do
    case maybe_complete_planner_fast_path(
           scope,
           session,
           user_message,
           attrs,
           llm_opts,
           workflow_contract,
           planner_state
         ) do
      {:ok, result} ->
        {:ok, result}

      :continue ->
        with {:ok, tool_state} <-
               maybe_run_planned_tool_phase(
                 scope,
                 session,
                 user_message,
                 attrs,
                 grounding_context,
                 retrieval_trace,
                 llm_opts,
                 workflow_contract,
                 planner_state
               ),
             answer_grounding_context <- tool_state.grounding_context || grounding_context,
             attrs <- put_attr(attrs, :tools_evidence, tool_state.tools_evidence),
             {:ok, answer_prompt} <-
               build_prompt(scope, session, answer_grounding_context, attrs, user_message) do
          run_planned_answer_phase(
            scope,
            session,
            user_message,
            answer_prompt,
            attrs,
            answer_grounding_context,
            retrieval_trace,
            llm_opts,
            workflow_contract,
            planner_state,
            tool_state
          )
        end
    end
  end

  defp prepare_planner_context(%Scope{} = scope, %Session{} = session, attrs, user_message) do
    case list_recent_messages(scope, session) do
      messages when is_list(messages) ->
        prepare_compaction_context(scope, session, messages, attrs, user_message)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp maybe_run_deterministic_planner_phase(scope, attrs, workflow_contract, user_message) do
    case deterministic_planner_decision(user_message) do
      {:ok, decision, reason} ->
        step =
          start_workflow_step(scope, attrs, "planner", %{
            "workflow_contract" => workflow_contract,
            "planner_source" => "deterministic",
            "reason" => reason
          })

        complete_workflow_step(
          scope,
          step,
          "succeeded",
          nil,
          PlannerDecision.safe_metadata(decision)
          |> Map.put("planner_source", "deterministic")
          |> Map.put("reason", reason)
        )

        {:ok, %{decision: decision, attempts: []}}

      :continue ->
        :continue
    end
  end

  defp deterministic_planner_decision(%Message{content_redacted: content}) do
    text = deterministic_planner_text(content)
    compact_text = deterministic_planner_compact_text(text)

    cond do
      compact_text in @deterministic_planner_greeting_texts ->
        %{
          "completion_mode" => "answer_now",
          "catalog_intent" => "none",
          "normalized_query" => "",
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "Hola, dime que necesitas y te ayudo.",
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        }
        |> deterministic_decision()
        |> deterministic_decision_result("deterministic_greeting")

      deterministic_missing_compatibility_detail?(text) or
          deterministic_missing_evidence_followup?(text) ->
        %{
          "completion_mode" => "needs_clarification",
          "catalog_intent" => "product_recommendation",
          "normalized_query" => String.slice(content || "", 0, 180),
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => true,
          "clarification_question" =>
            "Para confirmarlo con evidencia necesito el modelo exacto, marca y, si lo tienes, SKU o medidas del repuesto.",
          "simple_answer_text" => "",
          "ranking_strategy" => "relevance",
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        }
        |> deterministic_decision()
        |> deterministic_decision_result("deterministic_missing_compatibility_detail")

      (price_filter = deterministic_price_filter(text)) != nil and
          price_filter["currency_source"] == "ambiguous" ->
        %{
          "completion_mode" => "needs_clarification",
          "catalog_intent" => "price_filter",
          "normalized_query" => String.slice(content || "", 0, 180),
          "needs_tools" => false,
          "tool_plan" => [],
          "needs_clarification" => true,
          "clarification_question" => "Cuando dices ese monto, te refieres a USD o a bolivares?",
          "simple_answer_text" => "",
          "price_filter" => Map.delete(price_filter, "ranking_strategy"),
          "ranking_strategy" => price_filter["ranking_strategy"],
          "required_evidence" => [],
          "recommended_final_effort" => "medium"
        }
        |> deterministic_decision()
        |> deterministic_decision_result("deterministic_ambiguous_currency")

      (price_filter = deterministic_price_filter(text)) != nil ->
        normalized_query = deterministic_price_query(content, text)

        %{
          "completion_mode" => "needs_evidence",
          "catalog_intent" => "price_filter",
          "normalized_query" => normalized_query,
          "needs_tools" => true,
          "tool_plan" => [
            %{"tool" => "search_products", "query" => normalized_query, "limit" => 5}
          ],
          "needs_clarification" => false,
          "clarification_question" => "",
          "simple_answer_text" => "",
          "price_filter" => Map.delete(price_filter, "ranking_strategy"),
          "ranking_strategy" => price_filter["ranking_strategy"],
          "required_evidence" => ["product_match", "price", "currency"],
          "recommended_final_effort" => "medium"
        }
        |> deterministic_decision()
        |> deterministic_decision_result("deterministic_price_filter")

      true ->
        :continue
    end
  end

  defp deterministic_planner_decision(_message), do: :continue

  defp deterministic_decision(envelope) do
    envelope =
      Map.update(envelope, "ranking_strategy", "relevance", fn
        nil -> "relevance"
        ranking_strategy -> ranking_strategy
      end)

    PlannerDecision.from_response(%ChatbotHubVe.LLM.Response{
      content: Jason.encode!(envelope),
      provider: "planner",
      model: "deterministic_planner",
      usage: ChatbotHubVe.LLM.Usage.new(%{})
    })
  end

  defp deterministic_decision_result({:ok, decision}, reason), do: {:ok, decision, reason}
  defp deterministic_decision_result(_error, _reason), do: :continue

  defp deterministic_planner_text(content) when is_binary(content) do
    content
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^\p{L}\p{N},.\s]+/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp deterministic_planner_text(_content), do: ""

  defp deterministic_planner_compact_text(text) do
    text
    |> String.replace(~r/[^\p{L}\p{N}\s]+/u, " ")
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end

  defp deterministic_missing_compatibility_detail?(text) do
    Regex.match?(~r/\bcompatib(?:le|ilidad)\b/u, text) and
      Regex.match?(~r/\bmodelo\b/u, text) and
      Regex.match?(
        ~r/\b(?:no\s+(?:mencione|he\s+mencionado|indique|dije|te\s+di)|sin\s+modelo|falta|todavia)\b/u,
        text
      )
  end

  defp deterministic_missing_evidence_followup?(text) do
    Regex.match?(~r/\b(?:que\s+dato\s+falta|datos?\s+faltan)\b/u, text) and
      Regex.match?(~r/\b(?:confirmarlo|evidencia)\b/u, text)
  end

  defp deterministic_price_filter(text) do
    currency = deterministic_price_currency(text)

    Enum.find_value(deterministic_price_patterns(), fn {pattern, operator, ranking_strategy} ->
      case Regex.run(pattern, text) do
        [_match, amount] ->
          %{
            "operator" => operator,
            "amount" => amount,
            "currency" => currency || "",
            "currency_source" => if(currency, do: "explicit", else: "ambiguous"),
            "ranking_strategy" => ranking_strategy
          }

        _other ->
          nil
      end
    end)
  end

  defp deterministic_price_query(content, text) when is_binary(content) do
    cond do
      Regex.match?(~r/\b(opcion(?:es)?|producto(?:s)?|articulo(?:s)?|cosas?)\b/u, text) ->
        content

      true ->
        "productos #{content}"
    end
    |> String.slice(0, 180)
  end

  defp deterministic_price_query(_content, _text), do: "productos"

  defp deterministic_price_patterns do
    [
      {~r/\b(?:menos\s+de|menor(?:es)?\s+(?:a|de|que)|por\s+debajo\s+de)\s+(\d+(?:[,.]\d+)?)/u,
       "lt", "cheapest"},
      {~r/\b(?:hasta|maximo)\s+(\d+(?:[,.]\d+)?)/u, "lte", "cheapest"},
      {~r/\b(?:mas\s+de|mayor(?:es)?\s+(?:a|de|que)|por\s+encima\s+de)\s+(\d+(?:[,.]\d+)?)/u,
       "gt", "most_expensive"},
      {~r/\b(?:desde|minimo)\s+(\d+(?:[,.]\d+)?)/u, "gte", "most_expensive"}
    ]
  end

  defp deterministic_price_currency(text) do
    cond do
      Regex.match?(~r/\b(?:usd|dolar(?:es)?|dolares)\b/u, text) ->
        "USD"

      Regex.match?(~r/\b(?:ves|bsd|bsf|bolivar(?:es)?|bolivares)\b|\bbs\.?(?:\s|$)/u, text) ->
        "VES"

      true ->
        nil
    end
  end

  defp maybe_complete_planner_fast_path(
         scope,
         session,
         user_message,
         attrs,
         _llm_opts,
         workflow_contract,
         %{decision: %{completion_mode: "answer_now"} = decision} = planner_state
       ) do
    complete_planner_fast_path(
      scope,
      session,
      user_message,
      attrs,
      workflow_contract,
      planner_state,
      decision.simple_answer_text,
      "planner_simple_answer"
    )
  end

  defp maybe_complete_planner_fast_path(
         scope,
         session,
         user_message,
         attrs,
         _llm_opts,
         workflow_contract,
         %{decision: %{completion_mode: "needs_clarification"} = decision} = planner_state
       ) do
    complete_planner_fast_path(
      scope,
      session,
      user_message,
      attrs,
      workflow_contract,
      planner_state,
      decision.clarification_question,
      "planner_clarification"
    )
  end

  defp maybe_complete_planner_fast_path(
         scope,
         session,
         user_message,
         attrs,
         _llm_opts,
         workflow_contract,
         %{decision: %{completion_mode: "cannot_answer_safely"}} = planner_state
       ) do
    complete_planner_fast_path(
      scope,
      session,
      user_message,
      attrs,
      workflow_contract,
      planner_state,
      "No puedo responder eso con seguridad desde la informacion disponible. Puedo ayudarte si me das una consulta de productos, disponibilidad, precio o una duda concreta de la tienda.",
      "planner_cannot_answer_safely"
    )
  end

  defp maybe_complete_planner_fast_path(
         _scope,
         _session,
         _user_message,
         _attrs,
         _llm_opts,
         _workflow_contract,
         _planner_state
       ),
       do: :continue

  defp complete_planner_fast_path(
         scope,
         session,
         user_message,
         attrs,
         workflow_contract,
         planner_state,
         answer_text,
         answer_source
       ) do
    step =
      start_workflow_step(scope, attrs, "answer", %{
        "workflow_contract" => workflow_contract,
        "completion_mode" => planner_state.decision.completion_mode,
        "answer_source" => answer_source
      })

    with :ok <- RecommendationPresentation.validate_planner_fast_path(answer_text, answer_source),
         planner_attempt <- List.last(planner_state.attempts),
         response <- planner_fast_path_response(answer_text, planner_attempt, answer_source),
         {:ok, %{session: session, message: assistant_message}} <-
           append_assistant_message(scope, session, response.content,
             metadata: assistant_metadata(response, %{})
           ) do
      complete_workflow_step(scope, step, "succeeded", planner_attempt, %{
        "answer_source" => answer_source,
        "completion_mode" => planner_state.decision.completion_mode,
        "final_effort" => "planner_only"
      })

      runtime_warnings =
        maybe_update_session_memory(scope, session, user_message, assistant_message, nil)

      {:ok,
       %{
         session: session,
         user_message: user_message,
         assistant_message: assistant_message,
         grounding_context: nil,
         retrieval_trace: nil,
         attempt: planner_attempt,
         attempts: planner_state.attempts,
         runtime_warnings: runtime_warnings
       }}
    else
      {:error, %LLMError{} = error} ->
        fail_workflow_step(scope, step, error, List.last(planner_state.attempts))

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

        fail_workflow_step(scope, step, error, List.last(planner_state.attempts))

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
    %ChatbotHubVe.LLM.Response{
      content: answer_text,
      provider: (planner_attempt && planner_attempt.provider) || "planner",
      model: (planner_attempt && planner_attempt.model) || "planner_fast_path",
      usage: ChatbotHubVe.LLM.Usage.new(%{input_tokens: 0, output_tokens: 0}),
      metadata: %{
        "planner_fast_path" => true,
        "answer_source" => answer_source
      }
    }
  end

  defp run_planner_phase(
         scope,
         session,
         user_message,
         planner_prompt,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts,
         workflow_contract
       ) do
    step =
      start_workflow_step(scope, attrs, "planner", %{
        "workflow_contract" => workflow_contract
      })

    request =
      build_phase_request(
        scope,
        session,
        planner_prompt,
        attrs,
        grounding_context,
        "planner",
        PlannerDecision.response_format(),
        ReasoningPolicy.for(:planner)
      )

    with {:ok, response, started_attempt, failed_attempts} <-
           complete_phase_with_fallback(
             scope,
             session,
             user_message,
             request,
             llm_opts,
             grounding_context,
             retrieval_trace,
             1
           ) do
      case PlannerDecision.from_response(response) do
        {:ok, decision} ->
          {:ok, planner_attempt} =
            Attempts.mark_intermediate_succeeded(scope, started_attempt, response, %{
              "workflow_phase" => "planner"
            })

          complete_workflow_step(
            scope,
            step,
            "succeeded",
            planner_attempt,
            PlannerDecision.safe_metadata(decision)
          )

          {:ok,
           %{
             decision: decision,
             attempts: failed_attempts ++ [planner_attempt]
           }}

        {:error, %LLMError{} = error} ->
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)
          fail_workflow_step(scope, step, error, failed_attempt)

          {:error,
           %{
             session: session,
             user_message: user_message,
             attempts: failed_attempts ++ [failed_attempt],
             reason: error
           }}
      end
    else
      {:error, %{attempts: attempts, reason: %LLMError{} = error}} ->
        fail_workflow_step(scope, step, error, List.last(attempts))

        {:error,
         %{session: session, user_message: user_message, attempts: attempts, reason: error}}
    end
  end

  defp maybe_run_planned_tool_phase(
         scope,
         session,
         user_message,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts,
         workflow_contract,
         planner_state
       ) do
    decision = planner_state.decision

    if Workflow.tool_phase?(workflow_contract) and decision.needs_tools do
      run_planned_tool_phase(
        scope,
        session,
        user_message,
        attrs,
        grounding_context,
        retrieval_trace,
        llm_opts,
        workflow_contract,
        planner_state
      )
    else
      step =
        if Workflow.tool_phase?(workflow_contract) do
          start_workflow_step(scope, attrs, "tool", %{"workflow_contract" => workflow_contract})
        end

      complete_workflow_step(scope, step, "skipped", nil, %{"reason" => "planner_not_required"})

      {:ok,
       %{
         attempts: planner_state.attempts,
         tool_messages: [],
         grounding_context: grounding_context,
         tools_evidence: nil,
         tool_results: [],
         tool_names: [],
         candidate_count: length((grounding_context && grounding_context.citations) || [])
       }}
    end
  end

  defp run_planned_tool_phase(
         scope,
         session,
         user_message,
         attrs,
         grounding_context,
         _retrieval_trace,
         llm_opts,
         workflow_contract,
         planner_state
       ) do
    step = start_workflow_step(scope, attrs, "tool", %{"workflow_contract" => workflow_contract})
    _progress = maybe_notify_tool_progress(llm_opts)

    case EvidenceBuilder.build(
           scope,
           grounding_context,
           planner_state.decision,
           tool_execution_opts(scope, attrs, llm_opts)
         ) do
      {:ok, tool_result} ->
        complete_workflow_step(scope, step, "succeeded", nil, %{
          "tool_names" => tool_result.tool_names,
          "tool_result_count" => tool_result.tool_result_count,
          "failed_tool_count" => tool_result.failed_tool_count,
          "candidate_count" => tool_result.candidate_count,
          "tool_plan" => PlannerDecision.safe_metadata(planner_state.decision)["tool_plan"],
          "tool_results" => tool_result.tool_results,
          "tools_evidence" => tool_result.tools_evidence
        })

        {:ok,
         %{
           attempts: planner_state.attempts,
           tool_messages: [],
           grounding_context: tool_result.grounding_context || grounding_context,
           tools_evidence: tool_result.tools_evidence,
           tool_results: tool_result.tool_results,
           tool_names: tool_result.tool_names,
           candidate_count: tool_result.candidate_count
         }}

      {:error, %LLMError{} = error} ->
        fail_workflow_step(scope, step, error, nil)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: planner_state.attempts,
           reason: error
         }}
    end
  end

  defp run_planned_answer_phase(
         scope,
         session,
         user_message,
         final_prompt,
         attrs,
         grounding_context,
         retrieval_trace,
         llm_opts,
         workflow_contract,
         planner_state,
         tool_state
       ) do
    step =
      start_workflow_step(scope, attrs, "answer", %{"workflow_contract" => workflow_contract})

    final_prompt =
      final_prompt
      |> PromptBuilder.append_planner_state(planner_state.decision)
      |> append_prompt_messages(tool_state.tool_messages)

    reasoning =
      planner_state.decision.recommended_final_effort
      |> reasoning_for_planner_decision()

    request =
      build_phase_request(
        scope,
        session,
        final_prompt,
        attrs,
        grounding_context,
        "answer",
        RecommendationPresentation.response_format(),
        reasoning
      )

    with {:ok, response, started_attempt, failed_attempts} <-
           complete_phase_with_fallback(
             scope,
             session,
             user_message,
             request,
             Keyword.put(llm_opts, :tools_enabled, false),
             grounding_context,
             retrieval_trace,
             length(tool_state.attempts) + 1
           ),
         {:ok, result} <-
           handle_successful_llm_response(
             scope,
             session,
             user_message,
             started_attempt,
             tool_state.attempts ++ failed_attempts,
             response,
             grounding_context,
             retrieval_trace
           ) do
      complete_workflow_step(scope, step, "succeeded", result.attempt, %{
        "final_effort" => reasoning.effort,
        "evidence_status" => get_in(tool_state, [:tools_evidence, "evidence_status"]),
        "matched_count" => get_in(tool_state, [:tools_evidence, "matched_count"]),
        "filtered_count" => get_in(tool_state, [:tools_evidence, "filtered_count"]),
        "answer_source" => "final_provider"
      })

      {:ok, result}
    else
      {:error, %{attempts: attempts, reason: %LLMError{} = error} = failure} ->
        fail_workflow_step(scope, step, error, List.last(attempts))
        {:error, failure}
    end
  end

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

    if ToolLoop.enabled?(llm_opts) do
      case generate_assistant_response(
             scope,
             session,
             user_message,
             prompt,
             attrs |> Map.new() |> Map.put(:llm_opts, llm_opts),
             grounding_context,
             retrieval_trace
           ) do
        {:ok, result} ->
          response = response_from_assistant(result)
          tool_progress_events = buffered_tool_progress_events(result.attempts)

          {:ok,
           %{
             session: result.session,
             user_message: result.user_message,
             grounding_context: grounding_context,
             retrieval_trace: retrieval_trace,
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
    else
      do_generate_assistant_response_stream(
        scope,
        session,
        user_message,
        prompt,
        request,
        llm_opts,
        grounding_context,
        retrieval_trace
      )
    end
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
             [StreamEvent.started(%{"mode" => "buffered_planned_answer"})] ++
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

  defp do_generate_assistant_response_stream(
         scope,
         session,
         user_message,
         prompt,
         request,
         llm_opts,
         grounding_context,
         retrieval_trace
       ) do
    with {:ok, route} <- LLM.prepare(request, llm_opts),
         :ok <- maybe_check_llm_budget(scope, route, llm_opts) do
      {:ok, started_attempt} =
        create_started_attempt(
          scope,
          session,
          user_message,
          route,
          1,
          grounding_context,
          retrieval_trace
        )

      case stream_with_capacity(scope, route, llm_opts) do
        {:ok, provider_stream} ->
          stream =
            Stream.map(provider_stream, fn
              %StreamEvent{type: :completed, response: response} = event ->
                complete_stream_response(
                  scope,
                  session,
                  user_message,
                  started_attempt,
                  response,
                  grounding_context,
                  retrieval_trace,
                  event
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
          create_failed_route_or_configuration_attempt(
            scope,
            session,
            user_message,
            request,
            prompt,
            grounding_context,
            retrieval_trace,
            error
          )

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: List.wrap(attempt),
           reason: error
         }}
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

  defp do_generate_assistant_response(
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
         tool_round
       ) do
    {:ok, started_attempt} =
      create_started_attempt(
        scope,
        session,
        user_message,
        route,
        attempt_number,
        grounding_context,
        retrieval_trace
      )

    case complete_with_capacity(scope, route, llm_opts) do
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
            tool_round
          )
        else
          handle_successful_llm_response(
            scope,
            session,
            user_message,
            started_attempt,
            attempts,
            response,
            grounding_context,
            retrieval_trace
          )
        end

      {:error, %LLMError{} = error} ->
        if RetryPolicy.retry?(error, attempt_number, max_attempts) do
          {:ok, retrying_attempt} =
            Attempts.mark_failed(scope, started_attempt, error, "retrying")

          do_generate_assistant_response(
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
            tool_round
          )
        else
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
  end

  defp create_started_attempt(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         route,
         attempt_number,
         grounding_context,
         retrieval_trace
       ) do
    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message.id,
             provider: route.provider_name,
             model: route.model,
             attempt_number: attempt_number,
             input_hash: route.request.metadata["input_hash"],
             input_message_count: route.request.metadata["input_message_count"],
             metadata:
               %{
                 "session_public_id" => session.public_id,
                 "retrieval_trace_public_id" => trace_public_id(retrieval_trace),
                 "tool_round" => route.request.metadata["tool_round"],
                 "workflow_phase" => route.request.metadata["workflow_phase"],
                 "workflow_contract" => route.request.metadata["workflow_contract"],
                 "context_budget_mode" => route.request.metadata["prompt_budget_mode"],
                 "route_id" => route.request.metadata["route_id"]
               }
               |> Map.merge(grounding_attempt_metadata(grounding_context))
           }) do
      _ignored =
        ContextManifests.create_for_attempt(
          scope,
          attempt,
          route.request.metadata["context_manifest"]
        )

      {:ok, attempt}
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
         event
       ) do
    with {:ok, response, presentation} <-
           RecommendationPresentation.normalize_response(response, grounding_context),
         public_grounding <-
           RecommendationPresentation.public_grounding_metadata(
             grounding_context,
             presentation
           ),
         {:ok, %{session: session, message: assistant_message}} <-
           append_assistant_message(scope, session, response.content,
             metadata: assistant_metadata(response, public_grounding)
           ) do
      {:ok, attempt} =
        Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

      maybe_mark_trace_completed(scope, retrieval_trace, assistant_message, attempt)

      _runtime_warnings =
        maybe_update_session_memory(
          scope,
          session,
          user_message,
          assistant_message,
          grounding_context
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
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)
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

  defp handle_successful_llm_response(
         scope,
         session,
         user_message,
         started_attempt,
         attempts,
         response,
         grounding_context,
         retrieval_trace
       ) do
    with {:ok, response, presentation} <-
           RecommendationPresentation.normalize_response(response, grounding_context),
         public_grounding <-
           RecommendationPresentation.public_grounding_metadata(
             grounding_context,
             presentation
           ),
         {:ok, %{session: session, message: assistant_message}} <-
           append_assistant_message(scope, session, response.content,
             metadata: assistant_metadata(response, public_grounding)
           ) do
      {:ok, attempt} =
        Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

      maybe_mark_trace_completed(scope, retrieval_trace, assistant_message, attempt)

      runtime_warnings =
        maybe_update_session_memory(
          scope,
          session,
          user_message,
          assistant_message,
          grounding_context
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
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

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
         tool_round
       ) do
    cond do
      tool_round >= ToolLoop.max_rounds(llm_opts) ->
        error = LLMError.invalid_request("Maximum tool rounds exceeded")
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}

      length(response.tool_calls) != 1 ->
        error = LLMError.invalid_request("Exactly one tool call is required")
        {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

        {:error,
         %{
           session: session,
           user_message: user_message,
           attempts: attempts ++ [failed_attempt],
           reason: error
         }}

      true ->
        [raw_tool_call] = response.tool_calls

        with {:ok, tool_call} <- ToolLoop.normalize_tool_call(raw_tool_call),
             :ok <- maybe_notify_tool_progress(llm_opts),
             {:ok, tool_result} <-
               ToolExecutor.execute(scope, tool_call.name, tool_call.arguments, tool_opts),
             {:ok, follow_up_request} <-
               build_tool_follow_up_request(route.request, response, tool_call, tool_result),
             {:ok, follow_up_route} <- LLM.prepare(follow_up_request, llm_opts),
             :ok <- maybe_check_llm_budget(scope, follow_up_route, llm_opts),
             {:ok, intermediate_attempt} <-
               Attempts.mark_intermediate_succeeded(scope, started_attempt, response, %{
                 "tool_round" => tool_round + 1,
                 "tool_call_count" => 1,
                 "tool_names" => [tool_call.name]
               }) do
          do_generate_assistant_response(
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
            tool_round + 1
          )
        else
          {:error, %LLMError{} = error} ->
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
  end

  defp create_failed_configuration_attempt(
         scope,
         session,
         user_message,
         request,
         prompt,
         grounding_context,
         error
       ) do
    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message.id,
             provider: error.metadata["provider"] || "unknown",
             model: request.model || default_llm_model(),
             attempt_number: 1,
             input_hash: prompt.input_hash,
             input_message_count: prompt.input_message_count,
             metadata:
               %{"session_public_id" => session.public_id}
               |> Map.merge(grounding_attempt_metadata(grounding_context))
           }),
         {:ok, failed_attempt} <- Attempts.mark_failed(scope, attempt, error) do
      failed_attempt
    else
      _error -> nil
    end
  end

  defp create_failed_route_or_configuration_attempt(
         scope,
         session,
         user_message,
         request,
         prompt,
         grounding_context,
         retrieval_trace,
         error
       ) do
    case error.metadata["provider"] do
      provider when is_binary(provider) and provider != "unknown" ->
        nil

      _other ->
        create_failed_configuration_attempt(
          scope,
          session,
          user_message,
          request,
          prompt,
          grounding_context,
          error
        )
    end ||
      create_failed_route_attempt(
        scope,
        session,
        user_message,
        %{
          provider_name: error.metadata["provider"] || "unknown",
          model: error.metadata["model"] || request.model || default_llm_model(),
          request: request
        },
        grounding_context,
        retrieval_trace,
        error
      )
  end

  defp create_failed_route_attempt(
         scope,
         session,
         user_message,
         route,
         grounding_context,
         retrieval_trace,
         error
       ) do
    with {:ok, attempt} <-
           create_started_attempt(
             scope,
             session,
             user_message,
             route,
             1,
             grounding_context,
             retrieval_trace
           ),
         {:ok, failed_attempt} <- Attempts.mark_failed(scope, attempt, error) do
      failed_attempt
    else
      _error -> nil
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
      max_output_tokens: max_output_tokens(),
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

  defp build_tool_follow_up_request(request, response, tool_call, tool_result) do
    messages =
      request.messages ++
        [
          LLMMessage.new!(:assistant, response.content, %{tool_calls: response.tool_calls}),
          LLMMessage.new!(:tool, Jason.encode!(tool_result), %{tool_call_id: tool_call.id})
        ]

    LLMRequest.new(request.tenant_scope, %{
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

  defp grounding_attempt_metadata(nil), do: %{}

  defp grounding_attempt_metadata(%RAGContext{} = context) do
    %{
      "retrieval_mode" => context.retrieval_mode,
      "citation_count" => length(context.citations),
      "live_facts_status" => context.live_facts_status,
      "retrieval_trace_public_id" => context.trace_public_id
    }
    |> Map.merge(server_tool_attempt_metadata(context.metadata))
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp server_tool_attempt_metadata(metadata) when is_map(metadata) do
    metadata
    |> Map.take(["server_tool_names", "server_tool_result_count", "server_tool_failed_count"])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == [] end)
    |> Map.new()
  end

  defp server_tool_attempt_metadata(_metadata), do: %{}

  defp internal_grounding_metadata(nil), do: %{}

  defp internal_grounding_metadata(%RAGContext{} = context),
    do: RAGContext.grounding_metadata(context)

  defp stored_public_grounding(%Message{metadata: metadata}) when is_map(metadata),
    do: metadata["grounding"] || %{}

  defp stored_public_grounding(_message), do: %{}

  defp maybe_check_llm_budget(_scope, %{provider_name: provider}, _llm_opts)
       when provider != "openrouter",
       do: :ok

  defp maybe_check_llm_budget(%Scope{} = scope, route, llm_opts) do
    case BudgetPolicy.check(scope, route.request, openrouter_models(route, llm_opts), llm_opts) do
      :ok ->
        :ok

      {:error, %LLMError{} = error} ->
        {:error,
         %{
           error
           | metadata:
               error.metadata
               |> Map.put("provider", route.provider_name)
               |> Map.put("model", route.model)
         }}
    end
  end

  defp complete_phase_with_fallback(
         scope,
         session,
         user_message,
         request,
         llm_opts,
         grounding_context,
         retrieval_trace,
         attempt_number
       ) do
    with {:ok, candidates} <- phase_route_candidates(request, llm_opts) do
      do_complete_phase_with_fallback(
        candidates,
        scope,
        session,
        user_message,
        llm_opts,
        grounding_context,
        retrieval_trace,
        attempt_number,
        []
      )
    end
  end

  defp do_complete_phase_with_fallback(
         [{route, route_opts} | rest],
         scope,
         session,
         user_message,
         _base_llm_opts,
         grounding_context,
         retrieval_trace,
         attempt_number,
         failed_attempts
       ) do
    with :ok <- maybe_check_llm_budget(scope, route, route_opts),
         {:ok, started_attempt} <-
           create_started_attempt(
             scope,
             session,
             user_message,
             route,
             attempt_number,
             grounding_context,
             retrieval_trace
           ) do
      case complete_with_capacity(scope, route, route_opts) do
        {:ok, response} ->
          {:ok, response, started_attempt, failed_attempts}

        {:error, %LLMError{} = error} ->
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          if fallbackable_route_error?(error) and rest != [] do
            do_complete_phase_with_fallback(
              rest,
              scope,
              session,
              user_message,
              route_opts,
              grounding_context,
              retrieval_trace,
              attempt_number + 1,
              failed_attempts ++ [failed_attempt]
            )
          else
            {:error,
             %{
               session: session,
               user_message: user_message,
               attempts: failed_attempts ++ [failed_attempt],
               reason: error
             }}
          end
      end
    else
      {:error, %LLMError{} = error} ->
        if fallbackable_route_error?(error) and rest != [] do
          do_complete_phase_with_fallback(
            rest,
            scope,
            session,
            user_message,
            [],
            grounding_context,
            retrieval_trace,
            attempt_number,
            failed_attempts
          )
        else
          {:error,
           %{
             session: session,
             user_message: user_message,
             attempts: failed_attempts,
             reason: error
           }}
        end
    end
  end

  defp phase_route_candidates(request, llm_opts) do
    case Keyword.get(llm_opts, :route_ids, []) do
      route_ids when is_list(route_ids) and route_ids != [] ->
        route_ids
        |> Enum.reduce_while({:ok, []}, fn route_id, {:ok, candidates} ->
          case RouteCatalog.route_attrs(route_id,
                 daily_attempt_limit: Keyword.get(llm_opts, :live_qa_daily_attempt_limit)
               ) do
            {:ok, attrs} ->
              route_request =
                %{
                  request
                  | model: attrs.model,
                    metadata: Map.put(request.metadata, "route_id", attrs.route_id)
                }

              route_opts = merge_route_opts(llm_opts, attrs.llm_opts)

              case LLM.prepare(route_request, route_opts) do
                {:ok, route} -> {:cont, {:ok, candidates ++ [{route, route_opts}]}}
                {:error, error} -> {:halt, {:error, error}}
              end

            {:error, error} ->
              {:halt, {:error, error}}
          end
        end)

      _other ->
        case LLM.prepare(request, llm_opts) do
          {:ok, route} -> {:ok, [{route, llm_opts}]}
          {:error, error} -> {:error, error}
        end
    end
  end

  defp merge_route_opts(base_opts, route_opts) do
    base_opts
    |> Keyword.merge(route_opts)
    |> Keyword.put(:route_ids, Keyword.get(base_opts, :route_ids, []))
    |> maybe_keep_opt(base_opts, :workflow_contract)
    |> maybe_keep_opt(base_opts, :tools_enabled)
    |> maybe_keep_opt(base_opts, :max_tool_rounds)
    |> maybe_keep_opt(base_opts, :live_facts_enabled)
    |> maybe_keep_opt(base_opts, :on_tool_progress)
  end

  defp maybe_keep_opt(opts, source_opts, key) do
    case Keyword.fetch(source_opts, key) do
      {:ok, value} -> Keyword.put(opts, key, value)
      :error -> opts
    end
  end

  defp fallbackable_route_error?(%LLMError{type: type}),
    do:
      type in [
        :timeout,
        :rate_limited,
        :temporary_unavailable,
        :provider_unavailable,
        :capacity_limited
      ]

  defp fallbackable_route_error?(_error), do: false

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

  defp reasoning_for_planner_decision("medium"),
    do: ReasoningPolicy.for(:grounded_answer, effort: "medium")

  defp reasoning_for_planner_decision("high"),
    do: ReasoningPolicy.for(:grounded_answer, effort: "high")

  defp reasoning_for_planner_decision(_effort),
    do: ReasoningPolicy.for(:grounded_answer, effort: "medium")

  defp workflow_error(session, user_message, attempts, %LLMError{} = error) do
    {:error, %{session: session, user_message: user_message, attempts: attempts, reason: error}}
  end

  defp workflow_error(session, user_message, attempts, reason) do
    error =
      LLMError.provider_unavailable("Assistant workflow failed", %{
        reason: inspect(reason)
      })

    workflow_error(session, user_message, attempts, error)
  end

  defp start_workflow_step(scope, attrs, stage, metadata) do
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

  defp complete_workflow_step(_scope, nil, _status, _attempt, _metadata), do: :ok

  defp complete_workflow_step(scope, %WorkflowStep{} = step, status, attempt, metadata) do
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

  defp fail_workflow_step(scope, step, error, attempt) do
    complete_workflow_step(scope, step, "failed", attempt, %{
      "error_type" => Atom.to_string(error.type)
    })
  end

  defp workflow_step_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), workflow_step_value(value)} end)
    |> Map.new()
    |> Map.take([
      "workflow_contract",
      "answer_kind",
      "completion_mode",
      "catalog_intent",
      "needs_tool",
      "needs_tools",
      "tool_goal",
      "tool_plan",
      "tool_names",
      "tool_result_count",
      "failed_tool_count",
      "candidate_count",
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
      "matched_count",
      "filtered_count",
      "price_basis",
      "ranking_basis",
      "ambiguity_status",
      "answer_source",
      "planner_source",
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
      "model"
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

  defp max_attempts(llm_opts) do
    if BudgetPolicy.live_qa_enabled?(llm_opts) do
      1
    else
      RetryPolicy.max_attempts(llm_opts)
    end
  end

  defp complete_with_capacity(%Scope{} = scope, %{provider_name: provider} = route, llm_opts)
       when provider in ["openrouter", "cerebras"] do
    ConcurrencyLimiter.with_permit(scope, llm_opts, fn ->
      ProviderPacer.with_pacing(scope, route, llm_opts, fn ->
        LLM.complete_prepared(route, llm_opts)
      end)
    end)
  end

  defp complete_with_capacity(_scope, route, llm_opts), do: LLM.complete_prepared(route, llm_opts)

  defp stream_with_capacity(%Scope{} = scope, %{provider_name: provider} = route, llm_opts)
       when provider in ["openrouter", "cerebras"] do
    case ConcurrencyLimiter.acquire(scope, llm_opts) do
      {:ok, ref} ->
        with {:ok, pacing_metadata, wait_ms} <- ProviderPacer.reserve(scope, route, llm_opts) do
          if wait_ms > 0, do: Process.sleep(wait_ms)

          case LLM.stream_prepared(route, llm_opts) do
            {:ok, stream} ->
              stream =
                stream
                |> merge_pacing_on_terminal_event(scope, route, llm_opts, pacing_metadata)
                |> release_capacity_on_terminal_event(ref, llm_opts)

              {:ok, stream}

            {:error, error} ->
              ConcurrencyLimiter.release(ref, llm_opts)

              {:error, error}
              |> ProviderPacer.apply_rate_limit_cooldown(scope, route, llm_opts)
              |> ProviderPacer.merge_result_metadata(pacing_metadata)
          end
        else
          {:error, error} ->
            ConcurrencyLimiter.release(ref, llm_opts)
            {:error, error}
        end

      {:error, %LLMError{} = error} ->
        {:error, error}
    end
  end

  defp stream_with_capacity(_scope, route, llm_opts), do: LLM.stream_prepared(route, llm_opts)

  defp merge_pacing_on_terminal_event(stream, scope, route, llm_opts, pacing_metadata) do
    Stream.map(stream, fn
      %StreamEvent{type: :completed, response: %ChatbotHubVe.LLM.Response{} = response} = event ->
        {:ok, response} = ProviderPacer.merge_result_metadata({:ok, response}, pacing_metadata)
        %{event | response: response}

      %StreamEvent{type: :failed, error: %LLMError{} = error} = event ->
        {:error, error} =
          {:error, error}
          |> ProviderPacer.apply_rate_limit_cooldown(scope, route, llm_opts)
          |> ProviderPacer.merge_result_metadata(pacing_metadata)

        %{event | error: error}

      event ->
        event
    end)
  end

  defp release_capacity_on_terminal_event(stream, ref, llm_opts) do
    Stream.transform(
      stream,
      ref,
      fn
        %StreamEvent{type: type} = event, ref when type in [:completed, :failed] ->
          ConcurrencyLimiter.release(ref, llm_opts)
          {[event], nil}

        event, ref ->
          {[event], ref}
      end,
      fn
        nil -> :ok
        ref -> ConcurrencyLimiter.release(ref, llm_opts)
      end
    )
  end

  defp openrouter_models(route, llm_opts) do
    llm_opts[:models] ||
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:models, [route.model])
  end

  defp prepare_compaction_context(
         %Scope{} = scope,
         %Session{} = session,
         messages,
         attrs,
         user_message
       ) do
    budget = prompt_budget(attrs)
    budget_mode = prompt_budget_mode(budget, attrs)
    policy = CompactionPolicy.new(prompt_budget: budget)
    current_summary = get_current_summary(scope, session)
    decision = compaction_decision(messages, current_summary, policy, attrs)

    case decision do
      :not_needed ->
        {:ok, session, messages_for_prompt(messages, current_summary, policy), current_summary}

      :schedule ->
        case valid_compaction_summary(current_summary, messages, policy, attrs) ||
               threshold_llm_summary(scope, session, messages, policy, attrs, user_message,
                 prompt_budget_mode: budget_mode
               ) do
          %SessionSummary{} = summary ->
            {:ok, session, CompactionPolicy.latest_messages(messages, policy: policy), summary}

          nil ->
            prompt_messages = messages_for_prompt(messages, current_summary, policy)
            {:ok, session, prompt_messages, current_summary}

          {:error, %LLMError{} = error} ->
            {:error, error}
        end

      :required_before_provider_call ->
        case valid_compaction_summary(current_summary, messages, policy, attrs) ||
               required_llm_summary(scope, session, messages, policy, attrs, user_message,
                 prompt_budget_mode: budget_mode
               ) do
          %SessionSummary{} = summary ->
            {:ok, session, CompactionPolicy.latest_messages(messages, policy: policy), summary}

          {:error, %LLMError{} = error} ->
            {:error, error}
        end
    end
  end

  defp compaction_decision(messages, %SessionSummary{} = current_summary, policy, attrs) do
    if summary_provider_compatible?(current_summary, attrs) do
      CompactionPolicy.active_decision(messages, current_summary, policy: policy)
    else
      CompactionPolicy.decision(messages, policy: policy)
    end
  end

  defp compaction_decision(messages, _summary, policy, _attrs) do
    CompactionPolicy.decision(messages, policy: policy)
  end

  defp messages_for_prompt(messages, %SessionSummary{} = summary, policy) do
    CompactionPolicy.active_messages(messages, summary, policy: policy)
  end

  defp messages_for_prompt(messages, _summary, _policy), do: messages

  defp valid_compaction_summary(%SessionSummary{} = summary, messages, policy, attrs) do
    source_messages = CompactionPolicy.compactable_messages(messages, policy: policy)
    required_end_sequence = source_sequence(source_messages, :last)

    if is_integer(summary.source_end_sequence) and
         (is_nil(required_end_sequence) or summary.source_end_sequence >= required_end_sequence) and
         summary_provider_compatible?(summary, attrs) do
      summary
    end
  end

  defp valid_compaction_summary(_summary, _messages, _policy, _attrs), do: nil

  defp summary_provider_compatible?(%SessionSummary{} = summary, attrs) do
    expected_providers =
      attrs
      |> fetch_attr(:llm_opts, [])
      |> expected_llm_providers()

    expected_providers == [] or summary.provider in expected_providers
  end

  defp expected_llm_providers(llm_opts) when is_list(llm_opts) do
    route_providers =
      llm_opts
      |> Keyword.get(:route_ids, [])
      |> Enum.flat_map(fn route_id ->
        case RouteCatalog.fetch(route_id) do
          {:ok, %{provider: provider}} -> [to_string(provider)]
          {:error, _error} -> []
        end
      end)

    provider =
      case Keyword.get(llm_opts, :provider) do
        provider when provider in [nil, :fake, "fake"] -> []
        provider -> [to_string(provider)]
      end

    (route_providers ++ provider)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp expected_llm_providers(_llm_opts), do: []

  defp threshold_llm_summary(
         %Scope{} = scope,
         %Session{} = session,
         messages,
         policy,
         attrs,
         user_message,
         opts
       ) do
    if expected_llm_providers(fetch_attr(attrs, :llm_opts, [])) == [] do
      nil
    else
      required_llm_summary(scope, session, messages, policy, attrs, user_message,
        prompt_budget_mode: Keyword.get(opts, :prompt_budget_mode),
        compaction_step_reason: "threshold_before_provider_call",
        summary_reason: "scheduled"
      )
    end
  end

  defp required_llm_summary(
         %Scope{} = scope,
         %Session{} = session,
         _messages,
         policy,
         attrs,
         user_message,
         opts
       ) do
    budget_mode = Keyword.get(opts, :prompt_budget_mode)
    workflow_contract = fetch_attr(attrs, :workflow_contract)
    step_reason = Keyword.get(opts, :compaction_step_reason, "required_before_provider_call")
    summary_reason = Keyword.get(opts, :summary_reason, "forced")

    step =
      start_workflow_step(scope, attrs, "compaction", %{
        "workflow_contract" => workflow_contract,
        "reason" => step_reason,
        "prompt_budget_mode" => budget_mode
      })

    case compact_session(scope, session,
           reason: summary_reason,
           mode: :llm,
           policy: policy,
           prompt_budget_mode: budget_mode,
           llm_opts: fetch_attr(attrs, :llm_opts, []),
           user_message: user_message,
           workflow_contract: workflow_contract,
           allow_local_fallback: true
         ) do
      {:ok, %SessionSummary{} = summary} ->
        complete_workflow_step(scope, step, "succeeded", nil, %{
          "summary_id" => summary.id,
          "source_start_sequence" => summary.source_start_sequence,
          "source_end_sequence" => summary.source_end_sequence,
          "source_token_estimate" => summary.source_token_estimate,
          "summary_token_estimate" => summary.summary_token_estimate,
          "provider" => summary.provider,
          "model" => summary.model,
          "prompt_budget_mode" => budget_mode
        })

        summary

      {:error, %LLMError{} = error} ->
        public_error =
          LLMError.provider_unavailable("Assistant context compaction failed", %{
            "failure_category" => "context_compaction_failed",
            "compaction_error_type" => Atom.to_string(error.type)
          })

        fail_workflow_step(scope, step, public_error, nil)
        {:error, public_error}

      {:error, reason} ->
        public_error =
          LLMError.provider_unavailable("Assistant context compaction failed", %{
            "failure_category" => "context_compaction_failed",
            "reason" => inspect(reason)
          })

        fail_workflow_step(scope, step, public_error, nil)
        {:error, public_error}
    end
  end

  defp generate_compact_summary(
         %Scope{} = scope,
         %Session{} = session,
         messages,
         compact_request,
         policy,
         opts
       ) do
    case Keyword.get(opts, :mode, :llm) do
      :local ->
        LocalCompactor.compact(messages,
          policy: policy,
          source_messages: compact_request.source_messages
        )

      _mode ->
        complete_summary_with_llm(scope, session, compact_request, policy, opts)
    end
  end

  defp complete_summary_with_llm(
         %Scope{} = scope,
         %Session{} = session,
         compact_request,
         policy,
         opts
       ) do
    reasoning = ReasoningPolicy.for(:session_compaction)

    request =
      LLMRequest.new!(scope, %{
        session_public_id: session.public_id,
        messages: compact_request.messages,
        model: fetch_attr(opts, :model, nil),
        max_output_tokens: policy.summary_target_tokens,
        metadata: %{
          task: "session_compaction",
          input_hash: compact_request.input_hash,
          input_message_count: length(compact_request.messages),
          reasoning: reasoning,
          reasoning_effort: reasoning.effort,
          workflow_phase: "compaction",
          workflow_contract: fetch_attr(opts, :workflow_contract),
          prompt_budget_mode: fetch_attr(opts, :prompt_budget_mode),
          response_format: compact_request.response_format,
          summary_contract_version: SessionSummaryContract.version()
        }
      })

    llm_opts =
      opts
      |> fetch_attr(:llm_opts, [])
      |> Keyword.put_new(:reasoning, reasoning)

    user_message = Keyword.get(opts, :user_message)

    case complete_compaction_with_fallback(
           scope,
           session,
           user_message,
           request,
           llm_opts,
           policy,
           compact_request
         ) do
      {:ok, response, attempt, failed_attempts} ->
        {:ok,
         %{
           content: response.content,
           provider: response.provider,
           model: response.model,
           usage: response.usage,
           metadata:
             response.metadata
             |> Map.put("attempt_id", attempt && attempt.id)
             |> Map.put("failed_attempt_count", length(failed_attempts))
         }}

      {:error, %LLMError{} = error} ->
        if Keyword.get(opts, :allow_local_fallback, true) do
          with {:ok, result} <-
                 LocalCompactor.compact(compact_request.source_messages,
                   policy: policy,
                   source_messages: compact_request.source_messages
                 ) do
            {:ok,
             put_in(
               result.metadata["fallback_reason"],
               "#{error.type}: #{error.message}"
             )}
          end
        else
          {:error, error}
        end
    end
  end

  defp validate_compact_result(result, policy, opts) do
    content = redact_summary(result.content)

    if fetch_attr(opts, :mode, :llm) == :local or result.metadata["local_fallback"] == true do
      with {:ok, summary_text} <- SummaryPromptBuilder.validate_summary(content, policy: policy) do
        {:ok, summary_text, nil}
      end
    else
      SummaryPromptBuilder.validate_structured_summary(content, policy: policy)
    end
  end

  defp maybe_mark_compaction_attempt_failed(
         %Scope{} = scope,
         %{metadata: %{"attempt_id" => attempt_id}},
         %LLMError{} = error
       )
       when is_integer(attempt_id) do
    case Repo.get_by(Attempt, id: attempt_id, tenant_id: scope.tenant_id) do
      %Attempt{} = attempt -> Attempts.mark_failed(scope, attempt, error)
      nil -> :ok
    end
  end

  defp maybe_mark_compaction_attempt_failed(_scope, _result, _error), do: :ok

  defp complete_compaction_with_fallback(
         scope,
         session,
         user_message,
         request,
         llm_opts,
         policy,
         compact_request
       ) do
    with {:ok, candidates} <- phase_route_candidates(request, llm_opts) do
      do_complete_compaction_with_fallback(
        candidates,
        scope,
        session,
        user_message,
        request,
        llm_opts,
        policy,
        compact_request,
        1,
        []
      )
    end
  end

  defp do_complete_compaction_with_fallback(
         [{route, route_opts} | rest],
         scope,
         session,
         user_message,
         request,
         _base_llm_opts,
         policy,
         compact_request,
         attempt_number,
         failed_attempts
       ) do
    with :ok <- maybe_check_llm_budget(scope, route, route_opts),
         {:ok, started_attempt} <-
           create_compaction_started_attempt(
             scope,
             session,
             user_message,
             route,
             attempt_number,
             policy,
             compact_request
           ) do
      case complete_with_capacity(scope, route, route_opts) do
        {:ok, response} ->
          {:ok, attempt} =
            Attempts.mark_intermediate_succeeded(scope, started_attempt, response, %{
              "workflow_phase" => "compaction",
              "summary_contract_version" => SessionSummaryContract.version()
            })

          {:ok, response, attempt, failed_attempts}

        {:error, %LLMError{} = error} ->
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          if fallbackable_route_error?(error) and rest != [] do
            do_complete_compaction_with_fallback(
              rest,
              scope,
              session,
              user_message,
              request,
              route_opts,
              policy,
              compact_request,
              attempt_number + 1,
              failed_attempts ++ [failed_attempt]
            )
          else
            {:error, error}
          end
      end
    else
      {:error, %LLMError{} = error} ->
        if fallbackable_route_error?(error) and rest != [] do
          do_complete_compaction_with_fallback(
            rest,
            scope,
            session,
            user_message,
            request,
            [],
            policy,
            compact_request,
            attempt_number,
            failed_attempts
          )
        else
          {:error, error}
        end
    end
  end

  defp create_compaction_started_attempt(
         %Scope{} = scope,
         %Session{} = session,
         user_message,
         route,
         attempt_number,
         policy,
         compact_request
       ) do
    request = route.request

    with {:ok, attempt} <-
           Attempts.create_started(scope, %{
             chat_session_id: session.id,
             user_message_id: user_message && user_message.id,
             provider: route.provider_name,
             model: route.model,
             attempt_number: attempt_number,
             input_hash: request.metadata["input_hash"],
             input_message_count: request.metadata["input_message_count"],
             metadata: %{
               "session_public_id" => session.public_id,
               "workflow_phase" => "compaction",
               "workflow_contract" => request.metadata["workflow_contract"],
               "context_budget_mode" => request.metadata["prompt_budget_mode"],
               "route_id" => request.metadata["route_id"],
               "summary_contract_version" => SessionSummaryContract.version(),
               "summary_target_tokens" => policy.summary_target_tokens,
               "summary_max_tokens" => policy.summary_max_tokens,
               "source_message_count" => compact_request.source_message_count,
               "source_token_estimate" => compact_request.source_token_estimate,
               "source_start_sequence" => compact_request.source_start_sequence,
               "source_end_sequence" => compact_request.source_end_sequence
             }
           }) do
      _ignored =
        ContextManifests.create_for_attempt(
          scope,
          attempt,
          route.request.metadata["context_manifest"]
        )

      {:ok, attempt}
    end
  end

  defp persist_session_summary(
         %Scope{} = scope,
         %Session{} = session,
         compact_request,
         result,
         summary_text_redacted,
         structured_summary,
         opts
       ) do
    now = utc_now()
    reason = opts |> fetch_attr(:reason, "scheduled") |> normalize_summary_reason()

    Repo.transaction(fn ->
      SessionSummary
      |> where([summary], summary.tenant_id == ^scope.tenant_id)
      |> where([summary], summary.chat_session_id == ^session.id)
      |> where([summary], summary.status == "current")
      |> Repo.update_all(set: [status: "superseded", updated_at: now])

      attrs = %{
        tenant_id: scope.tenant_id,
        chat_session_id: session.id,
        status: "current",
        reason: reason,
        summary_text_redacted: summary_text_redacted,
        source_message_count: compact_request.source_message_count,
        source_token_estimate: compact_request.source_token_estimate,
        summary_token_estimate: PromptBudget.estimate_tokens(summary_text_redacted),
        source_start_sequence: compact_request.source_start_sequence,
        source_end_sequence: compact_request.source_end_sequence,
        source_started_at: compact_request.source_started_at,
        source_ended_at: compact_request.source_ended_at,
        provider: result.provider,
        model: result.model,
        metadata:
          safe_summary_metadata(result.metadata)
          |> maybe_merge_structured_summary_metadata(structured_summary)
          |> maybe_put_summary_metadata(
            "prompt_budget_mode",
            fetch_attr(opts, :prompt_budget_mode)
          )
          |> Map.put("reasoning_effort", "medium")
          |> Map.put("summary_contract_version", summary_contract_version(structured_summary))
      }

      %SessionSummary{}
      |> SessionSummary.create_changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, summary} -> summary
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp redact_summary(content) do
    content
    |> Redactor.redact()
    |> elem(0)
  end

  defp normalize_summary_reason(reason)
       when reason in ["scheduled", "forced", "manual", "repair"],
       do: reason

  defp normalize_summary_reason(_reason), do: "scheduled"

  defp safe_summary_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "deterministic",
      "local_fallback",
      "fallback_reason",
      "attempt_id",
      "failed_attempt_count"
    ])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_summary_metadata(_metadata), do: %{}

  defp maybe_merge_structured_summary_metadata(metadata, structured_summary)
       when is_map(structured_summary) do
    Map.merge(metadata, SessionSummaryContract.metadata(structured_summary))
  end

  defp maybe_merge_structured_summary_metadata(metadata, _structured_summary), do: metadata

  defp summary_contract_version(%{}), do: SessionSummaryContract.version()
  defp summary_contract_version(_structured_summary), do: "legacy_text_v1"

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

  defp compaction_policy(opts) do
    case Keyword.get(opts, :policy) do
      %CompactionPolicy{} = policy ->
        policy

      _other ->
        opts
        |> Keyword.put_new(:prompt_budget, prompt_budget_from_opts(opts))
        |> CompactionPolicy.new()
    end
  end

  defp prompt_budget_from_opts(opts) do
    case Keyword.get(opts, :prompt_budget) do
      %PromptBudget{} = budget -> budget
      opts when is_list(opts) -> PromptBudget.new(opts)
      _other -> PromptBudget.new(mode: Keyword.get(opts, :prompt_budget_mode) || "8k")
    end
  end

  defp prompt_budget_mode(%PromptBudget{metadata: metadata}, attrs) do
    metadata[:budget_mode] || metadata["budget_mode"] || fetch_attr(attrs, :prompt_budget_mode) ||
      "8k"
  end

  defp maybe_put_summary_metadata(metadata, _key, nil), do: metadata
  defp maybe_put_summary_metadata(metadata, _key, ""), do: metadata
  defp maybe_put_summary_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp maybe_update_session_memory(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         %Message{} = assistant_message,
         grounding_context
       ) do
    case update_session_memory(scope, session, user_message, assistant_message,
           grounding_context: grounding_context
         ) do
      {:ok, _memory} -> []
      {:error, reason} -> [runtime_warning("session_memory_update", reason)]
    end
  rescue
    exception -> [runtime_warning("session_memory_update", exception)]
  catch
    kind, reason -> [runtime_warning("session_memory_update", {kind, reason})]
  end

  defp put_runtime_warnings(metadata, []), do: metadata

  defp put_runtime_warnings(metadata, warnings) when is_map(metadata) and is_list(warnings) do
    Map.put(metadata, "runtime_warnings", warnings)
  end

  defp runtime_warning(stage, %Ecto.Changeset{} = changeset) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => "changeset_error",
      "message" =>
        changeset.errors
        |> Enum.map_join(", ", fn {field, {message, _opts}} -> "#{field} #{message}" end)
        |> LLMError.sanitize_message()
    }
  end

  defp runtime_warning(stage, %{__exception__: true} = exception) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => exception |> Map.fetch!(:__struct__) |> inspect(),
      "message" => exception |> Exception.message() |> LLMError.sanitize_message()
    }
  end

  defp runtime_warning(stage, reason) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => "runtime_error",
      "message" => reason |> inspect() |> LLMError.sanitize_message()
    }
  end

  defp chat_reasoning_policy(%RAGContext{citations: citations}) when length(citations) > 1 do
    ReasoningPolicy.for(:product_comparison)
  end

  defp chat_reasoning_policy(%RAGContext{}), do: ReasoningPolicy.for(:grounded_answer)
  defp chat_reasoning_policy(_grounding_context), do: ReasoningPolicy.for(:simple_chat)

  defp source_sequence([], _position), do: nil
  defp source_sequence(messages, :last), do: messages |> List.last() |> message_sequence()

  defp message_sequence(%Message{sequence: sequence}), do: sequence
  defp message_sequence(_message), do: nil

  defp trace_public_id(%RetrievalTrace{} = trace), do: trace.public_id
  defp trace_public_id(_trace), do: nil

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
    case Keyword.get(llm_opts, :on_tool_progress) do
      fun when is_function(fun, 0) ->
        _ignored = fun.()
        :ok

      _other ->
        :ok
    end
  end

  defp next_sequence(%Session{} = session) do
    max_sequence =
      Message
      |> where([message], message.chat_session_id == ^session.id)
      |> select([message], max(message.sequence))
      |> Repo.one()

    (max_sequence || 0) + 1
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_turn_tenant(%Scope{} = scope, %Turn{} = turn) do
    if turn.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp ensure_session_origin(%Session{origin: session_origin}, request_origin) do
    if session_origin == request_origin, do: :ok, else: {:error, :not_found}
  end

  defp ensure_session_active(%Session{status: "active"} = session) do
    if DateTime.compare(session.expires_at, utc_now()) == :gt do
      {:ok, session}
    else
      {:error, :session_expired}
    end
  end

  defp ensure_session_active(%Session{status: "closed"}), do: {:error, :session_closed}
  defp ensure_session_active(%Session{}), do: {:error, :session_expired}

  defp validate_client_turn_id(value) when is_binary(value) do
    value = String.trim(value)

    cond do
      byte_size(value) < 8 -> {:error, :client_turn_id_required}
      byte_size(value) > 160 -> {:error, :invalid_client_turn_id}
      not Regex.match?(@client_turn_id_pattern, value) -> {:error, :invalid_client_turn_id}
      true -> {:ok, value}
    end
  end

  defp validate_client_turn_id(_value), do: {:error, :client_turn_id_required}

  defp validate_user_message(content) when is_binary(content) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:error, :message_required}

      String.length(content) > max_user_message_characters() ->
        {:error, :message_too_long}

      true ->
        {:ok, content}
    end
  end

  defp validate_user_message(_content), do: {:error, :message_required}

  defp validate_assistant_message(content) when is_binary(content) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:error, :assistant_message_required}

      String.length(content) > max_assistant_message_characters() ->
        {:error, :assistant_message_too_long}

      true ->
        {:ok, content}
    end
  end

  defp validate_assistant_message(_content), do: {:error, :assistant_message_required}

  defp normalize_assistant_output(content) when is_binary(content) do
    content
    |> String.replace(~r/\*\*(.*?)\*\*/s, "\\1")
    |> String.replace(~r/__(.*?)__/s, "\\1")
    |> String.replace(~r/`([^`]*)`/s, "\\1")
    |> String.replace(~r/^\s{0,3}[#]{1,6}\s+/m, "")
    |> String.replace(~r/\[P\d+\]\s*/i, "")
  end

  defp normalize_assistant_output(content), do: content

  defp safe_message_metadata("assistant", metadata), do: safe_assistant_metadata(metadata)
  defp safe_message_metadata(_role, metadata), do: safe_metadata(metadata)

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "locale",
      "external_visitor_id",
      "assistant_evaluation",
      "evaluation_case_id",
      "evaluation_kind",
      "evaluation_runner",
      "daily_attempt_limit",
      "prompt_budget_mode"
    ])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_assistant_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take([
      "provider",
      "model",
      "input_tokens",
      "output_tokens",
      "estimated_cost_micros",
      "grounding"
    ])
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
  end

  defp safe_assistant_metadata(_metadata), do: %{}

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

  defp public_id_collision?(changeset), do: Keyword.has_key?(changeset.errors, :public_id)

  defp session_expires_at(now), do: DateTime.add(now, recent_message_retention_days(), :day)
  defp retention_until(now), do: DateTime.add(now, recent_message_retention_days(), :day)

  defp recent_message_retention_days do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:recent_message_retention_days, 7)
  end

  defp max_user_message_characters do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:max_user_message_characters, 1_500)
  end

  defp max_assistant_message_characters do
    :chatbot_hub_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:max_assistant_message_characters, 1_200)
  end

  defp max_output_tokens do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:max_output_tokens, 240)
  end

  defp default_llm_model do
    :chatbot_hub_ve
    |> Application.get_env(:llm, [])
    |> Keyword.get(:default_model, "unknown")
  end

  defp utc_now, do: DateTime.utc_now(:second)
end
