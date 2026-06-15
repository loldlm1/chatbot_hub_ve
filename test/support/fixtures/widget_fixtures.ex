defmodule AgenticAssistantPlatformVe.WidgetFixtures do
  alias AgenticAssistantPlatformVe.Widget

  def widget_settings_fixture(scope, attrs \\ %{}) do
    attrs = Map.new(attrs)

    {:ok, settings} =
      scope
      |> Widget.get_or_create_settings()
      |> then(fn {:ok, settings} ->
        Widget.update_settings(scope, settings, attrs)
      end)

    settings
  end
end
