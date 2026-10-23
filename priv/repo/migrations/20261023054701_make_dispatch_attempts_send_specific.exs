defmodule AgenticAssistantPlatformVe.Repo.Migrations.MakeDispatchAttemptsSendSpecific do
  use Ecto.Migration

  def change do
    alter table(:agent_provider_dispatches) do
      modify :attempt, :integer, null: true, from: {:integer, null: false}
    end

    create constraint(:agent_provider_dispatches, :agent_dispatch_attempt_consistency,
             check:
               "(status IN ('prepared','released') AND attempt IS NULL) OR (status IN ('in_flight','unknown','finished') AND attempt IS NOT NULL)"
           )
  end
end
