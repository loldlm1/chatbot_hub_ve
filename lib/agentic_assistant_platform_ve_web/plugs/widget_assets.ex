defmodule AgenticAssistantPlatformVeWeb.Plugs.WidgetAssets do
  @moduledoc "Anonymous CORS reads of the secret-free native v2 widget assets only."
  def init(opts), do: opts

  def call(conn, _) do
    Plug.Static.call(
      conn,
      Plug.Static.init(
        at: "/assets/widget/v2",
        from: {:agentic_assistant_platform_ve, "priv/static/assets/widget/v2"},
        only:
          ~w(index.js view.js state.js types.js transport.js public_transport.js owner_transport.js placement.js locales.js widget.css),
        headers: [
          {"access-control-allow-origin", "*"},
          {"cross-origin-resource-policy", "cross-origin"},
          {"x-content-type-options", "nosniff"}
        ],
        cache_control_for_etags: "public, max-age=0, must-revalidate"
      )
    )
  end
end
