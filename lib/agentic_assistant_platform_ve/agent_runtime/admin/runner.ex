defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Runner do
  @moduledoc "Native BeamWeaver admin execution and checkpoint review/resume."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Profiles.Admin}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Approvals, Authorization, Execution}
  alias BeamWeaver.Agent
  alias BeamWeaver.Core.Message
  @impl true
  def run(lease), do: run(lease, [])

  def run(lease, opts) do
    with {:ok, input} <- Execution.input(lease),
         {:ok, agent} <- Admin.build(lease, opts) do
      config = %{"configurable" => %{"thread_id" => lease.run_id}}

      native_opts = [
        config: config,
        context: %{lease: lease},
        trace?: false,
        model_opts: [stream: true, trace?: false],
        run_timeout: input.remaining_ms,
        step_timeout: input.remaining_ms,
        cancel_timeout: 1_000
      ]

      case execute(agent, lease, input, native_opts) do
        {:interrupted, interrupt} ->
          case Approvals.preview(lease, interrupt) do
            {:ok, _} -> :paused
            _ -> {:ok, "unavailable"}
          end

        {:ok, %{messages: messages}} ->
          complete(lease, messages)

        _ ->
          {:ok, "unavailable"}
      end
    else
      _ -> {:ok, "unavailable"}
    end
  end

  defp execute(agent, lease, input, opts) do
    case Agent.get_state(agent, Keyword.take(opts, [:config])) do
      :error ->
        Agent.invoke(agent, %{messages: input.messages}, opts)

      {:ok, %{next: [], interrupts: [], values: values}} ->
        {:ok, values}

      {:ok, %{interrupts: []}} ->
        Agent.resume(agent, nil, opts)

      {:ok, %{interrupts: interrupts}} ->
        decisions = Approvals.resume_decisions(lease.run_id)

        if Enum.all?(interrupts, &Map.has_key?(decisions, &1.id)),
          do: Agent.resume_review(agent, decisions, opts),
          else: {:error, :approval_required}

      _ ->
        {:error, :incompatible_checkpoint}
    end
  end

  defp complete(lease, messages) do
    with %Message{role: :assistant, tool_calls: []} = final <- List.last(messages),
         {:ok, run} <- Admission.with_lease(lease, fn run, _ -> run end),
         {:ok, _} <- Authorization.for_run(run),
         {:ok, _} <- Execution.complete(lease, Message.text(final)) do
      {:ok, "completed"}
    else
      _ -> {:ok, "unavailable"}
    end
  end
end
