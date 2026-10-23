defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRunner do
  @moduledoc "One admitted native inference proves acceptance of the exact selected request settings."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Executor
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{AdmittedModel, ProofRuns}
  alias BeamWeaver.Core.{ChatModel, Message}

  @impl true
  def run(lease), do: run(lease, [])

  @doc false
  def run(lease, opts) do
    model =
      AdmittedModel.new(
        lease,
        Keyword.merge(opts, input_tokens: 6_000, max_tokens: 2_000, max_output_characters: 128)
      )

    with {:ok, _message} <-
           ChatModel.invoke(model, [Message.user("Reply briefly with OK.")], trace?: false),
         {:ok, :ok} <- ProofRuns.promote(lease) do
      {:ok, "completed"}
    else
      _ -> {:ok, "unavailable"}
    end
  end
end
