defmodule AgenticAssistantPlatformVe.AgentRuntime.MemoryFixtures do
  @moduledoc false
  alias AgenticAssistantPlatformVe.{Accounts, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, MemoryExecution}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ProfileProof,
    ProviderConnection
  }

  def enable do
    configure(:agent_runtime, enabled: true)
  end

  def configure(key, value) do
    old = Application.fetch_env(:agentic_assistant_platform_ve, key)
    Application.put_env(:agentic_assistant_platform_ve, key, value)

    ExUnit.Callbacks.on_exit(fn ->
      case old do
        {:ok, previous} -> Application.put_env(:agentic_assistant_platform_ve, key, previous)
        :error -> Application.delete_env(:agentic_assistant_platform_ve, key)
      end
    end)
  end

  def source_fixture(text \\ "Necesito una llave de paso") do
    scope = AgenticAssistantPlatformVe.TenantsFixtures.scope_fixture()
    chat_session = AgenticAssistantPlatformVe.ChatFixtures.chat_session_fixture(scope)

    message =
      AgenticAssistantPlatformVe.ChatFixtures.chat_message_fixture(scope, chat_session, text)

    {:ok, memory_session} =
      AgenticAssistantPlatformVe.AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgenticAssistantPlatformVe.AgentMemory.append_event(scope, memory_session, %{
        event_key: "native-fixture:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_message_ids: [message.id],
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        privacy_class: "redacted_message",
        retention_policy: "rolling_30d",
        expires_at: DateTime.add(DateTime.utc_now(:second), 30, :day)
      })

    %{
      scope: scope,
      chat_session: chat_session,
      memory_session: memory_session,
      message: message,
      event: event
    }
  end

  def empty_output,
    do:
      Map.new(
        ~w(observations assistant_commitments negative_findings candidate_conclusions peer_card_entries contradictions),
        &{&1, []}
      )

  def claim(scope, memory, output) do
    configure(:native_memory_test_output, output)
    connect(scope)
    {:ok, run} = MemoryExecution.enqueue(scope, memory)
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, run.id)
    lease
  end

  def connect(scope), do: connect_owner({:tenant, scope.tenant_id})

  def connect_owner(owner_scope) do
    operator = AgenticAssistantPlatformVe.AccountsFixtures.operator_fixture()
    {:ok, owner} = Connections.owner_session(Accounts.generate_user_session_token(operator))

    {:ok, public} =
      Connections.put_api_key(
        owner,
        owner_scope,
        :openai,
        "SYNTHETIC-MEMORY-TEST-KEY"
      )

    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/memory", "reasoning" => "low", "context_window" => 32_768}

    proof = %{
      "completed" => true,
      "auth_version" => connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    connection
    |> Ecto.Changeset.change(
      status: "ready",
      selections: %{"storefront" => selection},
      proofs: %{"storefront" => proof}
    )
    |> Repo.update!()
  end

  def opts(lease),
    do: Keyword.merge(MemoryExecution.projection_opts(), lease: lease, client: __MODULE__.Client)

  def with_heartbeat(lease, fun) do
    task = Task.async(fun)

    try do
      await(task, lease)
    after
      Task.shutdown(task, :brutal_kill)
    end
  end

  defp await(task, lease) do
    case Task.yield(task, AgenticAssistantPlatformVe.AgentRuntime.Limits.get(:heartbeat_ms)) do
      {:ok, result} ->
        result

      {:exit, reason} ->
        raise "native memory fixture task failed: #{inspect(reason)}"

      nil ->
        {:ok, _} = Admission.heartbeat(lease)
        await(task, lease)
    end
  end

  defmodule Client do
    def stream(model, context, opts) do
      alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ReqLLMClient, Settlement}
      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      provider =
        if model.provider == :openai,
          do: ReqLLM.Providers.OpenAI,
          else: ReqLLM.Providers.OpenRouter

      {:ok, _, _, _} =
        ReqLLM.Streaming.FinchClient.build_stream_request(
          provider,
          descriptor,
          context,
          ReqLLMClient.options(model, opts),
          ReqLLM.Finch
        )

      user =
        context.messages
        |> Enum.find(&(&1.role == :user))
        |> Map.fetch!(:content)
        |> Enum.map_join(&(&1.text || ""))

      output = Application.fetch_env!(:agentic_assistant_platform_ve, :native_memory_test_output)

      value =
        if String.contains?(user, "memory_derivation_request"),
          do: derive(output, user),
          else: validate(output, user)

      events =
        case value do
          :refusal ->
            [ReqLLM.StreamEvent.new(:error, %{message: "SYNTHETIC-PRIVATE-REFUSAL"})]

          text ->
            [
              ReqLLM.StreamEvent.new(:text_delta, text),
              ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
                provider_meta: %{"status" => "completed"}
              })
            ]
        end

      {:ok, events, fn outcome -> Settlement.close(opts[:dispatch_permit], outcome) end}
    end

    defp derive(:invalid, _), do: "{invalid-json"
    defp derive(:refusal, _), do: :refusal
    defp derive(%{} = output, _), do: Jason.encode!(output)

    defp derive(fun, user) when is_function(fun, 1) do
      [_, json] = Regex.run(~r/<events_json>\s*(.*?)\s*<\/events_json>/s, user)
      fun.(Jason.decode!(json)) |> Jason.encode!()
    end

    defp validate(:invalid_validation, _),
      do:
        Jason.encode!(%{
          "decisions" => [%{"candidate_ref" => "invalid", "status" => "supported"}]
        })

    defp validate(_, user) do
      [_, json] = Regex.run(~r/<candidates_json>\s*(.*?)\s*<\/candidates_json>/s, user)

      decisions =
        Enum.map(Jason.decode!(json), fn c ->
          {status, reason} = status(c["content"])

          Map.take(c, ~w(candidate_ref risk_category source_event_ids source_message_ids))
          |> Map.merge(%{"status" => status, "reason" => reason})
        end)

      Jason.encode!(%{"decisions" => decisions})
    end

    defp status(content) do
      content = String.downcase(content || "")

      cond do
        Regex.match?(
          ~r/\b(?:utiles escolares|escolar|cuaderno|lapiz|boligrafo|morral)\b/u,
          content
        ) ->
          {"unsupported", "unsupported_topic_drift"}

        Regex.match?(~r/\b(?:ambiguous|ambiguo|ambigua|no claro)\b/u, content) ->
          {"ambiguous", "ambiguous_source_support"}

        Regex.match?(~r/\b(?:contradice|contradiction|conflicto)\b/u, content) ->
          {"contradicted", "contradicted_by_source"}

        true ->
          {"supported", "supported_by_cited_events"}
      end
    end
  end
end
