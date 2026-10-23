defmodule AgenticAssistantPlatformVe.AgentRuntime.Profiles.Admin do
  @moduledoc "Admin execution remains unavailable until native staff delegation and approval gates exist."
  def build(_lease), do: {:error, :admin_unavailable}
end
