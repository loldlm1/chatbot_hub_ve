defmodule Mix.Tasks.Chat.Memory.Repair do
  use Mix.Task

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Tenants

  @shortdoc "Repairs deterministic chat session memory from retained redacted audit data"
  @requirements ["app.start"]

  @impl Mix.Task
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [tenant_public_id: :string, session_public_id: :string, execute: :boolean],
        aliases: [t: :tenant_public_id, s: :session_public_id]
      )

    tenant_public_id =
      Keyword.get(opts, :tenant_public_id) || Mix.raise("Pass --tenant-public-id")

    session_public_id =
      Keyword.get(opts, :session_public_id) || Mix.raise("Pass --session-public-id")

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         %ChatbotHubVe.Chat.Session{} = session <-
           Chat.get_session_by_public_id(scope, session_public_id) do
      if Keyword.get(opts, :execute, false) do
        repair(scope, session)
      else
        Mix.shell().info("dry_run=true")
        Mix.shell().info("tenant_public_id=#{tenant_public_id}")
        Mix.shell().info("session_public_id=#{session_public_id}")
        Mix.shell().info("pass --execute to rebuild deterministic memory")
      end
    else
      nil -> Mix.raise("chat session not found")
      {:error, :not_found} -> Mix.raise("tenant not found")
      {:error, reason} -> Mix.raise("memory repair failed: #{inspect(reason)}")
    end
  end

  defp repair(scope, session) do
    case Chat.repair_session_memory(scope, session) do
      {:ok, memory} ->
        Mix.shell().info("memory_repaired=true")
        Mix.shell().info("session_public_id=#{session.public_id}")
        Mix.shell().info("normalized_intent=#{memory.normalized_intent || "-"}")
        Mix.shell().info("products_discussed=#{length(memory.products_discussed || [])}")
        Mix.shell().info("negative_findings=#{length(memory.negative_catalog_findings || [])}")

      {:error, reason} ->
        Mix.raise("memory repair failed: #{inspect(reason)}")
    end
  end
end
