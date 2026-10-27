unless Mix.env() == :test, do: Mix.raise("Owner/widget QA requires MIX_ENV=test")

path = System.fetch_env!("OWNER_WIDGET_QA_CONFIG") |> Path.expand()
root = File.cwd!()
parent = Path.dirname(path)
{:ok, %{type: :directory, mode: mode}} = File.lstat(parent)

unless Bitwise.band(mode, 0o077) == 0 and not String.starts_with?(path, root <> "/") and
         not File.exists?(path),
       do: Mix.raise("Absent private external fixture required")

partition = System.fetch_env!("MIX_TEST_PARTITION")

unless Regex.match?(~r/\A_frontend_[a-z0-9_]+\z/, partition),
  do: Mix.raise("Owned frontend test partition required")

port = String.to_integer(System.get_env("OWNER_WIDGET_QA_PORT", "4097"))
unless port in 1024..65535, do: Mix.raise("Invalid loopback port")
origin = "http://127.0.0.1:#{port}"
endpoint = AgenticAssistantPlatformVeWeb.Endpoint
config = Application.get_env(:agentic_assistant_platform_ve, endpoint)

Application.put_env(
  :agentic_assistant_platform_ve,
  endpoint,
  Keyword.merge(config,
    server: true,
    http: [ip: {127, 0, 0, 1}, port: port],
    url: [scheme: "http", host: "127.0.0.1", port: port]
  )
)

Application.put_env(
  :agentic_assistant_platform_ve,
  Oban,
  Application.get_env(:agentic_assistant_platform_ve, Oban)
  |> Keyword.put(:testing, :manual)
  |> Keyword.put(:plugins, false)
)

observer = self()

guarded_builder = fn _ ->
  send(observer, :owner_qa_model_builder_called)
  {:error, :qa_model_loading_forbidden}
end

rag = Application.get_env(:agentic_assistant_platform_ve, :rag, [])

bumblebee =
  Keyword.get(rag, :bumblebee, [])
  |> Keyword.merge(enabled: false, serving_builder: guarded_builder)

Application.put_env(
  :agentic_assistant_platform_ve,
  :rag,
  rag |> Keyword.put(:embedding_provider, :local) |> Keyword.put(:bumblebee, bumblebee)
)

{:ok, _} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)
{:ok, _} = Application.ensure_all_started(:agentic_assistant_platform_ve)

receive do
  :owner_qa_model_builder_called -> Mix.raise("Offline QA entered model serving")
after
  0 -> :ok
end

Ecto.Adapters.SQL.Sandbox.mode(AgenticAssistantPlatformVe.Repo, :auto)

alias AgenticAssistantPlatformVe.{Accounts, Tenants}
unique = :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
password = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
{:ok, owner} = Accounts.create_user(%{email: "owner-#{unique}@example.test", password: password})
{:ok, tenant} = Tenants.create_tenant(%{name: "Companion demo store"})
{:ok, _} = Tenants.add_origin(Tenants.scope_for_tenant(tenant), %{origin: origin})

fixture = %{
  origin: origin,
  owner: %{email: owner.email, password: password},
  tenant: %{public_id: tenant.public_id, name: tenant.name}
}

{:ok, file} = File.open(path, [:write, :exclusive, :binary])
:ok = File.chmod(path, 0o600)
:ok = IO.binwrite(file, Jason.encode!(fixture))
:ok = File.close(file)
IO.puts("Owner/widget loopback QA ready")
