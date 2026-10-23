defmodule AgenticAssistantPlatformVe.AgentRuntime.Limits do
  @moduledoc "Server-owned operational bounds, shared by every runtime caller."
  @defaults [
    enabled: false,
    store_roots: 50,
    admin_roots: 5,
    store_scope_roots: 5,
    admin_scope_roots: 1,
    queue_roots: 100,
    account_provider_slots: 2,
    provider_slots: 55,
    non_admin_provider_slots: 50,
    admin_provider_slots: 5,
    background_slots: 2,
    lease_ms: 15_000,
    heartbeat_ms: 5_000,
    approval_ms: 900_000,
    recovery_limit: 100
  ]

  def get(key), do: Keyword.get(config(), key, Keyword.fetch!(@defaults, key))
  def enabled?, do: Keyword.get(config(), :enabled, false) == true
  def queue_ms("storefront"), do: 30_000
  def queue_ms("admin"), do: 120_000
  def active_ms("storefront"), do: 90_000
  def active_ms("admin"), do: 600_000
  def calls("storefront"), do: 6
  def calls("admin"), do: 24
  def tools("storefront"), do: 8
  def tools("admin"), do: 40
  def children("storefront"), do: 0
  def children("admin"), do: 2

  defp config, do: Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
end
