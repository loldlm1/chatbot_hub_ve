defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ReconciliationWorker do
  @moduledoc "Reconciles unknown liabilities without admitting new inference or changing account identity."
  use Oban.Worker,
    queue: :usage,
    max_attempts: 6,
    unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]]

  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Admission

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Dispatch,
    GenerationAccounting,
    Pricing,
    Reservation
  }

  defmodule Claim do
    @moduledoc false
    @derive {Inspect, only: [:dispatch_id]}
    defstruct [:dispatch_id, :auth_version, :generation_id, :credentials]
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"dispatch_id" => id}}), do: reconcile(id)

  @doc false
  def enqueue!(%Dispatch{status: "unknown", provider: "openrouter", generation_id: id} = dispatch)
      when is_binary(id) do
    if Repo.exists?(
         from(r in Reservation,
           where:
             r.dispatch_id == ^dispatch.id and r.status == "held" and
               not is_nil(r.encrypted_credentials)
         ),
         log: false
       ),
       do: %{dispatch_id: dispatch.id} |> new() |> Oban.insert!()

    :ok
  end

  def enqueue!(_), do: :ok

  @doc false
  def reconcile(id, client \\ GenerationAccounting) do
    with {:ok, claim} <- snapshot(id) do
      if claim do
        case client.fetch(claim.credentials, claim.generation_id) do
          {:ok, %{id: generation, cost: cost}} when generation == claim.generation_id ->
            complete(claim, cost)

          {:error, :reauthorization_required} ->
            {:cancel, :accounting_reauthorization_required}

          _ ->
            {:error, :accounting_pending}
        end
      else
        :ok
      end
    end
  rescue
    _ -> {:error, :accounting_pending}
  catch
    :exit, _ -> {:error, :accounting_pending}
  end

  defp snapshot(id) do
    Admission.transaction(fn _ ->
      dispatch = Repo.get(Dispatch, id, log: false)
      reservation = Repo.get(Reservation, id, log: false)

      if dispatch && reservation && dispatch.status == "unknown" &&
           dispatch.provider == "openrouter" &&
           dispatch.generation_id && reservation.status == "held" &&
           reservation.encrypted_credentials do
        %Claim{
          dispatch_id: id,
          auth_version: dispatch.auth_version,
          generation_id: dispatch.generation_id,
          credentials: Jason.decode!(reservation.encrypted_credentials)
        }
      end
    end)
  end

  defp complete(claim, cost) do
    with {:ok, actual} <- Pricing.cost_micros(cost),
         {:ok, outcome} <-
           Admission.transaction(fn _ ->
             dispatch = Repo.get!(Dispatch, claim.dispatch_id, log: false)

             unless dispatch.auth_version == claim.auth_version and
                      dispatch.generation_id == claim.generation_id,
                    do: Repo.rollback(:accounting_claim_changed)

             outcome = Allowances.settle!(dispatch.id, actual, :authoritative)

             attrs =
               case outcome do
                 :ok -> [status: "finished"]
                 :qualification_breach -> [status: "finished", outcome: "ineligible"]
                 :conflict -> [status: "unknown", outcome: "ineligible"]
               end

             updated = dispatch |> Ecto.Changeset.change(attrs) |> Repo.update!(log: false)
             AgenticAssistantPlatformVe.AgentRuntime.Inference.Settlement.record_usage!(updated)
             outcome
           end) do
      if outcome == :conflict, do: {:error, :accounting_pending}, else: :ok
    else
      _ -> {:error, :accounting_pending}
    end
  end
end
