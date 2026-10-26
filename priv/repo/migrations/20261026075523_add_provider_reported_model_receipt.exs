defmodule AgenticAssistantPlatformVe.Repo.Migrations.AddProviderReportedModelReceipt do
  use Ecto.Migration

  def change do
    execute("SET LOCAL lock_timeout = '5s'", "SET LOCAL lock_timeout = '5s'")

    alter table(:assistant_run_requests) do
      add :actual_model, :string, size: 160
    end

    create constraint(:assistant_run_requests, :assistant_request_actual_model,
             check:
               "actual_model IS NULL OR actual_model ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,159}$'"
           )
  end
end
