defmodule AgenticAssistantPlatformVe.Providers.ConnectTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Providers
  alias AgenticAssistantPlatformVe.Providers.{Connect, Credentials}
  alias AgenticAssistantPlatformVe.Vault

  setup do
    assert Code.ensure_loaded?(Connect)
    :ok
  end

  test "live import refuses the running default Vault even if environment config is changed" do
    original = Application.fetch_env!(:agentic_assistant_platform_ve, Vault)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, Vault, original) end)

    Application.put_env(:agentic_assistant_platform_ve, Vault,
      key: Base.encode64(:crypto.strong_rand_bytes(32))
    )

    assert {:error, :private_vault_key_required} =
             Connect.run(scope_fixture(), attrs(), {:file, "/absent/source", :json})
  end

  test "private source imports encrypted credentials and refuses duplicate or insecure sources" do
    with_private_vault()
    scope = scope_fixture()

    parent =
      Path.join(System.tmp_dir!(), "ve-provider-connect-#{System.unique_integer([:positive])}")

    File.mkdir!(parent)
    File.chmod!(parent, 0o700)
    on_exit(fn -> File.rm_rf!(parent) end)
    path = Path.join(parent, "connection.json")

    File.write!(
      path,
      Jason.encode!(%{
        tenant_public_id: scope.tenant_public_id,
        credentials: %{api_key: "synthetic-private-import-secret"}
      })
    )

    File.chmod!(path, 0o600)

    assert {:error, :invalid_credentials} =
             Connect.run(scope_fixture(), attrs(), {:file, path, :json})

    assert {:ok, result} = Connect.run(scope, attrs(), {:file, path, :json})
    refute inspect(result) =~ "synthetic-private-import-secret"
    assert {:ok, row} = Providers.fetch_active(scope.tenant_id, result.id)

    assert {:ok, %{"api_key" => "synthetic-private-import-secret"}} =
             Credentials.decrypt(row, row.encrypted_credentials)

    assert {:error, :already_connected} = Connect.run(scope, attrs(), {:file, path, :json})
    assert File.exists?(path)
    File.chmod!(path, 0o644)
    assert {:error, :private_source_required} = Connect.run(scope, attrs(), {:file, path, :json})
    File.chmod!(path, 0o600)
    link = Path.join(parent, "linked.json")
    File.ln_s!(path, link)
    assert {:error, :private_source_required} = Connect.run(scope, attrs(), {:file, link, :json})
  end

  test "a dedicated native login file must bind its account and pass refresh before it becomes usable" do
    with_private_vault()
    scope = scope_fixture()

    parent =
      Path.join(System.tmp_dir!(), "ve-provider-login-#{System.unique_integer([:positive])}")

    File.mkdir!(parent)
    File.chmod!(parent, 0o700)
    on_exit(fn -> File.rm_rf!(parent) end)
    path = Path.join(parent, "auth.json")
    old_access = access("old")

    payload = %{
      tokens: %{
        access_token: old_access,
        refresh_token: "synthetic-original-refresh",
        account_id: "synthetic-account"
      }
    }

    File.write!(path, Jason.encode!(payload))
    File.chmod!(path, 0o600)
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(
        200,
        Jason.encode!(%{
          access_token: access("new"),
          refresh_token: "synthetic-rotated-refresh",
          expires_in: 3600
        })
      )
    end)

    attrs = %{role: "primary", auth_mode: "oauth", model: "gpt-fixture"}
    opts = [oauth_http_options: [url: "http://127.0.0.1:#{bypass.port}/oauth/token"]]

    assert {:ok, %{state: "ready", generation: 2} = connected} =
             Connect.run(scope, attrs, {:file, path, :codex}, opts)

    assert is_binary(connected.account_fingerprint)
    assert {:ok, row} = Providers.fetch_active(scope.tenant_id, connected.id)
    assert {:ok, secrets} = Credentials.decrypt(row, row.encrypted_credentials)
    assert secrets["refresh_token"] == "synthetic-rotated-refresh"
    assert File.read!(path) == Jason.encode!(payload)
  end

  defp access(label) do
    claims = %{
      "exp" => System.system_time(:second) + 3600,
      "fixture" => label,
      "https://api.openai.com/auth" => %{"chatgpt_account_id" => "synthetic-account"}
    }

    "fixture." <> Base.url_encode64(Jason.encode!(claims), padding: false) <> ".signature"
  end

  defp with_private_vault do
    original = Application.fetch_env!(:agentic_assistant_platform_ve, Vault)
    replace_vault(key: Base.encode64(:crypto.strong_rand_bytes(32)))
    on_exit(fn -> replace_vault(original) end)
  end

  defp replace_vault(config) do
    :ok = Supervisor.terminate_child(AgenticAssistantPlatformVe.Supervisor, Vault)
    Application.put_env(:agentic_assistant_platform_ve, Vault, config)
    {:ok, _} = Supervisor.restart_child(AgenticAssistantPlatformVe.Supervisor, Vault)
  end

  defp attrs, do: %{role: "primary", auth_mode: "api_key", model: "gpt-fixture"}
end
