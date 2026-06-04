defmodule ChatbotHubVe.Chat.CompactionCoordinator do
  @moduledoc """
  High-level session compaction and prompt-window orchestration.

  `CompactionPolicy`, `LocalCompactor`, and prompt builders keep their focused
  responsibilities; this module owns tenant-scoped coordination, LLM/local
  fallback, workflow-step audit metadata, and summary persistence.
  """

  import Ecto.Query

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.SessionSummary, as: AgentMemorySummary
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.LocalCompactor
  alias ChatbotHubVe.Chat.MessageStore
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Runtime.AttemptRunner
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionStore
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.Chat.SummaryPromptBuilder
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.LLM.ReasoningPolicy
  alias ChatbotHubVe.LLM.Request, as: LLMRequest
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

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

  def compact_session(%Scope{} = scope, %Session{} = session, opts \\ []) do
    with :ok <- ensure_session_tenant(scope, session),
         messages when is_list(messages) <- MessageStore.list_recent(scope, session) do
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

  def prepare_context(%Scope{} = scope, %Session{} = session, messages, attrs, user_message) do
    budget = prompt_budget(attrs)
    policy = CompactionPolicy.new(prompt_budget: budget)
    legacy_summary = get_current_summary(scope, session)
    agent_summary = get_agent_memory_summary(scope, session)
    active_summary = agent_summary || legacy_summary
    decision = CompactionPolicy.active_decision(messages, active_summary, policy: policy)

    case decision do
      :not_needed ->
        {:ok, session, active_messages(messages, active_summary, policy), legacy_summary}

      :schedule ->
        {:ok, session, active_messages(messages, active_summary, policy), legacy_summary}

      :required_before_provider_call ->
        summary =
          ensure_emergency_agent_memory_summary(scope, session, user_message) || active_summary

        {:ok, session, emergency_messages(messages, summary, policy), legacy_summary}
    end
  end

  def prompt_budget(attrs) do
    case fetch_attr(attrs, :prompt_budget) do
      %PromptBudget{} = budget ->
        budget

      opts when is_list(opts) ->
        PromptBudget.new(opts)

      _other ->
        PromptBudget.new(mode: fetch_attr(attrs, :prompt_budget_mode, "8k") || "8k")
    end
  end

  def prompt_budget_mode(%PromptBudget{metadata: metadata}, attrs) do
    metadata[:budget_mode] || metadata["budget_mode"] || fetch_attr(attrs, :prompt_budget_mode) ||
      "8k"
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

  defp active_messages(messages, nil, _policy), do: messages

  defp active_messages(messages, summary, policy) do
    CompactionPolicy.active_messages(messages, summary, policy: policy)
  end

  defp emergency_messages(messages, nil, policy),
    do: CompactionPolicy.latest_messages(messages, policy: policy)

  defp emergency_messages(messages, summary, policy),
    do: CompactionPolicy.active_messages(messages, summary, policy: policy)

  defp get_agent_memory_summary(%Scope{} = scope, %Session{} = session) do
    with memory_session when not is_nil(memory_session) <-
           AgentMemory.get_session_by_chat_session(scope, session) do
      scope
      |> AgentMemory.list_session_summaries(memory_session,
        status: "current",
        summary_type: "short",
        limit: 1
      )
      |> List.first()
    end
  end

  defp ensure_emergency_agent_memory_summary(
         %Scope{} = scope,
         %Session{} = session,
         _user_message
       ) do
    with memory_session when not is_nil(memory_session) <-
           AgentMemory.get_session_by_chat_session(scope, session) do
      case AgentMemory.summarize_session_required(scope, memory_session,
             reason: :emergency_token_budget
           ) do
        {:ok, %{summaries: summaries}} ->
          Enum.find(summaries, &match?(%AgentMemorySummary{summary_type: "short"}, &1)) ||
            List.first(summaries)

        {:error, :no_new_events} ->
          get_agent_memory_summary(scope, session)

        {:error, _reason} ->
          get_agent_memory_summary(scope, session)
      end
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
    with {:ok, candidates} <- AttemptRunner.route_candidates(request, llm_opts) do
      do_complete_compaction_with_fallback(
        candidates,
        scope,
        session,
        user_message,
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
         policy,
         compact_request,
         attempt_number,
         failed_attempts
       ) do
    with :ok <- AttemptRunner.check_budget(scope, route, route_opts),
         {:ok, started_attempt} <-
           AttemptRunner.create_compaction_started(
             scope,
             session,
             user_message,
             route,
             attempt_number,
             policy,
             compact_request
           ) do
      route_opts = AttemptRunner.with_attempt_io(route_opts, started_attempt)

      case AttemptRunner.complete_with_capacity(scope, route, route_opts) do
        {:ok, response} ->
          {:ok, attempt} =
            Attempts.mark_intermediate_succeeded(scope, started_attempt, response, %{
              "workflow_phase" => "compaction",
              "summary_contract_version" => SessionSummaryContract.version()
            })

          {:ok, response, attempt, failed_attempts}

        {:error, %LLMError{} = error} ->
          {:ok, failed_attempt} = Attempts.mark_failed(scope, started_attempt, error)

          if AttemptRunner.fallbackable_route_error?(error) and rest != [] do
            do_complete_compaction_with_fallback(
              rest,
              scope,
              session,
              user_message,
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
        if AttemptRunner.fallbackable_route_error?(error) and rest != [] do
          do_complete_compaction_with_fallback(
            rest,
            scope,
            session,
            user_message,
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

  defp maybe_put_summary_metadata(metadata, _key, nil), do: metadata
  defp maybe_put_summary_metadata(metadata, _key, ""), do: metadata
  defp maybe_put_summary_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp fetch_attr(attrs, key, default \\ nil) do
    attrs = Map.new(attrs)
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    SessionStore.ensure_tenant(scope, session)
  end

  defp utc_now, do: SessionStore.utc_now()
end
