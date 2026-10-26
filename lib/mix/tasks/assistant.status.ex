defmodule Mix.Tasks.Assistant.Status do
  use Mix.Task
  @shortdoc "Reports safe tenant connection status and actual quota capability"
  @moduledoc "Use --tenant-public-id. Performs no inference, refresh, quota probe or reset."

  @impl true
  def run(args) do
    {opts, rest, invalid} = OptionParser.parse(args, strict: [tenant_public_id: :string])

    if rest != [] or invalid != [] or not is_binary(opts[:tenant_public_id]),
      do: Mix.raise("Required: --tenant-public-id")

    Mix.Task.run("app.start")
    alias AgenticAssistantPlatformVe.{Providers, Tenants}

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(opts[:tenant_public_id]) do
      Mix.shell().info(
        Jason.encode!(%{connections: Providers.list(scope), quota: Providers.OAuthQuota.status()})
      )
    else
      _ -> Mix.raise("Tenant unavailable")
    end
  end
end
