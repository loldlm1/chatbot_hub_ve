defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ChildHost do
  @moduledoc "Native BeamWeaver host backed by durable depth-one read-only application runs."
  @behaviour BeamWeaver.Agent.Subagent.Host
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{ChildBinding, Content, Message}
  alias BeamWeaver.Agent.Subagent.Host.{Handle, Proposal, Result}
  defstruct []

  @impl true
  def admit_child(_, %Proposal{type: "read_only", mode: :foreground} = proposal, %{
        context: %{lease: lease},
        task_id: task_id,
        step: step
      })
      when is_binary(task_id) and is_integer(step) and step >= 0 do
    result =
      Admission.with_lease(lease, fn run, _now ->
        unless run.profile == "admin" and is_nil(run.parent_id) and
                 is_binary(proposal.task) and byte_size(proposal.task) in 1..8000 and
                 String.valid?(proposal.task),
               do: Repo.rollback(:child_unavailable)

        task_digest = digest({task_id, step, proposal.correlation_id})
        input_digest = digest({proposal.type, proposal.task})

        binding =
          Repo.get_by(ChildBinding, [parent_id: run.id, task_digest: task_digest], log: false)

        child_id =
          case binding do
            %ChildBinding{input_digest: ^input_digest, child_id: id} ->
              id

            %ChildBinding{} ->
              Repo.rollback(:child_unavailable)

            nil ->
              child =
                case AgentRuntime.enqueue_child(lease) do
                  {:ok, child} -> child
                  _ -> Repo.rollback(:child_unavailable)
                end

              Repo.insert!(
                %ChildBinding{
                  parent_id: run.id,
                  child_id: child.id,
                  task_digest: task_digest,
                  input_digest: input_digest
                },
                log: false
              )

              Repo.insert!(
                %Message{
                  conversation_id: run.admin_conversation_id,
                  run_id: child.id,
                  role: "user",
                  encrypted_content: Content.scrub(proposal.task),
                  content_expires_at: run.content_expires_at
                },
                log: false
              )

              child.id
          end

        %Handle{id: child_id, mode: :foreground}
      end)

    case result do
      {:ok, handle} -> {:ok, handle}
      _ -> {:error, :child_unavailable}
    end
  end

  def admit_child(_, _, _), do: {:error, :child_unavailable}

  @impl true
  def child_result(_, %Handle{mode: :foreground} = handle, %{context: %{lease: lease}}),
    do: await(handle, lease)

  def child_result(_, _, _), do: {:error, :child_unavailable}

  defp await(handle, lease) do
    result =
      Admission.with_lease(lease, fn parent, now ->
        child =
          Repo.one(
            from(r in Run,
              where:
                r.id == ^handle.id and r.parent_id == ^parent.id and
                  r.root_id == ^parent.root_id and r.tenant_id == ^parent.tenant_id
            ),
            log: false
          ) || Repo.rollback(:child_unavailable)

        if child.status == "completed" do
          message =
            Repo.one(
              from(m in Message,
                where:
                  m.run_id == ^child.id and m.role == "assistant" and m.content_expires_at > ^now and
                    not is_nil(m.encrypted_content),
                order_by: [desc: m.inserted_at],
                limit: 1
              ),
              log: false
            )

          unless message, do: Repo.rollback(:child_unavailable)

          AgenticAssistantPlatformVe.AgentRuntime.ContentLifetime.bind!(
            parent,
            [message.content_expires_at],
            now
          )

          %Result{
            handle_id: handle.id,
            outcome: :completed,
            content: message && message.encrypted_content
          }
        else
          if child.status in ["queued", "running"],
            do: :waiting,
            else: %Result{
              handle_id: handle.id,
              outcome: :failed,
              content: "Read-only research unavailable."
            }
        end
      end)

    case result do
      {:ok, :waiting} ->
        Process.sleep(50)
        await(handle, lease)

      {:ok, result} ->
        {:ok, result}

      _ ->
        {:error, :child_unavailable}
    end
  end

  defp digest(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
