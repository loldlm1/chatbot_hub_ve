defmodule AgenticAssistantPlatformVe.AgentRuntime.ToolPolicy.Charge do
  @moduledoc false
  use Ecto.Schema

  schema "agent_tool_charges" do
    field :run_id, Ecto.UUID
    field :task_digest, :binary
    field :ordinal, :integer
    field :call_digest, :binary
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.ToolPolicy do
  @moduledoc "Native graph hooks enforce current built-in authority and shared tool budgets."
  use BeamWeaver.Agent.Middleware
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, ProfileVersion}
  alias BeamWeaver.Core.Message
  alias __MODULE__.Charge

  def authorize(lease) do
    Admission.with_lease(lease, fn run, _ ->
      unless ProfileVersion.supported?(run), do: Repo.rollback(:profile_unavailable)
      run
    end)
  end

  @impl true
  def before_model(_, _, %{context: %{lease: lease}}) do
    case authorize(lease) do
      {:ok, _} -> nil
      _ -> {:error, :profile_unavailable}
    end
  end

  def before_model(_, _, _), do: {:error, :profile_unavailable}

  @impl true
  def after_model(_, %{messages: messages}, %{context: %{lease: lease}} = runtime) do
    calls =
      case List.last(messages) do
        %Message{role: :assistant, tool_calls: calls} -> calls
        _ -> []
      end

    case Admission.with_lease(lease, fn run, _ ->
           unless ProfileVersion.supported?(run), do: Repo.rollback(:profile_unavailable)

           if calls != [] do
             task_id = Map.get(runtime, :task_id)
             step = Map.get(runtime, :step)

             unless is_binary(task_id) and byte_size(task_id) in 1..256 and is_integer(step) and
                      step >= 0,
                    do: Repo.rollback(:profile_unavailable)

             # Native task identity survives replay; a provider call ID grants no identity.
             task_digest = digest({task_id, step})

             calls
             |> Enum.with_index()
             |> Enum.each(fn {call, ordinal} ->
               call_digest = digest(call)

               case Repo.get_by(
                      Charge,
                      [run_id: run.id, task_digest: task_digest, ordinal: ordinal],
                      log: false
                    ) do
                 %Charge{call_digest: ^call_digest} ->
                   :ok

                 %Charge{} ->
                   Repo.rollback(:profile_unavailable)

                 nil ->
                   # Includes unknown tools and invalid arguments before native validation.
                   Admission.consume!(run, :tool_calls)

                   Repo.insert!(
                     %Charge{
                       run_id: run.id,
                       task_digest: task_digest,
                       ordinal: ordinal,
                       call_digest: call_digest
                     },
                     log: false
                   )
               end
             end)
           end
         end) do
      {:ok, _} -> nil
      {:error, :root_budget_exhausted} -> {:error, :tool_budget_exhausted}
      _ -> {:error, :profile_unavailable}
    end
  end

  def after_model(_, _, _), do: {:error, :profile_unavailable}

  defp digest(term), do: :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic]))
end
