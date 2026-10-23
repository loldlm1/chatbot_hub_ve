defmodule AgenticAssistantPlatformVe.AgentRuntime.StorefrontPrompt do
  @moduledoc "Current scoped memory and transcript composition without legacy workflow layers."
  alias AgenticAssistantPlatformVe.{AgentMemory.ContextAssembler, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{AssistantVoice, MessageStore, TenantExpertise}
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias BeamWeaver.Core.Message

  def messages(current, turn, lease \\ nil) do
    with history when is_list(history) <-
           MessageStore.list_recent(current.scope, current.session, limit: 12) do
      latest = turn.user_message
      history = Enum.filter(history, &(&1.sequence <= latest.sequence))

      with :ok <- bind_expiries(lease, Enum.map([latest | history], & &1.retention_until)),
           do: compose(current, latest, history, lease)
    end
  end

  defp bind_expiries(lease, expiries) do
    now = DateTime.utc_now()

    if Enum.any?(expiries, &(match?(%DateTime{}, &1) and DateTime.compare(&1, now) != :gt)) do
      {:error, :content_expired}
    else
      if lease do
        case AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.bind(lease, expiries) do
          {:ok, _} -> :ok
          error -> error
        end
      else
        :ok
      end
    end
  end

  defp compose(%{scope: %Scope{} = scope, session: session}, latest, history, lease) do
    with {:ok, assembled} <-
           ContextAssembler.assemble(scope, session, history,
             phase: :final_answer,
             latest_message: latest,
             max_context_tokens: 400
           ),
         :ok <- bind_assembled(lease, scope, assembled) do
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
  defp compose(_current, latest, history, _lease) do
    messages =
      history
      |> Enum.reject(&(&1.id == latest.id))
      |> Enum.take(-4)
      |> Enum.map(&Message.new!(String.to_existing_atom(&1.role), &1.content_redacted))

    {:ok,
     [Message.system(AssistantVoice.final_answer()) | messages] ++
       [Message.user(latest.content_redacted)]}
  end

  defp bind_assembled(nil, _scope, assembled),
    do: bind_expiries(nil, Enum.map(assembled.raw_sources, & &1.expires_at))

  defp bind_assembled(lease, scope, assembled) do
    case AgenticAssistantPlatformVe.AgentRuntime.Admission.with_lease(lease, fn run, now ->
           if assembled.raw_sources != [] do
             AgenticAssistantPlatformVe.AgentMemory.SourceEligibility.lock!(
               scope,
               assembled.memory_session,
               assembled.raw_sources
             )
           end

           AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.bind!(
             run,
             Enum.map(assembled.raw_sources, & &1.expires_at),
             now
           )
         end) do
      {:ok, _} -> :ok
      error -> error
    end
  end
end
