defmodule AgenticAssistantPlatformVe.Chat.RetentionTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Retention
  alias AgenticAssistantPlatformVe.Chat.Session

  test "run/1 clears expired bodies while preserving identities and expires stale sessions tenant-safely" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    other_session = chat_session_fixture(other_scope)
    cutoff = DateTime.utc_now(:second)

    message = chat_message_fixture(scope, session, "private text")
    other_message = chat_message_fixture(other_scope, other_session, "other private text")

    message
    |> Ecto.Changeset.change(retention_until: DateTime.add(cutoff, -1, :day))
    |> Repo.update!()

    other_message
    |> Ecto.Changeset.change(retention_until: DateTime.add(cutoff, -1, :day))
    |> Repo.update!()

    session
    |> Ecto.Changeset.change(expires_at: DateTime.add(cutoff, -1, :day))
    |> Repo.update!()

    other_session
    |> Ecto.Changeset.change(expires_at: DateTime.add(cutoff, -1, :day))
    |> Repo.update!()

    assert {:ok, %{expired_messages: 1, expired_sessions: 1}} =
             Retention.run(now: cutoff, tenant_id: scope.tenant_id)

    assert Repo.get!(Message, message.id).content_redacted == ""
    assert Repo.get!(Message, message.id).metadata == %{}
    assert Repo.get(Message, other_message.id)
    assert Repo.get(Session, session.id).status == "expired"
    assert Repo.get(Session, other_session.id).status == "active"
  end

  test "dry run reports backlog without deleting rows" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    cutoff = DateTime.utc_now(:second)
    message = chat_message_fixture(scope, session, "private text")

    message
    |> Ecto.Changeset.change(retention_until: DateTime.add(cutoff, -1, :day))
    |> Repo.update!()

    assert {:ok, %{expired_messages: 1, expired_sessions: 0}} =
             Retention.run(now: cutoff, tenant_id: scope.tenant_id, dry_run: true)

    assert Repo.get(Message, message.id)
    assert Chat.list_recent_messages(scope, session) == []
  end
end
