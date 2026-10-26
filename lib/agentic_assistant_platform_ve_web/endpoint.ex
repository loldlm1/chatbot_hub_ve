defmodule AgenticAssistantPlatformVeWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :agentic_assistant_platform_ve

  if code_reloading? do
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :agentic_assistant_platform_ve
  end

  plug AgenticAssistantPlatformVeWeb.HttpBoundary,
    plug: AgenticAssistantPlatformVeWeb.RequestPipeline
end
