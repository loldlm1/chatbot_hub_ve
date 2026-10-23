defmodule AgenticAssistantPlatformVe.Repo.Migrations.HardenAgentFinancialInvariants do
  use Ecto.Migration

  def change do
    create constraint(:agent_allowance_buckets, :agent_allowance_month_start,
             check: "EXTRACT(DAY FROM period) = 1"
           )

    create constraint(:agent_fallback_reservations, :agent_reservation_consistency,
             check: """
             (status = 'held' AND actual_micros IS NULL) OR
             (status = 'settled' AND actual_micros IS NOT NULL AND encrypted_credentials IS NULL) OR
             (status = 'released' AND actual_micros IS NULL AND encrypted_credentials IS NULL)
             """
           )
  end
end
