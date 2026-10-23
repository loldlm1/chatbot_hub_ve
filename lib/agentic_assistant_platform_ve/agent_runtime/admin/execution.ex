defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Execution do
  @moduledoc "Fenced private admin messages, distinct from shopper turn/retry and retention."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Content, EffectLedger, Message}
  alias BeamWeaver.Core.Message, as: NativeMessage

  def input(lease) do
    Admission.with_lease(lease, fn run, now ->
      messages =
        from(m in Message,
          join: r in Run,
          on: m.run_id == r.id,
          where:
            m.conversation_id == ^run.admin_conversation_id and m.content_expires_at > ^now and
              not is_nil(m.encrypted_content) and m.role in ["user", "assistant"],
          order_by: [desc: m.inserted_at],
          limit: 30,
          select: m
        )

      messages =
        if run.parent_id,
          do: from(m in messages, where: m.run_id == ^run.id),
          else: from([m, r] in messages, where: is_nil(r.parent_id))

      rows = Repo.all(messages, log: false)

      run =
        AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.bind!(
          run,
          Enum.map(rows, & &1.content_expires_at),
          now
        )

      messages =
        rows
        |> Enum.reverse()
        |> Enum.map(fn m ->
          if m.role == "user",
            do: NativeMessage.user(m.encrypted_content),
            else: NativeMessage.assistant(m.encrypted_content)
        end)

      unless messages != [] and List.last(messages).role == :user,
        do: Repo.rollback(:admin_input_unavailable)

      %{
        messages: messages,
        remaining_ms: max(DateTime.diff(run.active_until, now, :millisecond), 1)
      }
    end)
  end

  def complete(lease, text) when is_binary(text) and byte_size(text) <= 256_000 do
    Admission.with_lease(lease, fn run, _now ->
      if EffectLedger.held?(run), do: Repo.rollback(:unknown_native_effect)

      if Repo.exists?(
           from(r in Run,
             where:
               r.parent_id == ^run.id and
                 r.status in ["queued", "running", "awaiting_approval", "blocked_unknown"]
           ),
           log: false
         ),
         do: Repo.rollback(:children_active)

      content = Content.scrub(text)

      unless String.valid?(content) and String.trim(content) != "",
        do: Repo.rollback(:invalid_admin_answer)

      Repo.insert!(
        %Message{
          conversation_id: run.admin_conversation_id,
          run_id: run.id,
          role: "assistant",
          encrypted_content: content,
          content_expires_at: run.content_expires_at
        },
        log: false
      )

      Admission.update!(run, %{
        status: "completed",
        fence: run.fence + 1,
        lease_token: nil,
        lease_until: nil
      })
    end)
  end
end
