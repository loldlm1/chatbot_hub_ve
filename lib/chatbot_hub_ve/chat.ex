defmodule ChatbotHubVe.Chat do
  import Ecto.Query

  alias ChatbotHubVe.Chat.PromptBuilder
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.LLM
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.BudgetPolicy
  alias ChatbotHubVe.LLM.ConcurrencyLimiter
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.LLM.Request, as: LLMRequest
  alias ChatbotHubVe.LLM.RetryPolicy
  alias ChatbotHubVe.LLM.StreamEvent
  alias ChatbotHubVe.RAG
  alias ChatbotHubVe.RAG.Context, as: RAGContext
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.RAG.Traces
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  @session_collision_attempts 3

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
         {:ok, content} <- validate_assistant_message(content) do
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
           ),
         {:ok, grounding_context, retrieval_trace} <-
           build_grounding_context(scope, session, user_message, attrs),
         {:ok, prompt} <- build_prompt(scope, session, grounding_context) do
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

  def respond_to_user_message_stream(%Scope{} = scope, session_or_public_id, content, attrs \\ []) do
    with {:ok, %{session: session, message: user_message}} <-
           append_user_message(scope, session_or_public_id, content,
             metadata: fetch_attr(attrs, :metadata, %{})
           ),
         {:ok, grounding_context, retrieval_trace} <-
           build_grounding_context(scope, session, user_message, attrs),
         {:ok, prompt} <- build_prompt(scope, session, grounding_context) do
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

  def list_recent_messages(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      Message
      |> where([message], message.tenant_id == ^scope.tenant_id)
      |> where([message], message.chat_session_id == ^session.id)
      |> order_by([message], asc: message.sequence)
      |> Repo.all()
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
      {:ok, result} -> {:ok, result}
      {:error, error} -> {:error, error}
    end
  end

  defp build_prompt(%Scope{} = scope, %Session{} = session, grounding_context) do
    case list_recent_messages(scope, session) do
      messages when is_list(messages) ->
        {:ok, session} = maybe_compact_session(scope, session, messages)

        PromptBuilder.build(scope, session, messages,
          grounding_context: grounding_context,
          prompt_budget: PromptBudget.new()
        )

      {:error, reason} ->
        {:error, reason}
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
    llm_opts = fetch_attr(attrs, :llm_opts, [])
    request = build_llm_request(scope, session, prompt, attrs, grounding_context)

    case LLM.prepare(request, llm_opts) do
      {:ok, route} ->
        case maybe_check_llm_budget(scope, route, llm_opts) do
          :ok ->
            max_attempts = RetryPolicy.max_attempts(llm_opts)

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
              []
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

  defp generate_assistant_response_stream(
         %Scope{} = scope,
         %Session{} = session,
         %Message{} = user_message,
         prompt,
         attrs,
         grounding_context,
         retrieval_trace
       ) do
    llm_opts = fetch_attr(attrs, :llm_opts, [])
    request = build_llm_request(scope, session, prompt, attrs, grounding_context)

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
         attempts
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
            attempts ++ [retrying_attempt]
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
          "retrieval_trace_public_id" => trace_public_id(retrieval_trace)
        }
        |> Map.merge(grounding_attempt_metadata(grounding_context))
    })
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
    case append_assistant_message(scope, session, response.content,
           metadata: assistant_metadata(response, grounding_context)
         ) do
      {:ok, %{session: session, message: assistant_message}} ->
        {:ok, attempt} =
          Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

        maybe_mark_trace_completed(scope, retrieval_trace, assistant_message, attempt)

        StreamEvent.completed(response, %{
          "session" => session,
          "user_message" => user_message,
          "assistant_message" => assistant_message,
          "attempt" => attempt,
          "grounding" => grounding_metadata(grounding_context)
        })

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
    case append_assistant_message(scope, session, response.content,
           metadata: assistant_metadata(response, grounding_context)
         ) do
      {:ok, %{session: session, message: assistant_message}} ->
        {:ok, attempt} =
          Attempts.mark_succeeded(scope, started_attempt, response, assistant_message)

        maybe_mark_trace_completed(scope, retrieval_trace, assistant_message, attempt)

        {:ok,
         %{
           session: session,
           user_message: user_message,
           assistant_message: assistant_message,
           grounding_context: grounding_context,
           retrieval_trace: retrieval_trace,
           attempt: attempt,
           attempts: attempts ++ [attempt]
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
    LLMRequest.new!(scope, %{
      session_public_id: session.public_id,
      messages: prompt.messages,
      model: fetch_attr(attrs, :model, nil),
      max_output_tokens: max_output_tokens(),
      metadata: %{
        input_hash: prompt.input_hash,
        input_message_count: prompt.input_message_count,
        grounding: grounding_metadata(grounding_context)
      }
    })
  end

  defp assistant_metadata(response, grounding_context) do
    %{
      provider: response.provider,
      model: response.model,
      input_tokens: response.usage.input_tokens,
      output_tokens: response.usage.output_tokens,
      estimated_cost_micros: response.usage.estimated_cost_micros,
      grounding: grounding_metadata(grounding_context)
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
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp grounding_metadata(nil), do: %{}
  defp grounding_metadata(%RAGContext{} = context), do: RAGContext.grounding_metadata(context)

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

  defp complete_with_capacity(%Scope{} = scope, %{provider_name: "openrouter"} = route, llm_opts) do
    ConcurrencyLimiter.with_permit(scope, llm_opts, fn ->
      LLM.complete_prepared(route, llm_opts)
    end)
  end

  defp complete_with_capacity(_scope, route, llm_opts), do: LLM.complete_prepared(route, llm_opts)

  defp stream_with_capacity(%Scope{} = scope, %{provider_name: "openrouter"} = route, llm_opts) do
    case ConcurrencyLimiter.acquire(scope, llm_opts) do
      {:ok, ref} ->
        case LLM.stream_prepared(route, llm_opts) do
          {:ok, stream} ->
            {:ok, release_capacity_on_terminal_event(stream, ref, llm_opts)}

          {:error, error} ->
            ConcurrencyLimiter.release(ref, llm_opts)
            {:error, error}
        end

      {:error, %LLMError{} = error} ->
        {:error, error}
    end
  end

  defp stream_with_capacity(_scope, route, llm_opts), do: LLM.stream_prepared(route, llm_opts)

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

  defp maybe_compact_session(%Scope{} = scope, %Session{} = session, messages) do
    budget = PromptBudget.new()

    if PromptBudget.compact_session?(messages) do
      compact_summary = compact_summary(messages, budget)

      metadata =
        session.metadata
        |> Map.new(fn {key, value} -> {to_string(key), value} end)
        |> Map.put("compact_summary", compact_summary)
        |> Map.put("compact_summary_updated_at", DateTime.to_iso8601(utc_now()))

      session
      |> Session.update_changeset(%{metadata: metadata})
      |> Repo.update()
      |> case do
        {:ok, %Session{} = session} when session.tenant_id == scope.tenant_id -> {:ok, session}
        _error -> {:ok, session}
      end
    else
      {:ok, session}
    end
  end

  defp compact_summary(messages, budget) do
    summary_characters = PromptBudget.token_to_character_budget(budget.summary_target_tokens)

    messages
    |> Enum.drop(-6)
    |> Enum.map_join("\n", fn message ->
      "#{message.role}: #{message.content_redacted}"
    end)
    |> String.trim()
    |> String.slice(0, summary_characters)
  end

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

  defp next_sequence(%Session{} = session) do
    max_sequence =
      Message
      |> where([message], message.chat_session_id == ^session.id)
      |> select([message], max(message.sequence))
      |> Repo.one()

    (max_sequence || 0) + 1
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    if session.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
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

  defp safe_message_metadata("assistant", metadata), do: safe_assistant_metadata(metadata)
  defp safe_message_metadata(_role, metadata), do: safe_metadata(metadata)

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take(["locale", "external_visitor_id"])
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
