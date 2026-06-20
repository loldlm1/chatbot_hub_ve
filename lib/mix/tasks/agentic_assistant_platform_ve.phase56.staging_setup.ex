defmodule Mix.Tasks.AgenticAssistantPlatformVe.Phase56.StagingSetup do
  use Mix.Task

  @shortdoc "Sets up the explicit Phase 56 Spree Store VE RAG/search fixture"

  @moduledoc """
  Sets up or verifies the explicit Phase 56 Spree Store VE staging fixture.

      mix agentic_assistant_platform_ve.phase56.staging_setup
      mix agentic_assistant_platform_ve.phase56.staging_setup --origin http://82.39.186.26:34159
      mix agentic_assistant_platform_ve.phase56.staging_setup --public-storefront-base-url http://82.39.186.26:34161/ve/es
      mix agentic_assistant_platform_ve.phase56.staging_setup --reveal-widget-token
      mix agentic_assistant_platform_ve.phase56.staging_setup --reveal-integration-token

  The default command does not generate or print raw tokens. Reveal flags are
  for one-time operator handoff only.
  """

  @impl true
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [
          origin: :string,
          tenant_name: :string,
          source_store_id: :string,
          base_url: :string,
          public_storefront_base_url: :string,
          runtime_env_var: :string,
          reveal_widget_token: :boolean,
          reveal_integration_token: :boolean
        ]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    opts =
      []
      |> maybe_put(:origin, opts[:origin])
      |> maybe_put(:tenant_name, opts[:tenant_name])
      |> maybe_put(:source_store_id, opts[:source_store_id])
      |> maybe_put(:base_url, opts[:base_url])
      |> maybe_put(:public_storefront_base_url, opts[:public_storefront_base_url])
      |> maybe_put(:runtime_env_var, opts[:runtime_env_var])
      |> maybe_put(:reveal_widget_token, opts[:reveal_widget_token] == true)
      |> maybe_put(:reveal_integration_token, opts[:reveal_integration_token] == true)

    opts
    |> AgenticAssistantPlatformVe.Seeds.phase56_staging_setup()
    |> AgenticAssistantPlatformVe.Seeds.print_phase56_staging_summary()
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, _key, false), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
