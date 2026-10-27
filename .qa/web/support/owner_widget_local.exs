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

# This standalone fixture commits into its disposable database. Sandbox ownership
# would pin checkouts to long-lived HTTP processes and starve subsequent streams.
# ExUnit still uses its unchanged Sandbox configuration and isolation.
Application.put_env(
  :agentic_assistant_platform_ve,
  AgenticAssistantPlatformVe.Repo,
  Application.get_env(:agentic_assistant_platform_ve, AgenticAssistantPlatformVe.Repo)
  |> Keyword.put(:pool, DBConnection.ConnectionPool)
)

{:ok, _} = Application.ensure_all_started(:logger)
Logger.configure(level: :warning)
{:ok, _} = Application.ensure_all_started(:agentic_assistant_platform_ve)

receive do
  :owner_qa_model_builder_called -> Mix.raise("Offline QA entered model serving")
after
  0 -> :ok
end

alias AgenticAssistantPlatformVe.{Accounts, Tenants}
unique = :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
password = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
{:ok, owner} = Accounts.create_user(%{email: "owner-#{unique}@example.test", password: password})
{:ok, tenant} = Tenants.create_tenant(%{name: "Companion demo store"})
{:ok, _} = Tenants.add_origin(Tenants.scope_for_tenant(tenant), %{origin: origin})

extra =
  if System.get_env("OWNER_WIDGET_QA_ACCOUNTING_FIXTURES") == "1" do
    alias AgenticAssistantPlatformVe.Assistant.{Run, RunRequest}
    alias AgenticAssistantPlatformVe.Repo
    now = DateTime.utc_now()

    run =
      %Run{}
      |> Run.changeset(%{
        tenant_id: tenant.id,
        session_public_id: "chat_sess_fixture_#{unique}",
        turn_public_id: "chat_turn_fixture_#{unique}",
        attempt: 1,
        config_hash: String.duplicate("a", 64),
        status: "completed",
        completed_at: now
      })
      |> Repo.insert!()

    for {ordinal, cost, tokens} <- [{1, nil, nil}, {2, Decimal.new("0"), 0}] do
      %RunRequest{}
      |> RunRequest.changeset(%{
        run_id: run.id,
        tenant_id: tenant.id,
        ordinal: ordinal,
        connection_id: Ecto.UUID.generate(),
        provider: "openrouter",
        model: "synthetic-ui-fixture",
        purpose: "answer",
        status: "completed",
        provider_cost: cost,
        input_tokens: tokens,
        output_tokens: tokens,
        total_tokens: tokens,
        dispatched_at: now,
        completed_at: now
      })
      |> Repo.insert!()
    end

    {:ok, inactive} = Tenants.create_tenant(%{name: "Inactive demo store", status: "disabled"})
    %{inactive_tenant: %{public_id: inactive.public_id, name: inactive.name}}
  else
    %{}
  end

fixture = %{
  origin: origin,
  owner: %{email: owner.email, password: password},
  tenant: %{public_id: tenant.public_id, name: tenant.name}
}

fixture = Map.merge(fixture, extra)

fixture =
  if System.get_env("OWNER_WIDGET_QA_CHAT_FIXTURES") == "1" do
    Code.require_file("owner_widget_chat_fixture.exs", __DIR__)
    Map.merge(fixture, OwnerWidgetChatFixture.start(tenant, origin))
  else
    fixture
  end

{:ok, file} = File.open(path, [:write, :exclusive, :binary])
:ok = File.chmod(path, 0o600)
:ok = IO.binwrite(file, Jason.encode!(fixture))
:ok = File.close(file)
IO.puts("Owner/widget loopback QA ready")
