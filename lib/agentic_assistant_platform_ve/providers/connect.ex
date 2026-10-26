defmodule AgenticAssistantPlatformVe.Providers.Connect do
  @moduledoc "Private local credential import; preserves its source until verified recovery."
  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Credentials, OAuthRefresh}

  def run(scope, attrs, source, opts \\ []) do
    with :ok <- private_vault(),
         {:ok, credentials} <- read_source(scope, attrs, source),
         {:ok, connection} <- persist(scope, attrs, credentials, opts[:reconnect]) do
      if connection.auth_mode == "oauth" do
        OAuthRefresh.refresh(scope, connection.id, Keyword.put(opts, :force, true))
      else
        {:ok, connection}
      end
    end
  rescue
    _ -> {:error, :connection_unavailable}
  catch
    _, _ -> {:error, :connection_unavailable}
  end

  @doc "Checks the actual running cipher, rather than an environment value changed after boot."
  def private_vault do
    with {:ok, config} <- Cloak.Vault.read_config(AgenticAssistantPlatformVe.Vault.Config),
         {Cloak.Ciphers.AES.GCM, cipher} <- config[:ciphers][:default],
         key when is_binary(key) and byte_size(key) == 32 <- cipher[:key],
         false <- key == :binary.copy(<<0>>, 32) do
      :ok
    else
      _ -> {:error, :private_vault_key_required}
    end
  rescue
    _ -> {:error, :private_vault_key_required}
  end

  @doc "Owner-private local CLI input, with the same bounds and path checks as credential import."
  def read_private_source(path), do: private_file(path)

  defp persist(scope, attrs, credentials, nil), do: Providers.connect(scope, attrs, credentials)

  defp persist(scope, attrs, credentials, id),
    do: Providers.reconnect(scope, id, attrs, credentials)

  defp read_source(scope, attrs, {:file, path, format}) do
    with {:ok, data} <- private_file(path),
         {:ok, payload} <- Jason.decode(data),
         {:ok, credentials} <- source_credentials(payload, scope, format),
         do: Credentials.normalize(attrs.auth_mode, credentials)
  end

  defp read_source(_scope, %{auth_mode: "api_key"}, {:env, name})
       when name in ["OPENROUTER_API_KEY", "OPENAI_API_KEY"] do
    Credentials.normalize("api_key", %{api_key: System.get_env(name)})
  end

  defp read_source(_, _, _), do: {:error, :invalid_credentials}

  defp source_credentials(
         %{"tenant_public_id" => tenant, "credentials" => credentials},
         scope,
         :json
       )
       when tenant == scope.tenant_public_id, do: {:ok, credentials}

  # Only a dedicated one-off login file is accepted by the CLI's explicit
  # --dedicated-source option. Never use an active personal CLI refresh authority.
  defp source_credentials(%{"tokens" => tokens}, _scope, :codex) when is_map(tokens) do
    access = tokens["access_token"]
    account = ReqLLM.Providers.OpenAICodex.account_id_from_token(access)

    with true <- is_binary(account) and account == tokens["account_id"],
         [_, payload, _] <- String.split(access, "."),
         {:ok, decoded} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"exp" => expires}} when is_integer(expires) <- Jason.decode(decoded),
         {:ok, expiry} <- DateTime.from_unix(expires),
         :gt <- DateTime.compare(expiry, DateTime.utc_now()) do
      {:ok,
       %{
         access_token: access,
         refresh_token: tokens["refresh_token"],
         account_id: account,
         expires_at: expiry
       }}
    else
      _ -> {:error, :invalid_credentials}
    end
  end

  defp source_credentials(_, _, _), do: {:error, :invalid_credentials}

  defp private_file(path) when is_binary(path) do
    with true <- Path.type(path) == :absolute,
         path = Path.expand(path),
         {root, 0} <- System.cmd("git", ["rev-parse", "--show-toplevel"], stderr_to_stdout: true),
         false <- String.starts_with?(path, String.trim(root) <> "/"),
         true <- directory_chain?(Path.dirname(path)),
         {uid, 0} <- System.cmd("id", ["-u"]),
         uid = String.to_integer(String.trim(uid)),
         {:ok, %{type: :directory, uid: ^uid, mode: directory_mode}} <-
           File.lstat(Path.dirname(path)),
         true <- Bitwise.band(directory_mode, 0o077) == 0,
         {:ok, %{type: :regular, uid: ^uid, mode: mode, size: size}} <- File.lstat(path),
         true <- Bitwise.band(mode, 0o077) == 0 and size <= 65_536 do
      read_private_file(path)
    else
      _ -> {:error, :private_source_required}
    end
  end

  defp private_file(_), do: {:error, :private_source_required}

  # Local CLI only: caller verified actual repository exclusion, owned 0700
  # parent, no symlink ancestors, regular owned 0600 source and bounded size.
  # Read at most 64KiB even if the trusted owner changes the file concurrently.
  # sobelow_skip ["Traversal.FileModule"]
  defp read_private_file(path) do
    case File.open(path, [:read, :binary], fn io -> IO.binread(io, 65_537) end) do
      {:ok, data} when is_binary(data) and byte_size(data) <= 65_536 -> {:ok, data}
      _ -> {:error, :private_source_required}
    end
  end

  defp directory_chain?(path) do
    path
    |> Path.split()
    |> Enum.scan(fn part, prefix -> Path.join(prefix, part) end)
    |> Enum.all?(fn part -> match?({:ok, %{type: :directory}}, File.lstat(part)) end)
  end
end
