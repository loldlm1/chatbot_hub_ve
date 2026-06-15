defmodule AgenticAssistantPlatformVe.OrganizationWidgetTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.WidgetKey
  alias AgenticAssistantPlatformVe.Organizations.WidgetSettings

  describe "settings" do
    test "get_or_create_settings/1 creates enabled defaults tied to the organization assistant" do
      organization = organization_fixture()

      assert {:ok, %WidgetSettings{} = settings} =
               OrganizationWidget.get_or_create_settings(organization)

      assert settings.organization_id == organization.id
      assert settings.enabled
      assert settings.position == "bottom_right"
      assert settings.primary_color == "#0F8FA3"
      assert settings.launcher_label == "Asistente IA"
      assert settings.assistant_id

      assert {:ok, same_settings} = OrganizationWidget.get_or_create_settings(organization)
      assert same_settings.id == settings.id
    end

    test "update_settings/3 validates active organization assistant ownership" do
      organization = organization_fixture()
      other_organization = organization_fixture()
      {:ok, settings} = OrganizationWidget.get_or_create_settings(organization)
      {:ok, other_settings} = OrganizationWidget.get_or_create_settings(other_organization)

      assert {:error, :assistant_not_found} =
               OrganizationWidget.update_settings(organization, settings, %{
                 assistant_id: other_settings.assistant_id
               })

      assert {:ok, disabled} =
               OrganizationWidget.update_settings(organization, settings, %{
                 enabled: false,
                 launcher_label: "Mall assistant",
                 primary_color: "#1f7a5a"
               })

      refute disabled.enabled
      assert disabled.launcher_label == "Mall assistant"
      assert disabled.primary_color == "#1F7A5A"
    end

    test "public_config/1 excludes internal ids and metadata" do
      organization = organization_fixture()
      organization_widget_settings_fixture(organization, metadata: %{"private" => "hidden"})

      assert {:ok, config} = OrganizationWidget.public_config(organization)
      assert config.launcher_label == "Asistente IA"
      assert config.assistant_public_id =~ "asst_"

      refute Map.has_key?(config, :id)
      refute Map.has_key?(config, :organization_id)
      refute Map.has_key?(config, :assistant_id)
      refute Map.has_key?(config, :metadata)
    end
  end

  describe "keys" do
    test "create_key/2 stores only digest metadata with organization widget scopes" do
      organization = organization_fixture()

      assert {:ok, %{widget_key: %WidgetKey{} = widget_key, raw_token: raw_token}} =
               OrganizationWidget.create_key(organization, %{name: "Mall widget"})

      assert String.starts_with?(raw_token, "aap_org_wgt_")
      assert widget_key.organization_id == organization.id
      assert widget_key.assistant_id
      assert widget_key.token_prefix == String.slice(raw_token, 0, 16)
      assert widget_key.scopes == ["organization_widget:chat"]
      assert widget_key.status == "active"
      assert byte_size(widget_key.token_digest) == 32
      refute Map.has_key?(Map.from_struct(widget_key), :raw_token)

      stored_key = Repo.get!(WidgetKey, widget_key.id)
      assert stored_key.token_digest == widget_key.token_digest
      refute inspect(stored_key) =~ raw_token
    end

    test "validates organization widget scopes" do
      organization = organization_fixture()

      assert {:error, changeset} =
               OrganizationWidget.create_key(organization, %{
                 name: "Bad widget",
                 scopes: ["widget:chat"]
               })

      assert "contains scopes that are not allowed for organization widget tokens" in errors_on(
               changeset
             ).scopes
    end

    test "rotate_key/3 creates a replacement token without revoking the previous key" do
      organization = organization_fixture()

      %{widget_key: widget_key, raw_token: old_token} =
        organization_widget_key_fixture(organization)

      assert {:ok,
              %{widget_key: replacement, raw_token: replacement_token, replaced_key: rotated_key}} =
               OrganizationWidget.rotate_key(organization, widget_key.id, %{
                 name: "Rotated widget"
               })

      assert String.starts_with?(replacement_token, "aap_org_wgt_")
      refute replacement_token == old_token
      assert replacement.name == "Rotated widget"
      assert replacement.organization_id == organization.id
      assert rotated_key.id == widget_key.id
      assert rotated_key.rotated_at
      assert rotated_key.replaced_by_id == replacement.id
      assert rotated_key.status == "active"
    end

    test "revoke_key/2 revokes organization-owned keys only" do
      organization = organization_fixture()
      other_organization = organization_fixture()
      %{widget_key: widget_key} = organization_widget_key_fixture(organization)
      %{widget_key: other_key} = organization_widget_key_fixture(other_organization)

      assert {:ok, revoked_key} = OrganizationWidget.revoke_key(organization, widget_key.id)
      assert revoked_key.status == "revoked"
      assert revoked_key.revoked_at
      assert {:error, :not_found} = OrganizationWidget.revoke_key(organization, other_key.id)
    end
  end

  describe "verify_token/4" do
    test "verifies organization widget tokens and returns an organization runtime scope" do
      organization = organization_fixture()
      organization_origin_fixture(organization, origin: "https://mall.example.com")

      %{widget_key: widget_key, raw_token: raw_token} =
        organization_widget_key_fixture(organization)

      assert {:ok,
              %{
                widget_key: verified_key,
                runtime_scope: runtime_scope,
                organization: verified_organization,
                settings: settings
              }} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 raw_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      assert verified_key.id == widget_key.id
      assert verified_key.last_used_at
      assert verified_organization.id == organization.id
      assert settings.organization_id == organization.id
      assert runtime_scope.scope_type == "organization"
      assert runtime_scope.organization_id == organization.id
      assert runtime_scope.assistant_id == settings.assistant_id
    end

    test "rejects wrong organization ids, origins, prefixes, and missing scopes" do
      organization = organization_fixture()
      other_organization = organization_fixture()
      organization_origin_fixture(organization, origin: "https://mall.example.com")
      organization_origin_fixture(other_organization, origin: "https://mall.example.com")
      organization_widget_settings_fixture(other_organization)

      %{raw_token: raw_token} =
        organization_widget_key_fixture(organization, scopes: ["organization_widget:chat"])

      assert {:error, :invalid_token} =
               OrganizationWidget.verify_token(
                 other_organization.public_id,
                 raw_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      assert {:error, :origin_not_allowed} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 raw_token,
                 "https://evil.example.com",
                 ["organization_widget:chat"]
               )

      assert {:error, :invalid_token} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 "aapv_wgt_wrong",
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      assert {:error, :insufficient_scope} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 raw_token,
                 "https://mall.example.com",
                 ["organization_widget:unknown"]
               )
    end

    test "rejects disabled settings, expired keys, revoked keys, and inactive organizations" do
      organization = organization_fixture()
      organization_origin_fixture(organization, origin: "https://mall.example.com")

      %{widget_key: widget_key, raw_token: raw_token} =
        organization_widget_key_fixture(organization)

      settings = OrganizationWidget.get_settings(organization)

      assert {:ok, _settings} =
               OrganizationWidget.update_settings(organization, settings, %{enabled: false})

      assert {:error, :widget_disabled} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 raw_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      disabled_settings = OrganizationWidget.get_settings(organization)

      assert {:ok, _settings} =
               OrganizationWidget.update_settings(organization, disabled_settings, %{
                 enabled: true
               })

      expired_at = DateTime.add(DateTime.utc_now(:second), -60, :second)

      %{raw_token: expired_token} =
        organization_widget_key_fixture(organization, expires_at: expired_at)

      assert {:error, :expired} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 expired_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      assert {:ok, _revoked_key} = OrganizationWidget.revoke_key(organization, widget_key.id)

      assert {:error, :revoked} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 raw_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )

      assert {:ok, _organization} = Organizations.disable_organization(organization)

      assert {:error, :organization_inactive} =
               OrganizationWidget.verify_token(
                 organization.public_id,
                 expired_token,
                 "https://mall.example.com",
                 ["organization_widget:chat"]
               )
    end
  end

  describe "diagnose_install/2" do
    test "returns safe owner diagnostics for a valid organization widget install" do
      organization = organization_fixture()
      organization_origin_fixture(organization, origin: "https://mall.example.com")

      %{widget_key: widget_key, raw_token: raw_token} =
        organization_widget_key_fixture(organization)

      diagnostics =
        OrganizationWidget.diagnose_install(organization, %{
          organization_public_id: organization.public_id,
          origin: "https://mall.example.com",
          token: raw_token
        })

      assert diagnostics.status == "ok"
      assert diagnostics.organization_public_id == organization.public_id

      checks_by_key = Map.new(diagnostics.checks, &{&1.key, &1})
      assert checks_by_key.organization_public_id.status == "ok"
      assert checks_by_key.origin.status == "ok"
      assert checks_by_key.token_format.status == "ok"
      assert checks_by_key.token_lookup.message == "Token prefix #{widget_key.token_prefix}"
      assert checks_by_key.token_status.status == "ok"
      assert checks_by_key.token_scope.status == "ok"
      assert checks_by_key.widget_settings.status == "ok"
      assert checks_by_key.assistant_status.status == "ok"

      safe_dump = inspect(diagnostics)
      refute safe_dump =~ raw_token
      refute safe_dump =~ Base.encode16(widget_key.token_digest)
      refute safe_dump =~ inspect(widget_key.token_digest)
      refute Map.has_key?(diagnostics, :token)
      refute Map.has_key?(diagnostics, :token_digest)
    end

    test "diagnoses wrong origin, wrong public id, revoked token, and disabled settings safely" do
      organization = organization_fixture()
      organization_origin_fixture(organization, origin: "https://mall.example.com")

      %{widget_key: widget_key, raw_token: raw_token} =
        organization_widget_key_fixture(organization)

      {:ok, _revoked_key} = OrganizationWidget.revoke_key(organization, widget_key.id)
      settings = OrganizationWidget.get_settings(organization)

      {:ok, _settings} =
        OrganizationWidget.update_settings(organization, settings, %{enabled: false})

      diagnostics =
        OrganizationWidget.diagnose_install(organization, %{
          organization_public_id: "org_wrong",
          origin: "https://evil.example.com",
          token: raw_token
        })

      assert diagnostics.status == "error"
      checks_by_key = Map.new(diagnostics.checks, &{&1.key, &1})
      assert checks_by_key.organization_public_id.status == "error"
      assert checks_by_key.origin.status == "error"
      assert checks_by_key.token_status.message == "Token is revoked"
      assert checks_by_key.widget_settings.status == "warning"

      safe_dump = inspect(diagnostics)
      refute safe_dump =~ raw_token
      refute safe_dump =~ inspect(widget_key.token_digest)
    end
  end
end
