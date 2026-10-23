defmodule AgenticAssistantPlatformVe.AgentRuntime.ProfileVersion do
  @moduledoc "Immutable built-in profile identities; saved artifacts never select runtime capabilities."
  def current("storefront"), do: 1
  def current("admin"), do: 1
  def current(_), do: nil
  def supported?(%{profile: "storefront", profile_version: 1, purpose: "chat"}), do: true
  def supported?(_), do: false
end
