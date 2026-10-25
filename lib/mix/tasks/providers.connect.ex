defmodule Mix.Tasks.Providers.Connect do
  use Mix.Task
  @shortdoc "Imports one dedicated tenant provider connection from private storage"
  @moduledoc """
  Requires --tenant-public-id, --role primary|fallback, --auth-mode oauth|api_key,
  --model, and one --credential-file or --credential-env. Tokens are never args.

  JSON source: tenant_public_id plus credentials (api_key, or access_token,
  refresh_token, account_id and expires_at). --format codex additionally requires
  --dedicated-source: use only an isolated one-off login, never active personal
  CLI auth. OAuth import always verifies a real refresh; retain the private source
  until success and encrypted recovery are verified. --reconnect accepts an
  existing connection ID. An OpenRouter fallback defaults disabled.

  Sources must be owner-private and outside Git; the running Vault needs a
  non-default persistent key. Errors print closed classifications only.
  """

  @impl true
  def run(args) do
    {opts, rest, invalid} =
      OptionParser.parse(args,
        strict: [
          tenant_public_id: :string,
          role: :string,
          auth_mode: :string,
          model: :string,
          credential_file: :string,
          credential_env: :string,
          format: :string,
          dedicated_source: :boolean,
          reconnect: :string
        ]
      )

    format = opts[:format] || "json"

    if rest != [] or invalid != [] or
         Enum.any?([:tenant_public_id, :role, :auth_mode, :model], &(not is_binary(opts[&1]))) or
         not (is_binary(opts[:credential_file]) != is_binary(opts[:credential_env])) or
         format not in ["json", "codex"] or
         (format == "codex" and opts[:dedicated_source] != true) do
      Mix.raise(
        "Invalid connect options; see mix help providers.connect. Never pass tokens as arguments."
      )
    end

    Mix.Task.run("app.start")
    alias AgenticAssistantPlatformVe.{Providers, Tenants}

    source =
      if opts[:credential_file],
        do: {:file, opts[:credential_file], if(format == "codex", do: :codex, else: :json)},
        else: {:env, opts[:credential_env]}

    attrs = opts |> Keyword.take([:role, :auth_mode, :model]) |> Map.new()

    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(opts[:tenant_public_id]),
         {:ok, connection} <-
           Providers.Connect.run(scope, attrs, source, reconnect: opts[:reconnect]) do
      Mix.shell().info(Jason.encode!(connection))
    else
      {:error, reason} when is_atom(reason) -> Mix.raise("Connection refused: #{reason}")
      _ -> Mix.raise("Connection unavailable")
    end
  end
end
