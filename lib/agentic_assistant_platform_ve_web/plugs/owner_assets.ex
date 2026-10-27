defmodule AgenticAssistantPlatformVeWeb.Plugs.OwnerAssets do
  @moduledoc "Serves only the new owner asset allowlist; legacy bundles remain unavailable."
  def init(opts), do: opts

  def call(conn, _) do
    options =
      Plug.Static.init(
        at: "/assets",
        from: {:agentic_assistant_platform_ve, "priv/static/assets"},
        only: ~w(owner.js owner_assistant.js owner.css tokens.css),
        headers: [{"x-content-type-options", "nosniff"}],
        cache_control_for_etags: "public, max-age=0, must-revalidate"
      )

    Plug.Static.call(conn, options)
  end
end
