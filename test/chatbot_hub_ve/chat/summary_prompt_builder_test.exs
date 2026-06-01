defmodule ChatbotHubVe.Chat.SummaryPromptBuilderTest do
  use ChatbotHubVe.DataCase, async: true

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.CompactionPolicy
  alias ChatbotHubVe.Chat.SummaryPromptBuilder

  test "builds a bounded summary prompt from older redacted messages only" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for index <- 1..4 do
      assert {:ok, _result} =
               Chat.append_user_message(
                 scope,
                 session,
                 "Mensaje #{index} email ana#{index}@example.com token chv_wgt_abc123XYZ"
               )
    end

    messages = Chat.list_recent_messages(scope, session)
    policy = CompactionPolicy.new(preserve_latest_messages: 1, summary_max_tokens: 200)

    assert {:ok, prompt} = SummaryPromptBuilder.build(scope, session, messages, policy: policy)

    assert Enum.map(prompt.messages, & &1.role) == ["system", "user"]
    assert prompt.source_message_count == 3
    assert prompt.source_start_sequence == 1
    assert prompt.source_end_sequence == 3

    prompt_text = List.last(prompt.messages).content
    assert prompt_text =~ "<fuente_de_compactacion>"
    assert prompt_text =~ "<sequence>1</sequence>"
    assert prompt_text =~ "<role>user</role>"
    assert prompt_text =~ "criterio actual de precio"
    assert prompt_text =~ "[EMAIL]"
    assert prompt_text =~ "[TOKEN]"
    assert prompt_text =~ "<tarea_de_compactacion>"
    refute prompt_text =~ "ana1@example.com"
    refute prompt_text =~ "chv_wgt_abc123XYZ"
  end

  test "budgeted compaction source keeps parseable XML" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)

    for index <- 1..6 do
      assert {:ok, _result} =
               Chat.append_user_message(scope, session, String.duplicate("Mensaje #{index} ", 80))
    end

    messages = Chat.list_recent_messages(scope, session)
    policy = CompactionPolicy.new(preserve_latest_messages: 1, summary_max_tokens: 160)

    assert {:ok, prompt} = SummaryPromptBuilder.build(scope, session, messages, policy: policy)

    prompt_text = List.last(prompt.messages).content

    [xml] =
      Regex.run(
        ~r/<fuente_de_compactacion>\s*(.*?)\s*<\/fuente_de_compactacion>/s,
        prompt_text,
        capture: :all_but_first
      )

    assert xml =~ "<redacted_messages>"
    assert xml =~ "<message>"
    refute xml =~ "{"
    refute xml =~ "\"redacted_messages\""
    assert prompt_text =~ "</tarea_de_compactacion>"
  end

  test "validates and bounds summaries" do
    policy = CompactionPolicy.new(summary_target_tokens: 2, summary_max_tokens: 2)

    assert {:ok, "12345678"} = SummaryPromptBuilder.validate_summary("123456789", policy: policy)
    assert {:error, :empty_summary} = SummaryPromptBuilder.validate_summary("   ")
  end

  test "validates structured summaries and rejects missing fields" do
    content =
      Jason.encode!(%{
        "summary_text" => "Cliente busca limpiar una pieza y necesita continuidad.",
        "stable_customer_intent" => "Encontrar un producto de limpieza seguro.",
        "known_constraints" => ["No inventar stock."],
        "products_discussed" => ["Limpiador multiuso"],
        "negative_catalog_findings" => [],
        "unresolved_questions" => ["Confirmar material de la pieza."],
        "safe_alternatives" => ["Sugerir revisar productos recuperados."],
        "decisions_already_made" => [],
        "stale_or_dropped_context" => [],
        "handoff_notes_for_next_turn" => ["Responder breve y con evidencia."]
      })

    assert {:ok, summary, structured} = SummaryPromptBuilder.validate_structured_summary(content)
    assert summary =~ "Cliente busca"
    assert structured["known_constraints"] == ["No inventar stock."]

    invalid = Jason.encode!(%{"summary_text" => "Solo resumen"})

    assert {:error, {:missing_fields, fields}} =
             SummaryPromptBuilder.validate_structured_summary(invalid)

    assert "stable_customer_intent" in fields
  end
end
