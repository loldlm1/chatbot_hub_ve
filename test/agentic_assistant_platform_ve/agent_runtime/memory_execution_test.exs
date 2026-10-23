defmodule AgenticAssistantPlatformVe.AgentRuntime.MemoryExecutionTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{AgentMemory, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, MemoryExecution, Run}
  alias AgenticAssistantPlatformVe.AgentMemory.Event

  defmodule Client do
    def stream(model, context, opts) do
      permit = opts[:dispatch_permit]
      alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClient
      {:ok, descriptor} = ReqLLM.model(ReqLLMClient.descriptor(model))

      provider =
        if model.provider == :openai,
          do: ReqLLM.Providers.OpenAI,
          else: ReqLLM.Providers.OpenRouter

      {:ok, _request, _, _} =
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

      [_, events_json] = Regex.run(~r/<events_json>\s*(.*?)\s*<\/events_json>/s, user)
      [event | _] = Jason.decode!(events_json)

      output =
        if String.contains?(user, "memory_derivation_request") do
          empty_output()
          |> Map.put("observations", [
            %{
              "observation_type" => "user_stated",
              "level" => "explicit",
              "content" => "Prefiere zapatos rojos",
              "confidence" => "high",
              "source_event_ids" => [event["event_id"]],
              "source_message_ids" => event["source_message_ids"],
              "source_start_sequence" => event["source_start_sequence"],
              "source_end_sequence" => event["source_end_sequence"]
            }
          ])
        else
          [_, candidates_json] =
            Regex.run(~r/<candidates_json>\s*(.*?)\s*<\/candidates_json>/s, user)

          candidates = Jason.decode!(candidates_json)

          %{
            "decisions" =>
              Enum.map(candidates, fn c ->
                %{
                  "candidate_ref" => c["candidate_ref"],
                  "status" => "supported",
                  "risk_category" => c["risk_category"],
                  "reason" => "supported_by_cited_events",
                  "source_event_ids" => c["source_event_ids"],
                  "source_message_ids" => c["source_message_ids"]
                }
              end)
          }
        end

      finish(permit, Jason.encode!(output))
    end

    def finish(permit, text),
      do:
        {:ok,
         [
           ReqLLM.StreamEvent.new(:text_delta, text),
           ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
             provider_meta: %{"status" => "completed"}
           })
         ],
         fn outcome ->
           AgenticAssistantPlatformVe.AgentRuntime.Inference.Settlement.close(permit, outcome)
         end}

    def empty_output,
      do:
        Map.new(
          ~w(observations assistant_commitments negative_findings candidate_conclusions peer_card_entries contradictions),
          &{&1, []}
        )
  end

  defmodule InvalidClient do
    def stream(_, _, opts) do
      permit = opts[:dispatch_permit]

      {:ok, _} =
        AgenticAssistantPlatformVe.AgentRuntime.Inference.Router.start(
          permit,
          opts[:lease],
          "synthetic invalid memory request"
        )

      Client.finish(permit, "{invalid-json")
    end
  end

  defmodule WrongRefsClient do
    def stream(model, context, opts) do
      {:ok, events, close} = Client.stream(model, context, opts)

      events =
        Enum.map(events, fn
          %ReqLLM.StreamEvent{type: :text_delta, data: text} = event ->
            output = Jason.decode!(text)

            output =
              if Map.has_key?(output, "decisions"),
                do:
                  Map.update!(
                    output,
                    "decisions",
                    &Enum.map(&1, fn d ->
                      Map.merge(d, %{
                        "source_event_ids" => [999_999],
                        "source_message_ids" => [999_999]
                      })
                    end)
                  ),
                else: output

            %{event | data: Jason.encode!(output)}

          event ->
            event
        end)

      {:ok, events, close}
    end
  end

  defmodule DuplicateDecisionClient do
    def stream(model, context, opts) do
      {:ok, events, close} = Client.stream(model, context, opts)

      events =
        Enum.map(events, fn
          %ReqLLM.StreamEvent{type: :text_delta, data: text} = event ->
            output = Jason.decode!(text)

            output =
              if Map.has_key?(output, "decisions"),
                do: Map.update!(output, "decisions", &(&1 ++ &1)),
                else: output

            %{event | data: Jason.encode!(output)}

          event ->
            event
        end)

      {:ok, events, close}
    end
  end

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, session, "Prefiero zapatos rojos")
    {:ok, memory} = AgentMemory.upsert_session(scope, session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory, %{
        event_key: "native-memory:#{message.id}",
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

    %{scope: scope, session: session, memory: memory, event: event, message: message}
  end

  test "memory enqueue freezes owned sources and deduplicates one durable root", f do
    assert {:error, :not_found} = MemoryExecution.enqueue(scope_fixture(), f.memory)
    assert {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    assert run.purpose == "memory"
    assert is_nil(run.chat_session_id)
    assert {:ok, same} = MemoryExecution.enqueue(f.scope, f.memory)
    assert same.id == run.id
    assert Repo.aggregate(Run, :count) == 1
    assert {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, current} = MemoryExecution.context(lease)
    assert Enum.map(current.events, & &1.id) == [f.event.id]
    refute Map.has_key?(current.cycle, :content_redacted)
  end

  test "interactive expiry does not bypass or cancel the independent memory binding", f do
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)

    f.session
    |> Ecto.Changeset.change(
      status: "expired",
      expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second)
    )
    |> Repo.update!()

    assert {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    assert {:ok, %{memory_session: memory}} = MemoryExecution.context(lease)
    assert memory.id == f.memory.id
    assert {:ok, _} = AgentRuntime.cancel({:tenant, f.scope.tenant_id}, run.id)
  end

  test "expired or changed frozen events revoke every dispatch and checkpoint lease check", f do
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)

    f.event
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    assert {:error, :memory_sources_unavailable} = Admission.with_lease(lease, fn _, _ -> :ok end)
  end

  test "empty or wholly expired source sets never enqueue provider work", f do
    f.event
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
    |> Repo.update!()

    assert {:skip, :no_events} = MemoryExecution.enqueue(f.scope, f.memory)
    assert Repo.aggregate(Run, :count) == 0
    assert Repo.aggregate(Event, :count) == 1
  end

  test "native derivation and validation share one root and persist safe accepted memory", f do
    connect(f.scope)
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)

    assert {:ok, "completed"} =
             with_heartbeat(lease, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(lease, client: Client)
             end)

    assert Repo.get!(Run, run.id).provider_calls == 2
    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, :count) == 2

    assert [%{content: "Prefiere zapatos rojos"}] =
             AgentMemory.list_observations(f.scope, f.memory, status: "accepted")

    attempts = AgentMemory.list_reasoning_attempts(f.scope, f.memory)

    assert Enum.all?(
             attempts,
             &(&1.agent_run_id == run.id and not is_nil(&1.agent_invocation_id))
           )

    assert {:ok, _} = AgentRuntime.finish(lease, "completed")
    assert {:ok, same} = MemoryExecution.enqueue(f.scope, f.memory)
    assert same.id == run.id
  end

  test "invalid structured output does not create a second schema retry engine", f do
    connect(f.scope)
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)

    assert {:ok, "unavailable"} =
             with_heartbeat(lease, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(lease,
                 client: InvalidClient
               )
             end)

    assert Repo.get!(Run, run.id).provider_calls == 1
    assert [] = AgentMemory.list_observations(f.scope, f.memory, status: "accepted")
    assert [%{status: "failed"}] = AgentMemory.list_reasoning_attempts(f.scope, f.memory)
  end

  test "memory callers without a current bound lease cannot execute legacy providers", f do
    assert {:error, %{type: :provider_unavailable}} =
             AgenticAssistantPlatformVe.AgentMemory.Deriver.derive(f.scope, f.memory,
               provider: :fake
             )

    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch, :count) == 0
  end

  test "recovery reuses a finished native derivation checkpoint without a second send", f do
    connect(f.scope)
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {attempt, request} = start_derivation(f, lease)

    model =
      AgenticAssistantPlatformVe.AgentRuntime.Inference.AdmittedModel.new(lease,
        client: Client,
        invocation_id: attempt.agent_invocation_id,
        input_tokens: 16_000,
        max_tokens: 900
      )

    system = Enum.find(request.messages, &(&1.role == "system")).content

    {:ok, agent} =
      BeamWeaver.Agent.build(
        model: model,
        tools: [],
        system_prompt: system,
        checkpointer: AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore.new(lease),
        recursion_limit: 3
      )

    config = %{"configurable" => %{"thread_id" => run.id, "checkpoint_ns" => "memory_derivation"}}
    user = Enum.find(request.messages, &(&1.role == "user")).content

    assert {:ok, _} =
             BeamWeaver.Agent.invoke(agent, %{messages: [BeamWeaver.Core.Message.user(user)]},
               config: config,
               context: %{lease: lease},
               model_opts: [
                 stream: true,
                 trace?: false,
                 response_format: request.metadata["response_format"]
               ],
               trace?: false
             )

    assert Repo.get!(AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt, attempt.id).status ==
             "started"

    next = recover(f, run)

    assert {:ok, "completed"} =
             with_heartbeat(next, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(next, client: Client)
             end)

    assert Repo.get!(Run, run.id).provider_calls == 2
    assert Repo.aggregate(AgenticAssistantPlatformVe.AgentMemory.ReasoningAttempt, :count) == 2
    assert [_] = AgentMemory.list_observations(f.scope, f.memory, status: "accepted")
  end

  test "a sent phase without a saved result cannot silently replay through fallback after recovery",
       f do
    connect(f.scope)
    ref = connect(f.scope, :openrouter)

    {:ok, _} =
      AgenticAssistantPlatformVe.AgentRuntime.Inference.Allowances.configure(
        ref,
        {:tenant, f.scope.tenant_id},
        true
      )

    old = Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, old)
    end)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/memory" => %{
        provider: "synthetic",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "1",
        completion_usd_per_million: "1",
        request_usd: "0",
        max_input_tokens: 16_000,
        max_tokens: 900,
        charged_output_bound: 900,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    {attempt, _} = start_derivation(f, lease)
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{Router, Settlement, Dispatch}

    {:ok, permit} =
      Router.prepare(lease, %{
        input_tokens: 16_000,
        max_tokens: 900,
        invocation_id: attempt.agent_invocation_id
      })

    {:ok, _} = Router.start(permit, lease, "synthetic response lost before checkpoint")
    {:ok, _} = Settlement.close(permit, :timeout)
    next = recover(f, run)

    assert {:ok, "unavailable"} =
             with_heartbeat(next, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(next, client: Client)
             end)

    assert Repo.get!(Run, run.id).provider_calls == 1
    assert Repo.aggregate(Dispatch, :count) == 1
    assert [] = AgentMemory.list_observations(f.scope, f.memory, status: "accepted")
  end

  test "a persisted successful derivation resumes validation without reparsing audit-only root fields",
       f do
    connect(f.scope)
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)

    assert {:ok, _} =
             with_heartbeat(lease, fn ->
               AgenticAssistantPlatformVe.AgentMemory.Deriver.derive(f.scope, f.memory,
                 lease: lease,
                 client: Client
               )
             end)

    next = recover(f, run)

    assert {:ok, "completed"} =
             with_heartbeat(next, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(next, client: Client)
             end)

    assert Repo.get!(Run, run.id).provider_calls == 2
    assert [_] = AgentMemory.list_observations(f.scope, f.memory, status: "accepted")
  end

  test "editing only a backing message revokes the frozen event projection", f do
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    f.message |> Ecto.Changeset.change(content_redacted: "[REMOVED]") |> Repo.update!()
    assert {:error, :memory_sources_unavailable} = MemoryExecution.context(lease)
  end

  test "semantic validation cannot promote disjoint references", f do
    assert_rejected_validation(f, WrongRefsClient)
  end

  test "semantic validation cannot promote duplicate decisions", f do
    assert_rejected_validation(f, DuplicateDecisionClient)
  end

  defp assert_rejected_validation(f, client) do
    connect(f.scope)
    {:ok, run} = MemoryExecution.enqueue(f.scope, f.memory)
    {:ok, lease} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)

    assert {:ok, "unavailable"} =
             with_heartbeat(lease, fn ->
               AgenticAssistantPlatformVe.AgentRuntime.MemoryRunner.run(lease, client: client)
             end)

    assert [] = AgentMemory.list_observations(f.scope, f.memory, status: "accepted")
  end

  test "disabled derivation does not enqueue or send background inference", f do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_memory, [])

    Application.put_env(
      :agentic_assistant_platform_ve,
      :agent_memory,
      Keyword.put(old, :derivation, enabled: false)
    )

    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_memory, old) end)
    assert {:skip, :disabled} = MemoryExecution.enqueue(f.scope, f.memory)
    assert Repo.aggregate(Run, :count) == 0
  end

  # Direct runner tests retain the same short lease and renewal cadence as
  # RunWorker, including the first cold load of the native provider renderer.
  defp with_heartbeat(lease, fun) do
    task = Task.async(fun)

    try do
      await_heartbeat(task, lease)
    after
      Task.shutdown(task, :brutal_kill)
    end
  end

  defp await_heartbeat(task, lease) do
    case Task.yield(task, AgenticAssistantPlatformVe.AgentRuntime.Limits.get(:heartbeat_ms)) do
      {:ok, result} ->
        result

      {:exit, reason} ->
        flunk("native memory task failed: #{inspect(reason)}")

      nil ->
        assert {:ok, _} = Admission.heartbeat(lease)
        await_heartbeat(task, lease)
    end
  end

  defp start_derivation(f, lease) do
    alias AgenticAssistantPlatformVe.AgentMemory.{
      Contracts.MemoryDerivationContract,
      Prompts.MemoryDeriver
    }

    {:ok, current} = MemoryExecution.context(lease)

    {:ok, request} =
      MemoryDeriver.build_request(
        f.scope,
        f.memory,
        current.events,
        MemoryExecution.projection_opts()
      )

    meta = MemoryDeriver.selected_metadata(current.events)

    attrs = %{
      attempt_type: "memory_derivation",
      schema_name: MemoryDerivationContract.schema_name(),
      schema_version: MemoryDerivationContract.schema_version(),
      schema_hash: MemoryDerivationContract.schema_hash(),
      input_hash: meta["input_hash"],
      source_start_sequence: meta["source_start_sequence"],
      source_end_sequence: meta["source_end_sequence"],
      source_message_ids: meta["source_message_ids"],
      source_event_ids: meta["source_event_ids"],
      metadata: %{}
    }

    {:ok, attempt} = MemoryExecution.start_phase(lease, f.scope, f.memory, request, attrs)
    {attempt, request}
  end

  defp recover(f, run) do
    Repo.get!(Run, run.id)
    |> Ecto.Changeset.change(lease_until: DateTime.add(DateTime.utc_now(), -1, :second))
    |> Repo.update!()

    {:ok, _} = Admission.recover({:tenant, f.scope.tenant_id}, run.id)
    {:ok, next} = Admission.claim({:tenant, f.scope.tenant_id}, run.id)
    next
  end

  defp connect(scope, provider \\ :openai) do
    alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
      Connections,
      ProviderConnection,
      ProfileProof
    }

    {:ok, ref} =
      Connections.owner_session(
        AgenticAssistantPlatformVe.Accounts.generate_user_session_token(operator_fixture())
      )

    {:ok, public} =
      Connections.put_api_key(
        ref,
        {:tenant, scope.tenant_id},
        provider,
        "PRIVATE-SYNTHETIC-MEMORY"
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

    ref
  end
end
