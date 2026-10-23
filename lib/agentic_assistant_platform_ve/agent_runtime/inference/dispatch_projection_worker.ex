defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.DispatchProjectionWorker do
  @moduledoc "Durable usage projection after financial commit; failures cannot undo a provider charge."
  use Oban.Worker, queue: :usage, max_attempts: 5
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Usage}
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch

  @doc false
  def enqueue!(%Dispatch{attempt: nil}), do: :ok

  def enqueue!(%Dispatch{} = dispatch) do
    version =
      :crypto.hash(:sha256, :erlang.term_to_binary(dispatch.updated_at))
      |> Base.encode16(case: :lower)

    %{"dispatch_id" => dispatch.id, "version" => version}
    |> new(
      unique: [
        period: 86_400,
        keys: [:dispatch_id, :version],
        states: [:available, :scheduled, :executing, :retryable, :completed]
      ]
    )
    |> Oban.insert!()

    :ok
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"dispatch_id" => id}}) do
    with {:ok, uuid} <- Ecto.UUID.cast(id) do
      Repo.transaction(fn ->
        dispatch =
          Repo.one(from(d in Dispatch, where: d.id == ^uuid, lock: "FOR UPDATE"), log: false)

        if dispatch && dispatch.attempt do
          case Usage.record_agent_dispatch(dispatch) do
            {:ok, %Usage.Event{} = event} ->
              case Usage.rollup_tenant_date(event.tenant_id, DateTime.to_date(event.occurred_at)) do
                {:ok, _} -> :ok
                _ -> Repo.rollback(:usage_projection_unavailable)
              end

            {:ok, :skipped} ->
              :ok

            _ ->
              Repo.rollback(:usage_projection_unavailable)
          end
        end
      end)
      |> case do
        {:ok, _} -> :ok
        {:error, _} -> {:error, :usage_projection_unavailable}
      end
    else
      _ -> {:cancel, :invalid_dispatch_identifier}
    end
  rescue
    _ -> {:error, :usage_projection_unavailable}
  end
end
