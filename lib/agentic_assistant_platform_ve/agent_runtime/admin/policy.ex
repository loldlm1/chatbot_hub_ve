defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Policy do
  @moduledoc "Revalidates native staff before inference; plans and proposals never grant tools."
  use BeamWeaver.Agent.Middleware
  alias AgenticAssistantPlatformVe.AgentRuntime.Admission
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Authorization
  alias BeamWeaver.Core.Message
  @impl true
  def before_model(_, _, %{context: %{lease: lease}}) do
    with {:ok, run} <- Admission.with_lease(lease, fn run, _ -> run end),
         {:ok, _} <- Authorization.for_run(run) do
      nil
    else
      _ -> {:error, :admin_authorization_required}
    end
  end

  def before_model(_, _, _), do: {:error, :admin_authorization_required}

  @impl true
  def after_model(_, %{messages: messages}, _) do
    case List.last(messages) do
      %Message{tool_calls: calls} ->
        writes = Enum.count(calls, &(&1.name == "update_resource"))
        if writes == 0 or length(calls) == 1, do: nil, else: {:error, :parallel_write_unavailable}

      _ ->
        nil
    end
  end
end
