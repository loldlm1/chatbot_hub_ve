defmodule AgenticAssistantPlatformVe.ChatTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Tenants

  describe "redactor" do
    test "redacts obvious sensitive message values deterministically" do
      {redacted, metadata} =
        Redactor.redact(
          "Email ana@example.com, phone +58 412-123-4567, token aapv_wgt_abc123XYZ, password=secret123"
        )

      assert redacted =~ "[EMAIL]"
      assert redacted =~ "[PHONE]"
      assert redacted =~ "[TOKEN]"
      assert redacted =~ "password: [REDACTED]"
      refute redacted =~ "ana@example.com"
      refute redacted =~ "+58 412-123-4567"
      refute redacted =~ "aapv_wgt_abc123XYZ"
      refute redacted =~ "secret123"
      assert metadata["redactions"]["email"] == 1
      assert metadata["redactions"]["phone"] == 1
      assert metadata["redactions"]["token"] == 1
      assert metadata["redactions"]["secret"] == 1
    end
  end

  describe "sessions" do
    test "start_session/2 creates a tenant-scoped public session with safe metadata" do
      scope = scope_fixture()

      assert {:ok, %Session{} = session} =
               Chat.start_session(scope, %{
                 origin: "https://store.example.com",
                 anonymous_ref: "anon_123",
                 metadata: %{
                   "external_visitor_id" => "visitor_123",
                   "user_agent" => "not stored",
                   locale: "es-VE"
                 }
               })

      assert session.tenant_id == scope.tenant_id
      assert session.status == "active"
      assert session.origin == "https://store.example.com"
      assert session.anonymous_ref == "anon_123"
      assert String.starts_with?(session.public_id, Session.public_id_prefix())
      assert session.metadata == %{"external_visitor_id" => "visitor_123", "locale" => "es-VE"}
    end

    test "resume_session/2 keeps active sessions resumable without creating duplicates" do
      scope = scope_fixture()
      session = chat_session_fixture(scope, origin: "https://store.example.com")

      assert {:ok, %Session{} = resumed} = Chat.resume_session(scope, session.public_id)
      assert resumed.id == session.id
      assert resumed.public_id == session.public_id
    end

    test "resume_widget_session/3 preserves widget origin isolation" do
      scope = scope_fixture()
      session = chat_session_fixture(scope, origin: "https://store.example.com")

      assert {:ok, %Session{} = resumed} =
               Chat.resume_widget_session(
                 scope,
                 session.public_id,
                 "https://store.example.com"
               )

      assert resumed.id == session.id

      assert {:error, :not_found} =
               Chat.resume_widget_session(scope, session.public_id, "https://evil.example.com")
    end

    test "context functions do not expose sessions across tenants" do
      scope_a = scope_fixture()
      scope_b = scope_fixture()
      session = chat_session_fixture(scope_a, origin: "https://store.example.com")

      assert Chat.get_session_by_public_id(scope_a, session.public_id).id == session.id
      assert Chat.get_session_by_public_id(scope_b, session.public_id) == nil
      assert {:error, :not_found} = Chat.append_user_message(scope_b, session.public_id, "Hello")
      assert {:error, :not_found} = Chat.list_recent_messages(scope_b, session)
    end

    test "closed and expired sessions cannot be resumed or receive messages" do
      scope = scope_fixture()
      closed_session = chat_session_fixture(scope, origin: "https://store.example.com")

      assert {:ok, %Session{} = closed_session} =
               Chat.close_session(scope, closed_session.public_id)

      assert closed_session.status == "closed"

      assert {:error, :session_closed} =
               Chat.append_user_message(scope, closed_session.public_id, "Hello")

      expired_session = chat_session_fixture(scope, origin: "https://store.example.com")

      expired_session =
        expired_session
        |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :second))
        |> Repo.update!()

      assert {:error, :session_expired} = Chat.resume_session(scope, expired_session.public_id)

      assert {:error, :session_expired} =
               Chat.append_user_message(scope, expired_session.public_id, "Hello")
    end
  end

  describe "messages" do
    test "append_user_message/4 stores only redacted bounded content and increments sequence" do
      scope = scope_fixture()
      session = chat_session_fixture(scope, origin: "https://store.example.com")

      assert {:ok, %{session: touched_session, message: %Message{} = first_message}} =
               Chat.append_user_message(
                 scope,
                 session,
                 "Email ana@example.com token aapv_wgt_abc123XYZ password=secret123",
                 metadata: %{locale: "es-VE", user_agent: "not stored"}
               )

      assert touched_session.id == session.id
      assert first_message.tenant_id == scope.tenant_id
      assert first_message.chat_session_id == session.id
      assert first_message.role == "user"
      assert first_message.sequence == 1
      assert first_message.content_redacted =~ "[EMAIL]"
      assert first_message.content_redacted =~ "[TOKEN]"
      assert first_message.content_redacted =~ "password: [REDACTED]"
      refute first_message.content_redacted =~ "ana@example.com"
      refute first_message.content_redacted =~ "aapv_wgt_abc123XYZ"
      refute first_message.content_redacted =~ "secret123"
      assert first_message.content_hash == :crypto.hash(:sha256, first_message.content_redacted)
      assert first_message.metadata == %{"locale" => "es-VE"}

      assert {:ok, %{message: second_message}} =
               Chat.append_user_message(scope, session.public_id, "Second message", %{
                 metadata: %{"external_visitor_id" => "visitor_123", "unsafe" => "not stored"}
               })

      assert second_message.sequence == 2
      assert second_message.metadata == %{"external_visitor_id" => "visitor_123"}
      assert Enum.map(Chat.list_recent_messages(scope, session), & &1.sequence) == [1, 2]
    end

    test "append_user_message/4 rejects missing and oversized messages" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:error, :message_required} = Chat.append_user_message(scope, session, "   ")

      assert {:error, :message_too_long} =
               Chat.append_user_message(scope, session, String.duplicate("a", 1_501))
    end

    test "append_assistant_message/4 normalizes display markdown and stores safe metadata only" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, %{message: %Message{} = message}} =
               Chat.append_assistant_message(
                 scope,
                 session,
                 "**Hola** [P2] `codigo`",
                 metadata: %{
                   provider: "mock",
                   model: "fake:test",
                   input_tokens: 10,
                   output_tokens: 4,
                   estimated_cost_micros: 25,
                   grounding: %{"citation_count" => 0},
                   unsafe: "not stored"
                 }
               )

      assert message.role == "assistant"
      assert message.sequence == 1
      assert message.content_redacted == "Hola codigo"

      assert message.metadata == %{
               "provider" => "mock",
               "model" => "fake:test",
               "input_tokens" => 10,
               "output_tokens" => 4,
               "estimated_cost_micros" => 25,
               "grounding" => %{"citation_count" => 0}
             }
    end

    test "message changeset validates role, retention, and sequence" do
      changeset =
        Message.create_changeset(%Message{}, %{
          tenant_id: 1,
          chat_session_id: 1,
          role: "visitor",
          sequence: 0,
          content_redacted: "Hello",
          content_hash: :crypto.hash(:sha256, "Hello")
        })

      assert "is invalid" in errors_on(changeset).role
      assert "must be greater than 0" in errors_on(changeset).sequence
      assert "can't be blank" in errors_on(changeset).retention_until
    end
  end

  describe "runtime scopes" do
    test "organization runtime sessions and messages are isolated from tenants and other organizations" do
      tenant = tenant_fixture()
      organization = organization_fixture()
      organization_tenant_fixture(organization, tenant)
      {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
      knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
      {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
      {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)

      other_organization = organization_fixture()

      {:ok, other_assistant} =
        Assistants.ensure_default_organization_assistant(other_organization)

      {:ok, other_runtime_scope} = RuntimeScope.from_organization_assistant(other_assistant)
      tenant_scope = Tenants.scope_for_tenant(tenant)

      assert {:ok, %Session{} = session} =
               Chat.start_session(runtime_scope, %{
                 origin: "https://mall.example.com",
                 metadata: %{locale: "es-VE", unsafe: "not stored"}
               })

      assert session.scope_type == "organization"
      assert session.tenant_id == nil
      assert session.organization_id == organization.id
      assert session.assistant_id == assistant.id
      assert session.metadata == %{"locale" => "es-VE"}

      assert Chat.get_session_by_public_id(runtime_scope, session.public_id).id == session.id
      assert Chat.get_session_by_public_id(tenant_scope, session.public_id) == nil
      assert Chat.get_session_by_public_id(other_runtime_scope, session.public_id) == nil

      assert {:ok, %{message: user_message}} =
               Chat.append_user_message(runtime_scope, session, "Mi correo es ana@example.com")

      assert user_message.scope_type == "organization"
      assert user_message.tenant_id == nil
      assert user_message.organization_id == organization.id
      assert user_message.assistant_id == assistant.id
      assert user_message.content_redacted =~ "[EMAIL]"

      assert {:ok, %{message: assistant_message}} =
               Chat.append_assistant_message(runtime_scope, session.public_id, "**Hola** [P1]")

      assert assistant_message.content_redacted == "Hola"

      assert Enum.map(Chat.list_recent_messages(runtime_scope, session), & &1.role) == [
               "user",
               "assistant"
             ]

      assert {:error, :not_found} =
               Chat.append_user_message(other_runtime_scope, session.public_id, "Cross scope")

      assert {:error, :not_found} = Chat.list_recent_messages(other_runtime_scope, session)
      assert {:error, :not_found} = Chat.list_recent_messages(tenant_scope, session)
    end
  end
end
