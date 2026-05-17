defmodule ChatbotHubVe.Workers.ChatCompactionWorkerTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Workers.ChatCompactionWorker

  test "worker creates a current summary through the LLM boundary" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for index <- 1..10 do
      assert {:ok, _result} =
               Chat.append_user_message(scope, session, "Mensaje #{index} sobre zapatos")
    end

    assert :ok =
             perform_job(ChatCompactionWorker, %{
               tenant_id: scope.tenant_id,
               chat_session_id: session.id,
               reason: "scheduled",
               prompt_budget_mode: "8k"
             })

    assert summary = Chat.get_current_summary(scope, session)
    assert summary.status == "current"
    assert summary.reason == "scheduled"
    assert summary.provider == "fake"
    assert summary.model == "fake:test"
    assert summary.source_message_count == 2
    assert summary.metadata["prompt_budget_mode"] == "8k"
    assert summary.metadata["reasoning_effort"] == "medium"
  end
end
