defmodule AgenticAssistantPlatformVe.LLM.RetryPolicy do
  alias AgenticAssistantPlatformVe.LLM.Error

  def max_attempts(opts \\ []) do
    opts
    |> Keyword.get(:max_attempts, llm_config() |> Keyword.get(:max_attempts, 2))
    |> normalize_max_attempts()
  end

  def retry?(%Error{} = error, attempt_number, max_attempts) do
    Error.retryable?(error) and attempt_number < max_attempts
  end

  def retry?(_error, _attempt_number, _max_attempts), do: false

  defp normalize_max_attempts(value) when is_integer(value) and value > 0, do: min(value, 3)
  defp normalize_max_attempts(_value), do: 1

  defp llm_config, do: Application.get_env(:agentic_assistant_platform_ve, :llm, [])
end
