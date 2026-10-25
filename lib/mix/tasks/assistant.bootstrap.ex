defmodule Mix.Tasks.Assistant.Bootstrap do
  use Mix.Task

  @shortdoc "Creates a synthetic headless QA tenant with a private one-time key handoff"
  @moduledoc """
  Run against an explicitly selected owned database after migrations:

      mix assistant.bootstrap --qa-id local-qa --name "Synthetic QA" \
        --origin http://localhost:4100 --handoff /private/directory/handoff.json \
        --sample-product

  The handoff must not exist and its parent must be owned, private and outside
  this checkout. Repeated identities and existing files fail without rotating keys.
  No workflow/model seed, embedding, sync or live provider request is performed.
  """

  @impl true
  def run(args) do
    {opts, rest, invalid} =
      OptionParser.parse(args,
        strict: [
          qa_id: :string,
          name: :string,
          origin: :string,
          handoff: :string,
          sample_product: :boolean
        ]
      )

    if rest != [] or invalid != [] or
         Enum.any?([:qa_id, :name, :origin, :handoff], &(not is_binary(opts[&1]))) do
      Mix.raise("Required: --qa-id, --name, --origin and --handoff; optional: --sample-product")
    end

    Mix.Task.run("app.start")
    attrs = opts |> Keyword.take([:qa_id, :name, :origin, :sample_product]) |> Map.new()

    case AgenticAssistantPlatformVe.Operations.BackendBootstrap.run(attrs, opts[:handoff]) do
      {:ok, result} ->
        Mix.shell().info(
          "Created synthetic tenant #{result.tenant_public_id}; keys are in the private handoff."
        )

      {:error, reason} ->
        Mix.raise("Bootstrap refused: #{reason}")
    end
  end
end
