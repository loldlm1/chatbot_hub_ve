defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget do
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message

  @chars_per_token 4

  defstruct target_input_tokens: 5_120,
            normal_input_cap_tokens: 8_192,
            soft_overflow_tokens: 10_240,
            hard_input_cap_tokens: 12_288,
            session_compaction_min_tokens: 12_000,
            session_compaction_max_tokens: 16_000,
            summary_target_tokens: 2_000,
            summary_max_tokens: 5_000,
            summary_preserve_latest_messages: 6,
            max_completion_tokens: 2_000,
            metadata: %{}

  def new(opts \\ []) do
    opts =
      llm_config()
      |> Keyword.get(:prompt_budget, [])
      |> Keyword.merge(opts)
      |> apply_budget_profile()

    %__MODULE__{
      target_input_tokens: positive_integer(opts[:target_input_tokens], 5_120),
      normal_input_cap_tokens: positive_integer(opts[:normal_input_cap_tokens], 8_192),
      soft_overflow_tokens: positive_integer(opts[:soft_overflow_tokens], 10_240),
      hard_input_cap_tokens: positive_integer(opts[:hard_input_cap_tokens], 12_288),
      session_compaction_min_tokens:
        positive_integer(opts[:session_compaction_min_tokens], 12_000),
      session_compaction_max_tokens:
        positive_integer(opts[:session_compaction_max_tokens], 16_000),
      summary_target_tokens: positive_integer(opts[:summary_target_tokens], 2_000),
      summary_max_tokens: positive_integer(opts[:summary_max_tokens], 5_000),
      summary_preserve_latest_messages:
        positive_integer(opts[:summary_preserve_latest_messages], 6),
      max_completion_tokens:
        positive_integer(opts[:max_completion_tokens] || llm_config()[:max_output_tokens], 2_000),
      metadata: opts[:metadata] || %{}
    }
    |> normalize_limits()
  end

  def token_to_character_budget(tokens) when is_integer(tokens) and tokens > 0,
    do: tokens * @chars_per_token

  def token_to_character_budget(_tokens), do: 0

  def estimate_tokens(content) when is_binary(content) do
    content = String.trim(content)

    if content == "" do
      0
    else
      max(div(String.length(content) + (@chars_per_token - 1), @chars_per_token), 1)
    end
  end

  def estimate_tokens(_content), do: 0

  def messages_tokens(messages) when is_list(messages) do
    Enum.reduce(messages, 0, fn
      %Message{} = message, total -> total + estimate_tokens(message.content) + 4
      %{content_redacted: content}, total -> total + estimate_tokens(content) + 4
      %{content: content}, total -> total + estimate_tokens(content) + 4
      _message, total -> total
    end)
  end

  def messages_tokens(_messages), do: 0

  def compact_session?(messages_or_tokens, opts \\ [])

  def compact_session?(tokens, opts) when is_integer(tokens) do
    budget = new(opts)
    tokens >= budget.session_compaction_min_tokens
  end

  def compact_session?(messages, opts) when is_list(messages) do
    messages
    |> messages_tokens()
    |> compact_session?(opts)
  end

  def compact_session?(_messages_or_tokens, _opts), do: false

  def within_hard_cap?(messages_or_tokens, opts \\ [])

  def within_hard_cap?(tokens, opts) when is_integer(tokens) do
    tokens <= new(opts).hard_input_cap_tokens
  end

  def within_hard_cap?(messages, opts) when is_list(messages) do
    messages
    |> messages_tokens()
    |> within_hard_cap?(opts)
  end

  def within_hard_cap?(_messages_or_tokens, _opts), do: false

  defp normalize_limits(%__MODULE__{} = budget) do
    %{
      budget
      | normal_input_cap_tokens: max(budget.normal_input_cap_tokens, budget.target_input_tokens),
        soft_overflow_tokens: max(budget.soft_overflow_tokens, budget.normal_input_cap_tokens),
        hard_input_cap_tokens: max(budget.hard_input_cap_tokens, budget.soft_overflow_tokens),
        session_compaction_max_tokens:
          max(budget.session_compaction_max_tokens, budget.session_compaction_min_tokens),
        summary_max_tokens: max(budget.summary_max_tokens, budget.summary_target_tokens),
        summary_target_tokens:
          min(budget.summary_target_tokens, budget.session_compaction_min_tokens)
    }
  end

  defp apply_budget_profile(opts) do
    case opts[:mode] || opts[:budget_mode] do
      "8k" ->
        opts |> Keyword.merge(profile_8k()) |> Keyword.put(:metadata, %{budget_mode: "8k"})

      :"8k" ->
        opts |> Keyword.merge(profile_8k()) |> Keyword.put(:metadata, %{budget_mode: "8k"})

      "16k" ->
        opts |> Keyword.merge(profile_16k()) |> Keyword.put(:metadata, %{budget_mode: "16k"})

      :"16k" ->
        opts |> Keyword.merge(profile_16k()) |> Keyword.put(:metadata, %{budget_mode: "16k"})

      "32k" ->
        opts |> Keyword.merge(profile_32k()) |> Keyword.put(:metadata, %{budget_mode: "32k"})

      :"32k" ->
        opts |> Keyword.merge(profile_32k()) |> Keyword.put(:metadata, %{budget_mode: "32k"})

      _other ->
        opts
    end
  end

  defp profile_8k do
    [
      target_input_tokens: 6_400,
      normal_input_cap_tokens: 8_192,
      soft_overflow_tokens: 9_216,
      hard_input_cap_tokens: 10_240,
      session_compaction_min_tokens: 8_192,
      session_compaction_max_tokens: 10_240,
      summary_target_tokens: 1_200,
      summary_max_tokens: 2_400,
      summary_preserve_latest_messages: 8
    ]
  end

  defp profile_16k do
    [
      target_input_tokens: 12_000,
      normal_input_cap_tokens: 16_384,
      soft_overflow_tokens: 18_432,
      hard_input_cap_tokens: 20_480,
      session_compaction_min_tokens: 16_000,
      session_compaction_max_tokens: 20_000,
      summary_target_tokens: 2_000,
      summary_max_tokens: 4_000,
      summary_preserve_latest_messages: 12
    ]
  end

  defp profile_32k do
    [
      target_input_tokens: 24_000,
      normal_input_cap_tokens: 32_768,
      soft_overflow_tokens: 36_864,
      hard_input_cap_tokens: 40_960,
      session_compaction_min_tokens: 32_000,
      session_compaction_max_tokens: 40_000,
      summary_target_tokens: 3_000,
      summary_max_tokens: 6_000,
      summary_preserve_latest_messages: 16
    ]
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp llm_config, do: Application.get_env(:agentic_assistant_platform_ve, :llm, [])
end
