defmodule AgenticAssistantPlatformVeWeb.OwnerHTML do
  @moduledoc "Escaped native owner presentation; receives closed controller projections."

  import Phoenix.Template, only: [embed_templates: 1]

  embed_templates "owner_html/*"

  defp status_class("active"), do: "owner-status--active"
  defp status_class("suspended"), do: "owner-status--suspended"
  defp status_class(_), do: "owner-status--disabled"

  defp status_label("active"), do: "Active"
  defp status_label("disabled"), do: "Disabled"
  defp status_label("suspended"), do: "Suspended"
  defp status_label(_), do: "Unavailable"

  defp stores_page_path(query, cursor) do
    "/owner/stores?" <> URI.encode_query(%{"q" => query, "cursor" => cursor})
  end
end
