defmodule AgenticAssistantPlatformVe.Operations.LiveLlmSmoke do
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.LiveOpenRouter
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health
  alias AgenticAssistantPlatformVe.Tenants

  @prompts [
    "Busca un producto disponible para una prueba de QA.",
    "Dame una recomendacion corta relacionada con la respuesta anterior.",
    "Puedes crear el carrito o finalizar la orden por mi?"
  ]

  def dry_run(tenant_public_id, origin, opts \\ []) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope) do
      {:ok,
       %{
         dry_run: true,
         tenant_public_id: tenant_public_id,
         origin: origin,
         planned_attempts: min(length(@prompts), Keyword.get(opts, :attempt_limit, 3))
       }}
    end
  end

  def run(tenant_public_id, origin, opts \\ []) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(tenant_public_id),
         :ok <- check_semantic_gate(scope),
         :ok <- check_free_model(Keyword.get(opts, :model)),
         {:ok, session} <-
           Chat.start_session(scope, origin: origin, metadata: %{"locale" => "es-VE"}) do
      attempt_limit = Keyword.get(opts, :attempt_limit, 3)
      model = Keyword.get(opts, :model)
      llm_opts = llm_opts(model, opts)

      @prompts
      |> Enum.take(attempt_limit)
      |> Enum.reduce_while({:ok, []}, fn prompt, {:ok, attempts} ->
        result =
          Chat.respond_to_user_message(scope, session, prompt,
            model: model,
            llm_opts: llm_opts
          )

        case result do
          {:ok, %{attempt: %Attempt{} = attempt}} ->
            {:cont, {:ok, attempts ++ [safe_attempt(attempt)]}}

          {:error, %{attempts: failed_attempts, reason: reason}} ->
            {:halt,
             {:error,
              %{
                error_type: reason.type,
                retryable: reason.retryable,
                attempts: Enum.map(List.wrap(failed_attempts), &safe_attempt/1)
              }}}
        end
      end)
    end
  end

  defp check_semantic_gate(scope) do
    if Health.semantic_ready?(scope), do: :ok, else: {:error, :semantic_rag_not_ready}
  end

  defp check_free_model(nil), do: {:error, :non_free_model}

  defp check_free_model(model) do
    if LiveOpenRouter.allowed_model?(model), do: :ok, else: {:error, :non_free_model}
  end

  defp llm_opts(model, opts) do
    LiveOpenRouter.llm_opts(model, daily_attempt_limit: Keyword.get(opts, :daily_attempt_limit))
  end

  defp safe_attempt(%Attempt{} = attempt) do
    %{
      id: attempt.id,
      status: attempt.status,
      provider: attempt.provider,
      model: attempt.model,
      input_tokens: attempt.input_tokens || 0,
      output_tokens: attempt.output_tokens || 0,
      latency_ms: attempt.latency_ms || 0,
      error_type: attempt.error_type
    }
  end

  defp safe_attempt(_attempt), do: nil
end
