defmodule AgenticAssistantPlatformVe.LLM.StructuredOutputAuditsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudits
  alias AgenticAssistantPlatformVe.LLM.Usage

  test "captures sanitized structured output JSON for an attempt" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{
          "workflow_phase" => "answer",
          "structured_output_requested" => true,
          "structured_output_schema_name" => "assistant_answer",
          "structured_output_schema_sha256" => String.duplicate("a", 64)
        }
      })

    response = %Response{
      content:
        Jason.encode!(%{
          "answer_text" => "Escribeme a ana@example.com",
          "card_mode" => "none",
          "selected_products" => [
            %{"external_id" => "spree_product_1779764032", "title" => "Producto 1234567890"}
          ]
        }),
      provider: "openrouter",
      model: "openai/gpt-oss-120b",
      usage: Usage.new(%{})
    }

    assert {:ok, audit} = StructuredOutputAudits.capture_response(scope, attempt, response)
    assert audit.parse_status == "valid"

    assert [row] = StructuredOutputAudits.list_for_attempts(scope, [attempt.id])
    assert row.output_redacted["answer_text"] == "Escribeme a [EMAIL]"

    assert row.output_redacted["selected_products"] == [
             %{"external_id" => "spree_product_1779764032", "title" => "Producto 1234567890"}
           ]

    assert row.schema_name == "assistant_answer"
    refute row.output_excerpt_redacted =~ "ana@example.com"
  end

  test "prunes expired structured output audits" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    {:ok, attempt} =
      Attempts.create_started(scope, %{
        chat_session_id: session.id,
        user_message_id: user_message.id,
        provider: "openrouter",
        model: "openai/gpt-oss-120b",
        attempt_number: 1,
        input_hash: :crypto.hash(:sha256, "prompt"),
        input_message_count: 2,
        metadata: %{"workflow_phase" => "planner", "structured_output_requested" => true}
      })

    response = %Response{
      content: ~s({"completion_mode":"answer_now","simple_answer_text":"Hola"}),
      provider: "openrouter",
      model: "openai/gpt-oss-120b",
      usage: Usage.new(%{})
    }

    {:ok, audit} = StructuredOutputAudits.capture_response(scope, attempt, response)

    audit
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -1, :day))
    |> Repo.update!()

    assert {:ok, 1} = StructuredOutputAudits.prune_expired()
    assert StructuredOutputAudits.list_for_attempts(scope, [attempt.id]) == []
  end
end
