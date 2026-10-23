defmodule AgenticAssistantPlatformVe.AgentRuntime.Runner do
  @moduledoc "Durable storefront execution; BeamWeaver owns model/tool scheduling and checkpoints."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
  alias AgenticAssistantPlatformVe.AgentRuntime.{
    Admission,
    ChatEventAdapter,
    StorefrontPrompt,
    TurnExecution
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Profiles.Storefront
  alias BeamWeaver.Agent
  alias BeamWeaver.Core.Message

  @impl true
  def run(lease), do: run(lease, [])

  @doc false
  def run(lease, opts) do
    case Admission.with_lease(lease, fn run, _ -> run.profile end) do
      {:ok, "admin"} -> AgenticAssistantPlatformVe.AgentRuntime.Admin.Runner.run(lease, opts)
      {:ok, "storefront"} -> run_storefront(lease, opts)
      _ -> {:ok, "unavailable"}
    end
  end

  defp run_storefront(lease, opts) do
    with {:ok, turn} <- TurnExecution.start(lease),
         {:ok, agent} <- Storefront.build(lease, Keyword.take(opts, [:client])),
         {:ok, current} <-
           Admission.with_lease(lease, fn run, now ->
             {current, _turn} = TurnExecution.current!(run, now)

             Map.put(
               current,
               :remaining_ms,
               max(DateTime.diff(run.active_until, now, :millisecond), 1)
             )
           end) do
      ChatEventAdapter.started(turn)
      config = %{"configurable" => %{"thread_id" => lease.run_id}}

      native_opts = [
        config: config,
        context: %{lease: lease},
        trace?: false,
        model_opts: [stream: true, trace?: false],
        live: true,
        stream_mode: :events,
        max_buffer: 32,
        overflow: :block,
        stream_timeout: current.remaining_ms,
        run_timeout: current.remaining_ms,
        step_timeout: current.remaining_ms,
        cancel_timeout: 1_000
      ]

      with :ok <- execute(agent, lease, current, turn, native_opts),
           {:ok, %{next: [], interrupts: [], values: %{messages: messages}}} <-
             Agent.get_state(agent, config: config),
           %Message{role: :assistant, tool_calls: []} = final <- List.last(messages),
           {:ok, completed} <- TurnExecution.complete(lease, Message.text(final)) do
        ChatEventAdapter.completed(completed)
        {:ok, "completed"}
      else
        _ -> {:ok, "unavailable"}
      end
    else
      _ -> {:ok, "unavailable"}
    end
  rescue
    _ -> {:ok, "unavailable"}
  catch
    _, _ -> {:ok, "unavailable"}
  end

  defp execute(agent, lease, current, turn, opts) do
    case Agent.get_state(agent, Keyword.take(opts, [:config])) do
      {:ok, %{next: [], interrupts: []}} ->
        :ok

      {:ok, %{interrupts: []}} ->
        stream(agent, lease, %{}, Keyword.put(opts, :resume, nil))

      :error ->
        with {:ok, messages} <- StorefrontPrompt.messages(current, turn, lease),
             do: stream(agent, lease, %{messages: messages}, opts)

      _ ->
        {:error, :incompatible_checkpoint}
    end
  end

  defp stream(agent, lease, input, opts) do
    with {:ok, events} <- Agent.stream_events(agent, input, opts) do
      Enum.reduce_while(events, {:ok, 0}, fn event, {:ok, count} ->
        if count < 20_000 and ChatEventAdapter.consume(lease, event) == :ok,
          do: {:cont, {:ok, count + 1}},
          else: {:halt, {:error, :execution_unavailable}}
      end)
      |> case do
        {:ok, _} -> :ok
        error -> error
      end
    end
  end
end
