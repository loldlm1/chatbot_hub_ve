defmodule AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt do
  @moduledoc "Current scoped memory and transcript composition without legacy workflow layers."
  alias AgenticAssistantPlatformVe.{AgentMemory.ContextAssembler, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{AssistantVoice, MessageStore, TenantExpertise}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias BeamWeaver.Core.Message

  def messages(current, turn) do
    with history when is_list(history) <-
           MessageStore.list_recent(current.scope, current.session, limit: 12) do
      latest = turn.user_message
      compose(current, latest, Enum.filter(history, &(&1.sequence <= latest.sequence)))
    end
  end

  defp compose(%{scope: %Scope{} = scope, session: session}, latest, history) do
    with {:ok, assembled} <-
           ContextAssembler.assemble(scope, session, history,
             phase: :final_answer,
             latest_message: latest,
             max_context_tokens: 400
           ) do
      expertise =
        TenantExpertise.compile(Tenants.get_assistant_profile(scope), character_budget: 600)

      notes =
        [AssistantVoice.final_answer(), expertise] |> Enum.reject(&is_nil/1) |> Enum.join("\n")

      memory =
        Enum.map(assembled.messages, fn message ->
          protected = message.metadata["context_layer"] != "recent_transcript"

          Message.new!(String.to_existing_atom(message.role), message.content,
            metadata: %{native_memory: protected}
          )
        end)

      {:ok, [Message.system(notes) | memory] ++ [Message.user(latest.content_redacted)]}
    end
  end

  # Organization knowledge membership never grants access to a member's accepted memory.
  defp compose(_current, latest, history) do
    messages =
      history
      |> Enum.reject(&(&1.id == latest.id))
      |> Enum.take(-4)
      |> Enum.map(&Message.new!(String.to_existing_atom(&1.role), &1.content_redacted))

    {:ok,
     [Message.system(AssistantVoice.final_answer()) | messages] ++
       [Message.user(latest.content_redacted)]}
  end
end
