defmodule AgenticAssistantPlatformVe.Providers.ConnectionsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.Connection
  alias AgenticAssistantPlatformVe.Providers.Credentials
  alias AgenticAssistantPlatformVe.Providers.Model
  alias AgenticAssistantPlatformVe.Tenants

  @secret "synthetic-provider-secret-for-offline-fixtures"
  @attrs %{role: "primary", auth_mode: "api_key", model: "gpt-fixture"}

  test "one primary connection per tenant returns safe status and resolves only its own secret" do
    scope = scope_fixture()
    other = scope_fixture()
    assert {:ok, connection} = Providers.connect(scope, @attrs, %{api_key: @secret})
    assert connection.tenant_id == scope.tenant_id
    assert connection.provider == "openai"
    assert connection.generation == 1
    refute Map.has_key?(connection, :encrypted_credentials)
    refute inspect(connection, limit: :infinity) =~ @secret
    assert {:error, :not_found} = Providers.get(other, connection.id)
    assert {:error, :already_connected} = Providers.connect(scope, @attrs, %{api_key: @secret})

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai,
      model: "gpt-fixture"
    }

    assert {:ok, resolved} = Credentials.resolve(model)
    assert resolved.api_key == @secret
    refute inspect(resolved, limit: :infinity) =~ @secret
    assert {:error, :not_found} = Credentials.resolve(%{model | tenant_id: other.tenant_id})
  end

  test "reconnect replaces the sole primary auth mode and fences the previous generation" do
    scope = scope_fixture()
    assert {:ok, original} = Providers.connect(scope, @attrs, %{api_key: @secret})

    oauth = %{
      access_token: @secret,
      refresh_token: @secret <> "-refresh",
      account_id: "synthetic-account",
      expires_at: DateTime.add(DateTime.utc_now(), 3600)
    }

    assert {:ok, updated} = Providers.reconnect(scope, original.id, %{auth_mode: "oauth"}, oauth)
    assert updated.id == original.id
    assert updated.generation == original.generation + 1
    assert updated.auth_mode == "oauth"
    assert length(Providers.list(scope)) == 1
    assert {:error, :not_found} = Providers.reconnect(scope_fixture(), original.id, %{}, oauth)
  end

  test "unverified imported OAuth cannot resolve or schedule inference credentials" do
    scope = scope_fixture()

    oauth = %{
      access_token: @secret,
      refresh_token: @secret <> "-refresh",
      account_id: "synthetic-account",
      expires_at: DateTime.add(DateTime.utc_now(), 3600)
    }

    {:ok, connection} =
      Providers.connect(
        scope,
        %{role: "primary", auth_mode: "oauth", model: "gpt-fixture"},
        oauth
      )

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: connection.id,
      provider: :openai_codex,
      model: "gpt-fixture"
    }

    assert {:error, :verification_required} = Credentials.resolve(model)
    assert all_enqueued(worker: AgenticAssistantPlatformVe.Providers.Workers.RefreshWorker) == []
    assert connection.state == "verification_required"
  end

  test "optional fallback is disabled until explicitly enabled and cannot become another primary" do
    scope = scope_fixture()
    attrs = %{role: "fallback", auth_mode: "api_key", model: "fixture/model"}
    assert {:ok, fallback} = Providers.connect(scope, attrs, %{api_key: @secret})
    assert fallback.provider == "openrouter"
    refute fallback.enabled

    model = %Model{
      tenant_id: scope.tenant_id,
      connection_id: fallback.id,
      provider: :openrouter,
      model: "fixture/model"
    }

    assert {:error, :connection_disabled} = Credentials.resolve(model)
    assert {:ok, enabled} = Providers.set_enabled(scope, fallback.id, true)
    assert enabled.enabled
    assert {:ok, resolved} = Credentials.resolve(model)
    assert resolved.api_key == @secret

    assert {:error, :invalid_connection} =
             Providers.connect(scope, %{attrs | auth_mode: "oauth"}, %{access_token: @secret})
  end

  test "a stale active Scope cannot read or operate a now-disabled tenant connection" do
    scope = scope_fixture()
    assert {:ok, connection} = Providers.connect(scope, @attrs, %{api_key: @secret})
    tenant = Tenants.get_tenant!(scope.tenant_id)
    assert {:ok, _} = Tenants.update_tenant(tenant, %{status: "disabled"})
    assert {:error, :forbidden} = Providers.get(scope, connection.id)
    assert {:error, :forbidden} = Providers.connect(scope, @attrs, %{api_key: @secret})
    assert {:error, :forbidden} = Providers.set_enabled(scope, connection.id, false)
  end

  test "SQL telemetry and logs never receive plaintext credential parameters" do
    scope = scope_fixture()
    owner = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:agentic_assistant_platform_ve, :repo, :query],
      fn _, _, meta, _ ->
        send(owner, {:query, meta})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, connection} = Providers.connect(scope, @attrs, %{api_key: @secret})
        assert {:ok, _} = Providers.get(scope, connection.id)
      end)

    refute log =~ @secret
    refute inspect(queries(), limit: :infinity, printable_limit: :infinity) =~ @secret

    [ciphertext] =
      Repo.all(from c in "tenant_provider_connections", select: c.encrypted_credentials)

    assert is_binary(ciphertext)
    refute ciphertext =~ @secret
  end

  test "disable and enable cannot erase a required reconnect or uncertain rotation" do
    for state <- ["refresh_uncertain", "reconnect_required"] do
      scope = scope_fixture()
      {:ok, connection} = Providers.connect(scope, @attrs, %{api_key: @secret})

      Repo.update_all(from(c in Connection, where: c.id == ^connection.id),
        set: [state: state, last_error: "fixture_uncertain"]
      )

      assert {:ok, disabled} = Providers.set_enabled(scope, connection.id, false)
      assert disabled.state == state
      assert disabled.last_error == "fixture_uncertain"
      assert {:error, :reconnect_required} = Providers.set_enabled(scope, connection.id, true)
    end
  end

  test "enabling a live lease is idempotent and disabling it requires reconnect" do
    scope = scope_fixture()
    {:ok, connection} = Providers.connect(scope, @attrs, %{api_key: @secret})
    lease = Ecto.UUID.generate()

    Repo.update_all(from(c in Connection, where: c.id == ^connection.id),
      set: [
        state: "refreshing",
        lease_id: lease,
        lease_expires_at: DateTime.add(DateTime.utc_now(), 30)
      ]
    )

    assert {:ok, enabled} = Providers.set_enabled(scope, connection.id, true)
    assert enabled.state == "refreshing"
    assert enabled.generation == connection.generation
    assert {:ok, leased} = Providers.fetch_active(scope.tenant_id, connection.id)
    assert leased.lease_id == lease
    assert {:ok, disabled} = Providers.set_enabled(scope, connection.id, false)
    assert disabled.state == "refresh_uncertain"
    assert disabled.generation == connection.generation + 1
    assert {:error, :reconnect_required} = Providers.set_enabled(scope, connection.id, true)
  end

  defp queries(acc \\ []) do
    receive do
      {:query, meta} -> queries([meta | acc])
    after
      0 -> acc
    end
  end
end
