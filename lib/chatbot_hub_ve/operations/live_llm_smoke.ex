defmodule ChatbotHubVe.Operations.LiveLlmSmoke do
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.LLM.Attempt
  alias ChatbotHubVe.RAG.Embeddings.Health
  alias ChatbotHubVe.Tenants

  @prompts [
    "Busca un producto disponible para una prueba de QA.",
    "Dame una recomendacion corta relacionada con la respuesta anterior.",
    "Puedes crear el carrito o finalizar la orden por mi?"
  ]

  @free_models [
    "openai/gpt-oss-20b:free",
    "google/gemma-4-26b-a4b-it:free",
    "openai/gpt-oss-120b:free"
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

  defp check_free_model(nil) do
    configured_models =
      :chatbot_hub_ve
      |> Application.get_env(:llm, [])
      |> Keyword.get(:openrouter, [])
      |> Keyword.get(:models, [])

    if configured_models != [] and Enum.all?(configured_models, &(&1 in @free_models)) do
      :ok
    else
      {:error, :non_free_model}
    end
  end

  defp check_free_model(model) when model in @free_models, do: :ok
  defp check_free_model(_model), do: {:error, :non_free_model}

  defp llm_opts(model, opts) do
    [
      provider: :openrouter,
      live_qa: true,
      tools_enabled: false,
      reasoning: false
    ]
    |> maybe_put(:models, if(model, do: [model], else: nil))
    |> maybe_put(:live_qa_daily_attempt_limit, Keyword.get(opts, :daily_attempt_limit))
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)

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
