defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunner do
  @moduledoc "Semantic memory phases over the single fenced BeamWeaver/ReqLLM inference boundary."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentMemory, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    CheckpointStore,
    Lease,
    MemoryExecution
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    AdmittedModel,
    Dispatch,
    Error,
    Response,
    Usage
  }

  alias BeamWeaver.{Agent, Core.Message}

  def complete(scope, memory, request, runtime_opts, opts \\ []) do
    with %Lease{} = lease <- runtime_opts[:lease],
         {:ok, attempt} <-
           MemoryExecution.start_phase(
             lease,
             scope,
             memory,
             request,
             Map.new(opts[:attempt_attrs] || %{})
           ) do
      execute(lease, scope, attempt, request, runtime_opts, opts)
    else
      _ -> {:error, Error.new(:provider_unavailable, "Memory execution unavailable")}
    end
  end

  defp execute(_lease, _scope, %{status: "failed"} = attempt, _request, _runtime_opts, _opts),
    do:
      {:error,
       %{
         attempts: [attempt],
         reason: Error.new(:provider_unavailable, "Memory phase unavailable")
       }}

  defp execute(lease, scope, attempt, request, runtime_opts, opts) do
    with {:ok, response} <- infer(lease, attempt, request, runtime_opts),
         {:ok, output} <- opts[:validator].(response),
         {:ok, persisted} <- persist(lease, scope, attempt, response, output, opts) do
      {:ok,
       %{
         attempt: persisted,
         attempts: [persisted],
         response: response,
         output: output,
         run: %{id: lease.run_id}
       }}
    else
      {:error, %Error{} = error} ->
        failed(lease, scope, attempt, error)

      _ ->
        failed(
          lease,
          scope,
          attempt,
          Error.new(:provider_unavailable, "Memory phase unavailable")
        )
    end
  rescue
    _ ->
      failed(lease, scope, attempt, Error.new(:provider_unavailable, "Memory phase unavailable"))
  catch
    _, _ ->
      failed(lease, scope, attempt, Error.new(:provider_unavailable, "Memory phase unavailable"))
  end

  defp infer(_lease, %{status: "succeeded"} = attempt, _request, _runtime_opts) do
    keys =
      if attempt.attempt_type == "memory_derivation",
        do: AgentMemory.Contracts.MemoryDerivationContract.root_keys(),
        else: ["decisions"]

    Response.new(
      content: Jason.encode!(Map.take(attempt.sanitized_output, keys)),
      provider: attempt.provider,
      model: attempt.model,
      usage: %Usage{
        input_tokens: attempt.input_tokens || 0,
        output_tokens: attempt.output_tokens || 0
      },
      latency_ms: attempt.latency_ms || 0
    )
  end

  defp infer(lease, attempt, request, runtime_opts) do
    with {:ok, current} <- MemoryExecution.context(lease) do
      remaining =
        max(DateTime.diff(current.run.active_until, DateTime.utc_now(), :millisecond), 1)

      system =
        request.messages
        |> Enum.filter(&(&1.role == "system"))
        |> Enum.map_join("\n", & &1.content)

      model =
        AdmittedModel.new(lease,
          client:
            runtime_opts[:client] ||
              AgenticAssistantPlatformVe.AgentRuntime.Inference.ReqLLMClient,
          invocation_id: attempt.agent_invocation_id,
          input_tokens: 16_000,
          max_tokens: 900,
          max_output_characters: 16_000
        )

      config = %{
        "configurable" => %{"thread_id" => lease.run_id, "checkpoint_ns" => attempt.attempt_type}
      }

      native_opts = [
        config: config,
        context: %{lease: lease},
        model_opts: [
          stream: true,
          trace?: false,
          response_format: request.metadata["response_format"]
        ],
        trace?: false,
        run_timeout: remaining,
        step_timeout: remaining
      ]

      with {:ok, agent} <-
             Agent.build(
               model: model,
               tools: [],
               system_prompt: system,
               checkpointer: CheckpointStore.new(lease),
               recursion_limit: 3,
               run_timeout: remaining,
               step_timeout: remaining
             ),
           :ok <- invoke_phase(agent, attempt, request, native_opts),
           {:ok, %{next: [], interrupts: [], values: %{messages: messages}}} <-
             Agent.get_state(agent, config: config),
           %Message{role: :assistant, tool_calls: []} = final <- List.last(messages),
           %Dispatch{} = dispatch <-
             Repo.one(
               from(d in Dispatch,
                 where:
                   d.run_id == ^lease.run_id and d.invocation_id == ^attempt.agent_invocation_id and
                     not is_nil(d.attempt) and d.outcome == "completed",
                 order_by: [desc: d.attempt],
                 limit: 1
               ),
               log: false
             ) do
        Response.new(
          content: Message.text(final),
          provider: dispatch.provider,
          model: dispatch.model,
          usage: Usage.new(final.usage_metadata || %{}),
          latency_ms: 0
        )
      else
        _ -> {:error, Error.new(:provider_unavailable, "Memory phase unavailable")}
      end
    end
  end

  defp invoke_phase(agent, attempt, request, opts) do
    case Agent.get_state(agent, Keyword.take(opts, [:config])) do
      {:ok, %{next: [], interrupts: []}} ->
        :ok

      state ->
        # A persisted final checkpoint can finish without network work. An
        # incomplete phase with any actual send has an unknown local result;
        # recovery cannot turn it into another retry/fallback invocation.
        sent? =
          Repo.exists?(
            from(d in Dispatch,
              where:
                d.run_id == ^attempt.agent_run_id and
                  d.invocation_id == ^attempt.agent_invocation_id and not is_nil(d.attempt)
            ),
            log: false
          )

        if sent? do
          {:error, :memory_phase_result_unavailable}
        else
          case state do
            {:ok, %{interrupts: []}} ->
              normalize(Agent.invoke(agent, %{}, Keyword.put(opts, :resume, nil)))

            :error ->
              messages =
                request.messages
                |> Enum.reject(&(&1.role == "system"))
                |> Enum.map(&Message.new!(String.to_existing_atom(&1.role), &1.content))

              normalize(Agent.invoke(agent, %{messages: messages}, opts))

            _ ->
              {:error, :incompatible_checkpoint}
          end
        end
    end
  end

  defp normalize({:ok, _}), do: :ok
  defp normalize(_), do: {:error, :memory_phase_unavailable}

  defp persist(lease, scope, attempt, response, output, opts) do
    Admission.with_lease(lease, fn _, _ ->
      if Keyword.get(opts, :persist_success?, true) do
        extra =
          case opts[:success_metadata] do
            fun when is_function(fun, 1) -> fun.(output)
            %{} = map -> map
            _ -> %{}
          end

        case AgentMemory.ReasoningAttempts.mark_succeeded(scope, attempt, response, output,
               metadata: extra
             ) do
          {:ok, updated} -> updated
          {:error, reason} -> Repo.rollback(reason)
        end
      else
        attempt
      end
    end)
  end

  defp failed(lease, scope, attempt, error) do
    result =
      Admission.with_lease(lease, fn _, _ ->
        case AgentMemory.ReasoningAttempts.mark_failed(scope, attempt, error) do
          {:ok, failed} -> failed
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    {:error,
     %{
       attempts: [
         case result do
           {:ok, value} -> value
           _ -> attempt
         end
       ],
       reason: error
     }}
  end
end
