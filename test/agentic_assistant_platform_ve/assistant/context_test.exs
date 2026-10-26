defmodule AgenticAssistantPlatformVe.Assistant.ContextTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.Assistant.Context
  alias AgenticAssistantPlatformVe.{Providers, Tenants}
  alias BeamWeaver.Core.Message

  test "a genuinely refreshed OAuth connection constructs a resolvable Codex model" do
    alias AgenticAssistantPlatformVe.Providers.{Credentials, OAuthRefresh}
    scope = scope_fixture()

    token =
      "fixture." <>
        Base.url_encode64(
          Jason.encode!(%{
            "https://api.openai.com/auth" => %{"chatgpt_account_id" => "synthetic-account"}
          }),
          padding: false
        ) <> ".signature"

    {:ok, connection} =
      Providers.connect(scope, %{role: "primary", auth_mode: "oauth", model: "gpt-5.4-mini"}, %{
        access_token: token,
        refresh_token: "synthetic-refresh-old",
        account_id: "synthetic-account",
        expires_at: DateTime.add(DateTime.utc_now(), -60)
      })

    assert {:error, :not_found} = Providers.model(scope, :primary)
    bypass = Bypass.open()

    Bypass.expect_once(bypass, fn conn ->
      AgenticAssistantPlatformVe.ProviderTransportFixture.json(conn, %{
        access_token: token,
        refresh_token: "synthetic-refresh-new",
        expires_in: 3600
      })
    end)

    assert {:ok, _} =
             OAuthRefresh.refresh(scope, connection.id,
               oauth_http_options: [url: "http://127.0.0.1:#{bypass.port}/oauth/token"]
             )

    assert {:ok, model} = Providers.model(scope, :primary)
    assert model.provider == :openai_codex
    assert {:ok, resolved} = Credentials.resolve(model)
    assert resolved.generation == 2 and resolved.provider == :openai_codex
  end

  test "the primary model is a scoped reference and disabled fallback has no model" do
    scope = scope_fixture()

    {:ok, primary} =
      Providers.connect(scope, %{role: "primary", auth_mode: "api_key", model: "gpt-4.1-mini"}, %{
        "api_key" => "synthetic-primary-secret"
      })

    {:ok, fallback} =
      Providers.connect(
        scope,
        %{role: "fallback", auth_mode: "api_key", model: "openai/gpt-4.1-mini"},
        %{"api_key" => "synthetic-fallback-secret"}
      )

    assert {:ok, model} = Providers.model(scope, :primary)
    assert model.tenant_id == scope.tenant_id and model.connection_id == primary.id
    refute inspect(model) =~ "synthetic-"
    assert {:error, :not_found} = Providers.model(scope, :fallback)
    assert {:ok, _} = Providers.set_enabled(scope, fallback.id, true)
    assert {:ok, %{connection_id: id}} = Providers.model(scope, :fallback)
    assert id == fallback.id
    assert {:error, :not_found} = Providers.model(scope_fixture(), :primary)
  end

  test "context compiles only the active tenant profile and redacted bounded conversation", _ do
    scope = scope_fixture()
    {:ok, profile} = Tenants.get_or_create_assistant_profile(scope)

    {:ok, _} =
      Tenants.update_assistant_profile(scope, profile, %{
        enabled: true,
        store_domain: "Equipos marinos",
        selection_dimensions: ["Uso y profundidad"],
        operator_notes: "synthetic-private-operator"
      })

    snapshot = snapshot(scope, "Contact: synthetic@example.com password: synthetic-secret")
    assert {:ok, context} = Context.build(scope, snapshot)
    assert context.system_prompt =~ "Equipos marinos"
    assert context.system_prompt =~ "Uso y profundidad"
    refute context.system_prompt =~ "synthetic-private-operator"
    [message] = context.messages
    refute Message.text(message) =~ "synthetic@example.com"
    refute Message.text(message) =~ "synthetic-secret"
    assert Regex.match?(~r/\A[a-f0-9]{64}\z/, context.config_hash)
    assert context.limits.summary_tokens == 512
    assert context.limits.summary_trigger < context.limits.input_token_budget
  end

  test "scope, role escalation, sequence disorder and excessive input fail before providers" do
    scope = scope_fixture()
    good = snapshot(scope, "Synthetic question")
    assert {:error, :forbidden} = Context.build(scope_fixture(), good)

    assert {:error, :invalid_snapshot} =
             Context.build(scope, put_in(good, [:messages, Access.at(0), :role], "system"))

    assert {:error, :invalid_snapshot} =
             Context.build(scope, %{good | messages: good.messages ++ good.messages})

    assert {:error, :input_limit} =
             Context.build(
               scope,
               put_in(
                 good,
                 [:messages, Access.at(0), :content_redacted],
                 String.duplicate("x", 8_001)
               )
             )

    {:ok, tenant} =
      Tenants.update_tenant(Tenants.get_tenant!(scope.tenant_id), %{status: "suspended"})

    assert {:error, :tenant_inactive} = Context.build(Tenants.scope_for_tenant(tenant), good)
  end

  test "summary thresholds derive from the configured application input budget" do
    scope = scope_fixture()
    snapshot = snapshot(scope, "Synthetic question")
    {:ok, small} = Context.build(scope, snapshot, input_token_budget: 4_096)
    {:ok, large} = Context.build(scope, snapshot, input_token_budget: 8_192)
    assert large.limits.summary_trigger > small.limits.summary_trigger
    refute large.config_hash == small.config_hash

    assert {:error, :invalid_configuration} =
             Context.build(scope, snapshot, input_token_budget: 0)
  end

  test "accepted summaries are scoped, current, redacted and replace only their covered prefix" do
    scope = scope_fixture()
    base = snapshot(scope, "Newest correction: green")

    rows = [
      %{sequence: 1, role: "user", content_redacted: "Old preference"},
      %{sequence: 2, role: "assistant", content_redacted: "Old answer"},
      %{sequence: 3, role: "user", content_redacted: "Newest correction: green"}
    ]

    accepted = %{
      tenant_id: scope.tenant_id,
      session_public_id: base.session_public_id,
      text: "Historical preference blue synthetic@example.com",
      covered_sequence: 2,
      version: 1,
      expires_at: DateTime.add(DateTime.utc_now(), 3_600)
    }

    snapshot = Map.merge(base, %{messages: rows, last_sequence: 3, version: 2, summary: accepted})
    assert {:ok, context} = Context.build(scope, snapshot)
    assert context.sequences == [2, 3]
    assert [summary, newest] = context.messages
    assert Message.text(summary) =~ "Historical preference blue"
    refute Message.text(summary) =~ "synthetic@example.com"
    assert Message.text(newest) == "Newest correction: green"

    for changes <- [
          %{tenant_id: scope_fixture().tenant_id},
          %{session_public_id: "chat_sess_foreign"}
        ] do
      assert {:error, :forbidden} =
               Context.build(scope, %{snapshot | summary: Map.merge(accepted, changes)})
    end

    for changes <- [%{covered_sequence: 3}, %{version: 3}, %{text: String.duplicate("x", 601)}] do
      assert {:error, :invalid_snapshot} =
               Context.build(scope, %{snapshot | summary: Map.merge(accepted, changes)})
    end

    assert {:error, :session_expired} =
             Context.build(scope, %{
               snapshot
               | summary: %{accepted | expires_at: DateTime.add(DateTime.utc_now(), -1)}
             })
  end

  defp snapshot(scope, text),
    do: %{
      tenant_id: scope.tenant_id,
      session_public_id: "chat_sess_synthetic",
      turn_public_id: "chat_turn_synthetic",
      attempt: 1,
      version: 1,
      last_sequence: 1,
      messages: [%{sequence: 1, role: "user", content_redacted: text}]
    }
end
