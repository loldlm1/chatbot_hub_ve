defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.EffectReconciliation do
  @moduledoc "Current native operation permission plus immutable native receipts; never redispatch."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Run

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Authorization,
    Client,
    Effect,
    EffectLedger,
    StaffSession
  }

  def reconcile(ref, effect_id, opts \\ []) do
    with {:ok, id} <- Ecto.UUID.cast(effect_id),
         {:ok, authority} <- Authorization.check(ref, opts),
         true <- Authorization.permits?(authority, ["read_stock", "write_settings"]),
         %Effect{} = effect <-
           Repo.one(
             from(e in Effect,
               join: r in Run,
               on: e.root_id == r.id,
               join: s in StaffSession,
               on: s.id == r.admin_session_id,
               where:
                 e.id == ^id and r.tenant_id == ^authority.tenant_id and
                   s.integration_id == ^authority.integration.id and
                   s.store_id == ^authority.store_id,
               select: e
             ),
             log: false
           ),
         {:ok, %{"operation_id" => operation_id} = receipt} <-
           Client.request(
             authority.integration,
             :receipt,
             {authority.delegation_id, effect.operation_id},
             %{},
             authority.bearer,
             opts
           ),
         true <- operation_id == effect.operation_id do
      if receipt["outcome"] in ["applied", "confirmed_not_applied"] do
        case EffectLedger.record_native_receipt(
               effect.id,
               operation_id,
               receipt["outcome"],
               authority.integration.id,
               authority.store_id
             ) do
          {:ok, settled} -> {:ok, %{id: settled.id, status: settled.status}}
          _ -> {:error, :invalid_effect_evidence}
        end
      else
        EffectLedger.unknown(effect.id)
        {:ok, %{id: effect.id, status: "unknown"}}
      end
    else
      _ -> {:error, :effect_reconciliation_unavailable}
    end
  end
end
