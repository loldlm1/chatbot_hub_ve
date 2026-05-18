defmodule ChatbotHubVe.Chat.CompactionPolicy do
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.SessionSummary
  alias ChatbotHubVe.LLM.PromptBudget

  defstruct trigger_tokens: 12_000,
            force_tokens: 16_000,
            summary_target_tokens: 2_000,
            summary_max_tokens: 5_000,
            preserve_latest_messages: 6

  def new(opts \\ []) do
    budget = Keyword.get(opts, :prompt_budget, PromptBudget.new())

    %__MODULE__{
      trigger_tokens:
        positive_integer(opts[:trigger_tokens], budget.session_compaction_min_tokens),
      force_tokens: positive_integer(opts[:force_tokens], budget.session_compaction_max_tokens),
      summary_target_tokens:
        positive_integer(opts[:summary_target_tokens], budget.summary_target_tokens),
      summary_max_tokens: positive_integer(opts[:summary_max_tokens], budget.summary_max_tokens),
      preserve_latest_messages:
        nonnegative_integer(
          opts[:preserve_latest_messages],
          budget.summary_preserve_latest_messages
        )
    }
    |> normalize()
  end

  def decision(messages_or_tokens, opts \\ []) do
    policy = Keyword.get(opts, :policy, new(opts))
    tokens = token_count(messages_or_tokens)

    cond do
      tokens >= policy.force_tokens -> :required_before_provider_call
      tokens >= policy.trigger_tokens -> :schedule
      true -> :not_needed
    end
  end

  def token_count(messages) when is_list(messages), do: PromptBudget.messages_tokens(messages)
  def token_count(tokens) when is_integer(tokens), do: max(tokens, 0)
  def token_count(_messages_or_tokens), do: 0

  def active_decision(messages, summary, opts \\ []) do
    messages
    |> active_token_count(summary, opts)
    |> decision(opts)
  end

  def active_token_count(messages, summary, opts \\ [])

  def active_token_count(messages, summary, opts) when is_list(messages) do
    token_count(active_messages(messages, summary, opts)) + summary_token_count(summary)
  end

  def active_token_count(_messages, _summary, _opts), do: 0

  def active_messages(messages, summary, opts \\ [])

  def active_messages(messages, %SessionSummary{source_end_sequence: sequence}, _opts)
      when is_list(messages) and is_integer(sequence) do
    messages_after_sequence(messages, sequence)
  end

  def active_messages(messages, %{source_end_sequence: sequence}, _opts)
      when is_list(messages) and is_integer(sequence) do
    messages_after_sequence(messages, sequence)
  end

  def active_messages(messages, %SessionSummary{}, opts) when is_list(messages) do
    latest_messages(messages, opts)
  end

  def active_messages(messages, %{}, opts) when is_list(messages) do
    latest_messages(messages, opts)
  end

  def active_messages(messages, _summary, _opts) when is_list(messages), do: messages

  def compactable_messages(messages, opts \\ []) when is_list(messages) do
    policy = Keyword.get(opts, :policy, new(opts))
    preserve = min(policy.preserve_latest_messages, length(messages))

    messages
    |> Enum.filter(&compactable_message?/1)
    |> Enum.drop(-preserve)
  end

  def latest_messages(messages, opts \\ []) when is_list(messages) do
    policy = Keyword.get(opts, :policy, new(opts))

    messages
    |> Enum.filter(&latest_message?/1)
    |> Enum.take(-policy.preserve_latest_messages)
  end

  def summary_character_target(%__MODULE__{} = policy) do
    PromptBudget.token_to_character_budget(policy.summary_target_tokens)
  end

  def summary_character_max(%__MODULE__{} = policy) do
    PromptBudget.token_to_character_budget(policy.summary_max_tokens)
  end

  defp compactable_message?(%Message{role: role, content_redacted: content})
       when role in ["user", "assistant"] and is_binary(content),
       do: String.trim(content) != ""

  defp compactable_message?(_message), do: false

  defp latest_message?(%Message{role: role}), do: role in ["user", "assistant"]
  defp latest_message?(_message), do: false

  defp messages_after_sequence(messages, sequence) do
    messages
    |> Enum.filter(&latest_message?/1)
    |> Enum.filter(fn
      %Message{sequence: message_sequence} when is_integer(message_sequence) ->
        message_sequence > sequence

      _message ->
        true
    end)
  end

  defp summary_token_count(%SessionSummary{summary_token_estimate: tokens})
       when is_integer(tokens) and tokens > 0,
       do: tokens

  defp summary_token_count(%SessionSummary{summary_text_redacted: text}) when is_binary(text),
    do: PromptBudget.estimate_tokens(text)

  defp summary_token_count(%{summary_token_estimate: tokens})
       when is_integer(tokens) and tokens > 0,
       do: tokens

  defp summary_token_count(%{summary_text_redacted: text}) when is_binary(text),
    do: PromptBudget.estimate_tokens(text)

  defp summary_token_count(_summary), do: 0

  defp normalize(%__MODULE__{} = policy) do
    %{
      policy
      | force_tokens: max(policy.force_tokens, policy.trigger_tokens),
        summary_max_tokens: max(policy.summary_max_tokens, policy.summary_target_tokens)
    }
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp nonnegative_integer(value, _default) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value, default), do: default
end
