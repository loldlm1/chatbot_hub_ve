defmodule AgenticAssistantPlatformVe.Chat.Runtime.FailureMetadata do
  @moduledoc """
  Public failure mapping helpers for widget turns and runtime workflow errors.
  """

  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.TurnLifecycle
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def assistant_turn_failed(reason) do
    LLMError.provider_unavailable("Assistant turn failed", %{reason: inspect(reason)})
  end

  def context_compaction_failed(%LLMError{} = error) do
    LLMError.provider_unavailable("Assistant context compaction failed", %{
      "failure_category" => "context_compaction_failed",
      "compaction_error_type" => Atom.to_string(error.type)
    })
  end

  def context_compaction_failed(reason) do
    LLMError.provider_unavailable("Assistant context compaction failed", %{
      "failure_category" => "context_compaction_failed",
      "reason" => inspect(reason)
    })
  end

  def fail_widget_turn(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with {:ok, turn} <- TurnLifecycle.fail(scope, turn, error) do
      TurnEvents.broadcast(turn, TurnEvents.failed_event(turn))
      {:error, %{turn: turn, reason: error}}
    end
  end
end
