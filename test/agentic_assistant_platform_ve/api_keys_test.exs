defmodule AgenticAssistantPlatformVe.ApiKeysTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.ApiKeys
  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.ApiKeys.TokenCrypto
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Widget

  describe "token crypto" do
    test "generate_token/1 creates prefixed raw tokens and digest metadata" do
      assert {:ok, widget} = TokenCrypto.generate_token("widget")
      assert String.starts_with?(widget.raw_token, "aapv_wgt_")
      assert widget.token_prefix == String.slice(widget.raw_token, 0, 16)
      assert byte_size(widget.token_digest) == 32
      assert {:ok, "widget"} = TokenCrypto.parse_token_type(widget.raw_token)

      assert {:ok, integration} = TokenCrypto.generate_token(:integration)
      assert String.starts_with?(integration.raw_token, "aapv_int_")
      assert {:ok, "integration"} = TokenCrypto.parse_token_type(integration.raw_token)

      assert {:ok, admin} = TokenCrypto.generate_token("admin")
      assert String.starts_with?(admin.raw_token, "aapv_adm_")
      assert {:ok, "admin"} = TokenCrypto.parse_token_type(admin.raw_token)
    end

    test "parse_token_type/1 rejects unknown prefixes" do
      assert {:error, :invalid_token} = TokenCrypto.parse_token_type("unknown_token")
      assert {:error, :invalid_token_type} = TokenCrypto.generate_token("unknown")
    end

    test "digest_token/1 is deterministic and secure_compare/2 requires equal digests" do
      digest = TokenCrypto.digest_token("aapv_wgt_test")

      assert digest == TokenCrypto.digest_token("aapv_wgt_test")
      assert TokenCrypto.secure_compare(digest, TokenCrypto.digest_token("aapv_wgt_test"))
      refute TokenCrypto.secure_compare(digest, TokenCrypto.digest_token("aapv_wgt_other"))
      refute TokenCrypto.secure_compare(digest, <<1, 2, 3>>)
    end
  end

  describe "create_key/3" do
    test "creates a widget token and stores only digest metadata" do
      scope = scope_fixture()

      assert {:ok, %{api_key: %ApiKey{} = api_key, raw_token: raw_token}} =
               ApiKeys.create_key(scope, "widget", %{name: "Storefront widget"})

      assert String.starts_with?(raw_token, "aapv_wgt_")
      assert api_key.tenant_id == scope.tenant_id
      assert api_key.token_type == "widget"
      assert api_key.token_prefix == String.slice(raw_token, 0, 16)
      assert api_key.scopes == ["widget:chat"]
      assert api_key.status == "active"
      assert byte_size(api_key.token_digest) == 32
      refute Map.has_key?(Map.from_struct(api_key), :raw_token)

      stored_key = Repo.get!(ApiKey, api_key.id)
      assert stored_key.token_digest == api_key.token_digest
      refute inspect(stored_key) =~ raw_token
    end

    test "creates integration and admin tokens with default scopes" do
      scope = scope_fixture()

      assert {:ok, %{api_key: integration_key, raw_token: integration_token}} =
               ApiKeys.create_key(scope, :integration, %{name: "Catalog API"})

      assert String.starts_with?(integration_token, "aapv_int_")

      assert integration_key.scopes ==
               ~w(integration:catalog:events integration:catalog:read integration:live_facts:read integration:policies:read)

      assert {:ok, %{api_key: admin_key, raw_token: admin_token}} =
               ApiKeys.create_key(scope, "admin", %{name: "Tenant admin"})

      assert String.starts_with?(admin_token, "aapv_adm_")
      assert admin_key.scopes == ~w(admin:tenant:read admin:tenant:write admin:tokens:write)
    end

    test "does not accept caller supplied tenant ids" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()

      assert {:ok, %{api_key: api_key}} =
               ApiKeys.create_key(scope_a, "widget", %{
                 name: "Safe widget",
                 tenant_id: scope_b.tenant_id
               })

      assert api_key.tenant_id == scope_a.tenant_id
    end

    test "validates scopes by token type" do
      scope = scope_fixture()

      assert {:error, changeset} =
               ApiKeys.create_key(scope, "widget", %{
                 name: "Bad widget",
                 scopes: ["integration:catalog:events"]
               })

      assert "contains scopes that are not allowed for this token type" in errors_on(changeset).scopes
    end
  end

  describe "verify_token/3" do
    test "verifies active tokens by type and required scopes" do
      scope = scope_fixture()
      %{api_key: api_key, raw_token: raw_token} = integration_key_fixture(scope)

      assert api_key.last_used_at == nil

      assert {:ok, %{api_key: verified_key, scope: verified_scope}} =
               ApiKeys.verify_token(raw_token, "integration", ["integration:catalog:read"])

      assert verified_key.id == api_key.id
      assert verified_key.last_used_at != nil
      assert verified_scope.tenant_id == scope.tenant_id
    end

    test "rejects invalid tokens and wrong token types" do
      scope = scope_fixture()
      %{raw_token: raw_token} = widget_key_fixture(scope)

      assert {:error, :invalid_token} =
               ApiKeys.verify_token("not-a-token", "widget", ["widget:chat"])

      assert {:error, :wrong_type} =
               ApiKeys.verify_token(raw_token, "integration", ["widget:chat"])
    end

    test "rejects missing scopes" do
      scope = scope_fixture()

      %{raw_token: raw_token} =
        integration_key_fixture(scope, scopes: ["integration:catalog:read"])

      assert {:error, :insufficient_scope} =
               ApiKeys.verify_token(raw_token, "integration", ["integration:live_facts:read"])
    end

    test "rejects expired tokens" do
      scope = scope_fixture()
      expires_at = DateTime.add(DateTime.utc_now(:second), -60, :second)
      %{raw_token: raw_token} = widget_key_fixture(scope, expires_at: expires_at)

      assert {:error, :expired} = ApiKeys.verify_token(raw_token, "widget", ["widget:chat"])
    end

    test "rejects revoked tokens" do
      scope = scope_fixture()
      %{api_key: api_key, raw_token: raw_token} = widget_key_fixture(scope)

      assert {:ok, revoked_key} = ApiKeys.revoke_key(scope, api_key.id)
      assert revoked_key.status == "revoked"
      assert revoked_key.revoked_at != nil
      assert {:error, :revoked} = ApiKeys.verify_token(raw_token, "widget", ["widget:chat"])
    end

    test "rejects tokens for inactive tenants" do
      tenant = tenant_fixture()
      scope = Tenants.scope_for_tenant(tenant)
      %{raw_token: raw_token} = widget_key_fixture(scope)

      assert {:ok, _tenant} = Tenants.disable_tenant(tenant)

      assert {:error, :tenant_inactive} =
               ApiKeys.verify_token(raw_token, "widget", ["widget:chat"])
    end
  end

  describe "verify_widget_token/4" do
    test "verifies widget tokens with tenant public id and allowed origin" do
      tenant = tenant_fixture()
      scope = Tenants.scope_for_tenant(tenant)
      origin_fixture(scope, origin: "https://store.example.com")
      %{api_key: api_key, raw_token: raw_token} = widget_key_fixture(scope)

      assert {:ok, %{api_key: verified_key, scope: verified_scope}} =
               ApiKeys.verify_widget_token(
                 tenant.public_id,
                 raw_token,
                 "https://store.example.com",
                 [
                   "widget:chat"
                 ]
               )

      assert verified_key.id == api_key.id
      assert verified_scope.tenant_id == tenant.id
    end

    test "rejects missing, malformed, and unapproved widget origins" do
      tenant = tenant_fixture()
      scope = Tenants.scope_for_tenant(tenant)
      origin_fixture(scope, origin: "https://store.example.com")
      %{raw_token: raw_token} = widget_key_fixture(scope)

      assert {:error, :origin_not_allowed} =
               ApiKeys.verify_widget_token(tenant.public_id, raw_token, nil, ["widget:chat"])

      assert {:error, :origin_not_allowed} =
               ApiKeys.verify_widget_token(tenant.public_id, raw_token, "store.example.com", [
                 "widget:chat"
               ])

      assert {:error, :origin_not_allowed} =
               ApiKeys.verify_widget_token(
                 tenant.public_id,
                 raw_token,
                 "https://evil.example.com",
                 [
                   "widget:chat"
                 ]
               )
    end

    test "rejects widget auth for wrong tenant or wrong token type" do
      tenant_a = tenant_fixture()
      scope_a = Tenants.scope_for_tenant(tenant_a)
      tenant_b = tenant_fixture()
      scope_b = Tenants.scope_for_tenant(tenant_b)
      origin_fixture(scope_a, origin: "https://store.example.com")
      origin_fixture(scope_b, origin: "https://store.example.com")
      %{raw_token: widget_token_b} = widget_key_fixture(scope_b)
      %{raw_token: integration_token_a} = integration_key_fixture(scope_a)

      assert {:error, :invalid_token} =
               ApiKeys.verify_widget_token(
                 tenant_a.public_id,
                 widget_token_b,
                 "https://store.example.com",
                 [
                   "widget:chat"
                 ]
               )

      assert {:error, :wrong_type} =
               ApiKeys.verify_widget_token(
                 tenant_a.public_id,
                 integration_token_a,
                 "https://store.example.com",
                 [
                   "widget:chat"
                 ]
               )
    end

    test "diagnoses widget token installs without revealing or touching raw tokens" do
      tenant = tenant_fixture()
      scope = Tenants.scope_for_tenant(tenant)
      origin_fixture(scope, origin: "https://store.example.com")
      %{api_key: api_key, raw_token: raw_token} = widget_key_fixture(scope)

      result =
        ApiKeys.diagnose_widget_token(
          tenant.public_id,
          raw_token,
          "https://store.example.com"
        )

      assert result[:valid?]
      assert result.status == "valid"
      assert result.reason == nil
      assert result.token_prefix == api_key.token_prefix
      assert Enum.all?(result.checks, &(&1.status == "ok"))
      refute inspect(result) =~ raw_token
      assert Repo.get!(ApiKey, api_key.id).last_used_at == nil
    end

    test "diagnoses revoked, wrong tenant, and unapproved widget installs" do
      tenant_a = tenant_fixture()
      scope_a = Tenants.scope_for_tenant(tenant_a)
      tenant_b = tenant_fixture()
      scope_b = Tenants.scope_for_tenant(tenant_b)
      origin_fixture(scope_a, origin: "https://store.example.com")
      origin_fixture(scope_b, origin: "https://store.example.com")

      %{api_key: revoked_key, raw_token: revoked_token} = widget_key_fixture(scope_a)
      %{raw_token: wrong_tenant_token} = widget_key_fixture(scope_b)
      assert {:ok, _revoked_key} = ApiKeys.revoke_key(scope_a, revoked_key.id)

      revoked_result =
        ApiKeys.diagnose_widget_token(
          tenant_a.public_id,
          revoked_token,
          "https://store.example.com"
        )

      assert revoked_result.status == "invalid"
      assert revoked_result.reason == "token_status"
      assert Enum.find(revoked_result.checks, &(&1.key == "token_status")).status == "error"

      wrong_tenant_result =
        ApiKeys.diagnose_widget_token(
          tenant_a.public_id,
          wrong_tenant_token,
          "https://store.example.com"
        )

      assert wrong_tenant_result.status == "invalid"
      assert wrong_tenant_result.reason == "tenant_match"
      assert Enum.find(wrong_tenant_result.checks, &(&1.key == "tenant_match")).status == "error"

      origin_result =
        ApiKeys.diagnose_widget_token(
          tenant_a.public_id,
          revoked_token,
          "https://evil.example.com"
        )

      assert origin_result.status == "invalid"
      assert origin_result.reason == "origin"
    end

    test "diagnoses disabled widget settings" do
      tenant = tenant_fixture()
      scope = Tenants.scope_for_tenant(tenant)
      origin_fixture(scope, origin: "https://store.example.com")
      %{raw_token: raw_token} = widget_key_fixture(scope)
      {:ok, settings} = Widget.get_or_create_settings(scope)
      assert {:ok, _settings} = Widget.update_settings(scope, settings, %{enabled: false})

      result =
        ApiKeys.diagnose_widget_token(
          tenant.public_id,
          raw_token,
          "https://store.example.com"
        )

      assert result.status == "invalid"
      assert result.reason == "widget_settings"
      assert Enum.find(result.checks, &(&1.key == "widget_settings")).status == "error"
    end
  end

  describe "revocation and rotation" do
    test "revoke_key/2 is tenant scoped" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      %{api_key: api_key, raw_token: raw_token} = admin_key_fixture(scope_a)

      assert {:error, :not_found} = ApiKeys.revoke_key(scope_b, api_key.id)
      assert {:ok, _result} = ApiKeys.verify_token(raw_token, "admin", ["admin:tokens:write"])

      assert {:ok, revoked_key} = ApiKeys.revoke_key(scope_a, api_key.id)
      assert revoked_key.status == "revoked"
      assert {:error, :revoked} = ApiKeys.verify_token(raw_token, "admin", ["admin:tokens:write"])
    end

    test "list_keys/2 is tenant scoped" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      %{api_key: key_a} = widget_key_fixture(scope_a, name: "A widget")
      _key_b = widget_key_fixture(scope_b, name: "B widget")

      assert ApiKeys.list_keys(scope_a) == [key_a]
    end

    test "rotate_key/3 creates a replacement and keeps old token valid until explicit revocation" do
      scope = scope_fixture()
      %{api_key: api_key, raw_token: old_token} = integration_key_fixture(scope)

      assert {:ok, %{api_key: replacement, raw_token: new_token, replaced_key: rotated_key}} =
               ApiKeys.rotate_key(scope, api_key.id)

      assert replacement.id != api_key.id
      assert replacement.tenant_id == api_key.tenant_id
      assert replacement.token_type == api_key.token_type
      assert replacement.scopes == api_key.scopes
      assert rotated_key.rotated_at != nil
      assert rotated_key.replaced_by_id == replacement.id

      assert {:ok, _result} =
               ApiKeys.verify_token(old_token, "integration", ["integration:catalog:read"])

      assert {:ok, _result} =
               ApiKeys.verify_token(new_token, "integration", ["integration:catalog:read"])

      assert {:ok, _revoked_key} = ApiKeys.revoke_key(scope, api_key.id)

      assert {:error, :revoked} =
               ApiKeys.verify_token(old_token, "integration", ["integration:catalog:read"])

      assert {:ok, _result} =
               ApiKeys.verify_token(new_token, "integration", ["integration:catalog:read"])
    end
  end
end
