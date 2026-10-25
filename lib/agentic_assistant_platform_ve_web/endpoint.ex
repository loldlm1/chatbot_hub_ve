defmodule AgenticAssistantPlatformVeWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :agentic_assistant_platform_ve

  if code_reloading? do
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :agentic_assistant_platform_ve
  end

  plug Plug.RequestId
  plug AgenticAssistantPlatformVeWeb.Plugs.DebugSession
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
  plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: Phoenix.json_library()
  plug Plug.Head
  plug AgenticAssistantPlatformVeWeb.Router
end
