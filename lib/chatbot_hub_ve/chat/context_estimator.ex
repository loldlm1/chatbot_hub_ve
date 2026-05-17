defmodule ChatbotHubVe.Chat.ContextEstimator do
  @moduledoc false

  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.Chat.SessionSummaryContract
  alias ChatbotHubVe.Chat.TenantExpertise
  alias ChatbotHubVe.LLM.PromptBudget
  alias ChatbotHubVe.RAG.Context, as: RAGContext

  def estimate(sources, opts \\ []) when is_map(sources) do
    budget = Keyword.get(opts, :prompt_budget, PromptBudget.new())

    source_tokens = %{
      "system" =>
        estimate_text(Map.get(sources, :system_prompt) || Map.get(sources, "system_prompt")),
      "expertise" => estimate_expertise(Map.get(sources, :assistant_profile)),
      "summary" => estimate_summary(Map.get(sources, :current_summary)),
      "memory" => estimate_memory(Map.get(sources, :memory), budget),
      "recent_transcript" => estimate_messages(Map.get(sources, :messages, [])),
      "rag_context" => estimate_rag(Map.get(sources, :grounding_context)),
      "planner_state" => estimate_text(Map.get(sources, :planner_state)),
      "tool_results" => estimate_text(Map.get(sources, :tool_results)),
      "final_answer_contract" => estimate_text(Map.get(sources, :response_contract))
    }

    total = source_tokens |> Map.values() |> Enum.sum()

    %{
      total_input_tokens_estimate: total,
      target_input_tokens: budget.target_input_tokens,
      normal_input_cap_tokens: budget.normal_input_cap_tokens,
      session_compaction_min_tokens: budget.session_compaction_min_tokens,
      session_compaction_max_tokens: budget.session_compaction_max_tokens,
      hard_input_cap_tokens: budget.hard_input_cap_tokens,
      summary_preserve_latest_messages: budget.summary_preserve_latest_messages,
      budget_mode: budget.metadata[:budget_mode] || "custom",
      sources: source_tokens
    }
  end

  defp estimate_messages(messages) when is_list(messages),
    do: PromptBudget.messages_tokens(messages)

  defp estimate_messages(_messages), do: 0

  defp estimate_text(text) when is_binary(text), do: PromptBudget.estimate_tokens(text)
  defp estimate_text(_text), do: 0

  defp estimate_summary(%SessionSummary{metadata: %{"structured_summary" => structured}})
       when is_map(structured),
       do: structured |> SessionSummaryContract.prompt_text(4_000) |> estimate_text()

  defp estimate_summary(%SessionSummary{summary_text_redacted: text}), do: estimate_text(text)
  defp estimate_summary(_summary), do: 0

  defp estimate_memory(%SessionMemory{} = memory, budget) do
    Memory.estimate_tokens(memory,
      character_budget: PromptBudget.token_to_character_budget(memory_budget_tokens(budget))
    )
  end

  defp estimate_memory(_memory, _budget), do: 0

  defp estimate_rag(%RAGContext{prompt_text: text}), do: estimate_text(text)
  defp estimate_rag(_context), do: 0

  defp estimate_expertise(profile) do
    profile
    |> TenantExpertise.compile()
    |> estimate_text()
  end

  defp memory_budget_tokens(%PromptBudget{target_input_tokens: target}) when target <= 8_192,
    do: 400

  defp memory_budget_tokens(_budget), do: 800
end
