defmodule ChatbotHubVe.ChatTest do
  use ChatbotHubVe.DataCase, async: true

  import Mox

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.LLM.Attempts
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  setup :verify_on_exit!

  describe "redactor" do
    test "redacts obvious sensitive message values deterministically" do
      {redacted, metadata} =
        Redactor.redact(
          "Email ana@example.com, phone +58 412-123-4567, token chv_wgt_abc123XYZ, password=secret123"
        )

      assert redacted =~ "[EMAIL]"
      assert redacted =~ "[PHONE]"
      assert redacted =~ "[TOKEN]"
      assert redacted =~ "password: [REDACTED]"
      refute redacted =~ "ana@example.com"
      refute redacted =~ "+58 412-123-4567"
      refute redacted =~ "chv_wgt_abc123XYZ"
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
                 "Email ana@example.com token chv_wgt_abc123XYZ password=secret123",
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
      refute first_message.content_redacted =~ "chv_wgt_abc123XYZ"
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

  describe "session summaries" do
    test "compact_session/3 persists only tenant-scoped redacted current summaries" do
      scope = scope_fixture()
      other_scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, _result} =
               Chat.append_user_message(
                 scope,
                 session,
                 "Email ana@example.com busca zapatos rojos"
               )

      assert {:ok, _result} = Chat.append_user_message(scope, session, "Prefiere talla 38")

      policy = CompactionPolicy.new(preserve_latest_messages: 1, summary_target_tokens: 100)

      assert {:ok, %SessionSummary{} = summary} =
               Chat.compact_session(scope, session,
                 mode: :local,
                 reason: "forced",
                 policy: policy
               )

      assert summary.status == "current"
      assert summary.reason == "forced"
      assert summary.provider == "local"
      assert summary.summary_text_redacted =~ "[EMAIL]"
      refute summary.summary_text_redacted =~ "ana@example.com"
      assert summary.source_message_count == 1
      assert summary.source_start_sequence == 1
      assert summary.source_end_sequence == 1

      assert Chat.get_current_summary(scope, session).id == summary.id
      assert {:error, :not_found} = Chat.get_current_summary(other_scope, session)
      assert {:error, :not_found} = Chat.list_session_summaries(other_scope, session)
    end

    test "new current summary supersedes the previous current summary" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)
      policy = CompactionPolicy.new(preserve_latest_messages: 1)

      assert {:ok, _result} = Chat.append_user_message(scope, session, "Primera duda")
      assert {:ok, _result} = Chat.append_user_message(scope, session, "Segunda duda")
      assert {:ok, first} = Chat.compact_session(scope, session, mode: :local, policy: policy)

      assert {:ok, _result} = Chat.append_user_message(scope, session, "Tercera duda")
      assert {:ok, second} = Chat.compact_session(scope, session, mode: :local, policy: policy)

      assert first.id != second.id
      assert Chat.get_current_summary(scope, session).id == second.id

      statuses =
        scope
        |> Chat.list_session_summaries(session)
        |> Map.new(fn summary -> {summary.id, summary.status} end)

      assert statuses[first.id] == "superseded"
      assert statuses[second.id] == "current"
    end

    test "compact_session/3 falls back locally when the LLM summary violates the contract" do
      scope = scope_fixture()
      session = chat_session_fixture(scope)

      assert {:ok, _result} = Chat.append_user_message(scope, session, "Compra familiar")
      assert {:ok, _result} = Chat.append_user_message(scope, session, "Comparar por valor")

      expect(ChatbotHubVe.LLM.MockProvider, :complete, fn request, _opts ->
        assert request.metadata["task"] == "session_compaction"

        {:ok,
         %Response{
           content: "Resumen sin estructura contractual.",
           provider: "mock",
           model: request.model,
           usage: Usage.new(%{input_tokens: 20, output_tokens: 8})
         }}
      end)

      policy = CompactionPolicy.new(preserve_latest_messages: 0, summary_target_tokens: 100)

      assert {:ok, %SessionSummary{} = summary} =
               Chat.compact_session(scope, session,
                 reason: "forced",
                 policy: policy,
                 llm_opts: [provider: :mock, provider_module: ChatbotHubVe.LLM.MockProvider]
               )

      assert summary.provider == "local"
      assert summary.metadata["local_fallback"] == true
      assert summary.metadata["fallback_reason"] =~ "invalid_response"

      assert [attempt] = Attempts.list_for_session(scope, session)
      assert attempt.status == "failed"
      assert attempt.error_type == "invalid_response"
    end
  end
end
