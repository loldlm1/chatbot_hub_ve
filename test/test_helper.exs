ExUnit.start(exclude: [agent_cluster: true, agent_capacity: true])

if AgenticAssistantPlatformVe.Repo.config()[:pool] == Ecto.Adapters.SQL.Sandbox do
  Ecto.Adapters.SQL.Sandbox.mode(AgenticAssistantPlatformVe.Repo, :manual)
end
