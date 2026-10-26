defmodule AgenticAssistantPlatformVe.Seeds do
  @moduledoc "Empty bootstrap: tenants and provider authority require explicit scoped operations."

  def run(_opts \\ []), do: %{status: :empty}

  def print_summary(%{status: :empty}) do
    IO.puts(
      "No application data seeded. Use mix assistant.bootstrap for explicit local QA setup."
    )

    :ok
  end
end
