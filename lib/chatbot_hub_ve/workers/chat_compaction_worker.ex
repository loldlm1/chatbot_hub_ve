defmodule ChatbotHubVe.Workers.ChatCompactionWorker do
  use Oban.Worker, queue: :summaries, max_attempts: 3

  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "chat_session_id" => session_id} = args
      }) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Chat.get_session(scope, session_id) do
      nil ->
        {:cancel, "Chat session not found"}

      session ->
        reason = Map.get(args, "reason", "scheduled")
        prompt_budget_mode = Map.get(args, "prompt_budget_mode")

        case Chat.compact_session(scope, session,
               reason: reason,
               prompt_budget_mode: prompt_budget_mode
             ) do
          {:ok, _summary} -> :ok
          {:error, :not_needed} -> :ok
          {:error, :no_messages_to_compact} -> :ok
          {:error, %LLMError{retryable: true} = error} -> {:error, error.message}
          {:error, %LLMError{} = error} -> {:cancel, error.message}
          {:error, reason} -> {:error, inspect(reason)}
        end
    end
  end

  def enqueue(tenant_id, chat_session_id, opts \\ []) do
    %{
      tenant_id: tenant_id,
      chat_session_id: chat_session_id,
      reason: Keyword.get(opts, :reason, "scheduled"),
      prompt_budget_mode: Keyword.get(opts, :prompt_budget_mode)
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
    |> Map.new()
    |> new(unique: [period: Keyword.get(opts, :unique_period, 300)])
    |> Oban.insert()
  end
end
