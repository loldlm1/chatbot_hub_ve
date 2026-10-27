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

  defp store_path(store), do: "/owner/stores/" <> URI.encode_www_form(store.public_id)

  defp form_value(form, section, field, fallback \\ "") do
    if form["section"] == section do
      Map.get(form["values"] || %{}, field, fallback)
    else
      fallback
    end
  end

  defp form_section?(form, section), do: form["section"] == section

  defp profile_text(value) when is_list(value), do: Enum.join(value, "\n")
  defp profile_text(nil), do: ""
  defp profile_text(value), do: value

  defp expertise_fields do
    [
      {:customer_segments, "Customer groups", "Who shops here and how much guidance they need."},
      {:jobs_to_be_done, "Customer goals", "The outcomes customers usually want to achieve."},
      {:language_guidance, "Language guidance",
       "Regional wording and common customer terminology."},
      {:selection_dimensions, "Selection priorities",
       "What matters when comparing suitable products."},
      {:disambiguation_policy, "When to ask a question",
       "Which missing details need clarification."},
      {:niche_boundaries, "Store boundaries", "Unsupported claims and assumptions to avoid."}
    ]
  end

  defp label(nil), do: "Unavailable"
  defp label("oauth"), do: "OAuth"
  defp label("api_key"), do: "API key"
  defp label(value) when is_atom(value), do: value |> Atom.to_string() |> label()

  defp label(value) when is_binary(value),
    do: value |> String.replace("_", " ") |> String.capitalize()

  defp exact(nil), do: "Unavailable"
  defp exact(value), do: to_string(value)

  defp timestamp(nil), do: "Unavailable"

  defp timestamp(%DateTime{} = value) do
    value |> DateTime.shift_zone!("Etc/UTC") |> Calendar.strftime("%d %b %Y, %H:%M UTC")
  end

  defp timestamp(value), do: to_string(value)

  defp purpose_label("widget_chat"), do: "Shopper chat"
  defp purpose_label("catalog_read"), do: "Catalog search"
  defp purpose_label("catalog_events"), do: "Catalog events"
  defp purpose_label(value), do: label(value)

  defp provider_label("openai"), do: "OpenAI"
  defp provider_label("openai_codex"), do: "OpenAI Codex"
  defp provider_label("openrouter"), do: "OpenRouter"
  defp provider_label(value), do: label(value)

  defp filter_value(filters, field) do
    Map.get(filters, field, Map.get(filters, Atom.to_string(field), "")) || ""
  end

  defp setup_page_path(store, keys_cursor, origins_cursor, anchor) do
    query =
      %{"keys_cursor" => keys_cursor, "origins_cursor" => origins_cursor}
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> URI.encode_query()

    store_path(store) <> "/setup?" <> query <> "#" <> anchor
  end

  defp activity_page_path(store, filters, request_cursor, audit_cursor, anchor) do
    query =
      Map.new([:status, :purpose, :from, :to], fn field ->
        {Atom.to_string(field), filter_value(filters, field)}
      end)
      |> Map.merge(%{"cursor" => request_cursor, "audit_cursor" => audit_cursor})
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> URI.encode_query()

    store_path(store) <> "/activity?" <> query <> "#" <> anchor
  end
end
