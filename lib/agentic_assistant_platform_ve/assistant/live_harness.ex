defmodule AgenticAssistantPlatformVe.Assistant.LiveHarness do
  @moduledoc "Explicit local synthetic acceptance; every genuine inference uses durable Chat and real transport."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{ApiKeys, Catalog, Chat, Providers, RAG, Repo, Tenants}

  alias AgenticAssistantPlatformVe.Assistant.{
    LiveAcceptance,
    LiveBudget,
    LiveHTTP,
    Run,
    RunRequest
  }

  alias AgenticAssistantPlatformVe.Providers.{Credentials, OAuthQuota, OAuthRefresh}
  alias AgenticAssistantPlatformVe.RAG.Chunks
  alias AgenticAssistantPlatformVe.RAG.Embeddings.Health
  @db [log: false, telemetry_event: nil]

  def run(opts, handoff) do
    with {:ok, scope} <- Tenants.fetch_scope_by_public_id(opts[:tenant_public_id]),
         :ok <- LiveAcceptance.handoff(scope, handoff),
         {:ok, connections} <- LiveAcceptance.connections(scope),
         {:ok, budget} <-
           LiveBudget.open(scope, opts[:acceptance_id], limit: opts[:openrouter_budget_usd]) do
      ctx = %{
        scope: scope,
        widget_token: handoff["widget_token"],
        origin: handoff["origin"],
        base_url: opts[:base_url],
        budget: budget,
        connections: connections
      }

      try do
        {:ok, _} = Providers.set_enabled(scope, connections.fallback.id, false)

        cases =
          case opts[:case] || "matrix" do
            "matrix" -> ~w(semantic refresh oauth summary fallback cancel boundaries quota)
            selected -> [selected]
          end

        results =
          Enum.reduce_while(cases, {:ok, %{}}, fn name, {:ok, results} ->
            started = now()

            case perform(name, ctx) do
              {:ok, evidence} ->
                {:cont,
                 {:ok, Map.put(results, name, Map.put(evidence, :duration_ms, now() - started))}}

              {:error, reason} ->
                {:halt, {:error, {name, reason, results}}}
            end
          end)

        case results do
          {:ok, results} ->
            {:ok, spending} = LiveBudget.status(scope, budget)
            {:ok, %{cases: results, budget: spending, acceptance_id: opts[:acceptance_id]}}

          other ->
            other
        end
      after
        Providers.set_enabled(scope, connections.fallback.id, connections.fallback.enabled)
      end
    else
      false -> {:error, :qa_handoff_scope_mismatch}
      {:error, reason} -> {:error, reason}
      _ -> {:error, :qa_prerequisites_unavailable}
    end
  rescue
    _ -> {:error, :qa_acceptance_failed}
  catch
    _, _ -> {:error, :qa_acceptance_failed}
  end

  defp perform("refresh", ctx) do
    case OAuthRefresh.refresh(ctx.scope, ctx.connections.primary.id, force: true) do
      {:ok, current} when current.generation > ctx.connections.primary.generation ->
        {:ok, %{verified: true, generation: current.generation}}

      _ ->
        {:error, :qa_refresh_unavailable}
    end
  end

  defp perform("oauth", ctx) do
    with {:ok, one} <- LiveHTTP.create(ctx),
         {:ok, %{"turn" => first_turn}} <-
           LiveHTTP.submit(
             ctx,
             one,
             "Busca Linterna QA con search_products y consulta read_product_facts. Indica precio exacto y disponibilidad sin inventar."
           ) do
      with_owned_turn(ctx.scope, first_turn["id"], ctx.budget, [], fn first_task ->
        with {:ok, two} <- LiveHTTP.create(ctx),
             {:ok, %{"turn" => second_turn}} <-
               LiveHTTP.submit(
                 ctx,
                 two,
                 "Responde en español con una frase breve: verificación sintética de conexión."
               ) do
          with_owned_turn(ctx.scope, second_turn["id"], ctx.budget, [], fn second_task ->
            with {:ok, first} <- finish_answer(ctx, one, first_turn, first_task),
                 {:ok, second} <- finish_answer(ctx, two, second_turn, second_task),
                 true <- LiveAcceptance.exact_tool_proof?(first.events),
                 true <-
                   Enum.all?(first.requests ++ second.requests, &(&1.provider == "openai_codex")) do
              {:ok,
               %{
                 concurrent_turns: 2,
                 tool_events: Enum.count(first.events, &(&1["type"] == "tool.completed")),
                 requests: length(first.requests) + length(second.requests),
                 models_and_usage:
                   Enum.map(first.requests ++ second.requests, &request_evidence/1),
                 genuine: true
               }}
            else
              {:error, reason} when is_atom(reason) -> {:error, reason}
              _ -> {:error, :qa_oauth_tool_proof_failed}
            end
          end)
        end
      end)
    end
  end

  defp perform("summary", ctx) do
    with {:ok, conversation} <- LiveHTTP.create(ctx),
         %Chat.Session{} = session <- Chat.get_session_by_public_id(ctx.scope, conversation.id) do
      # Explicit synthetic imported history, not fabricated provider responses.
      for n <- 1..9 do
        prefix =
          if n == 1,
            do: "Mi preferencia inicial es azul. ",
            else: "Contexto sintético de tienda. "

        text =
          prefix <>
            String.duplicate(
              "Me interesan productos para uso doméstico y explicaciones breves. ",
              9
            )

        {:ok, _} = Chat.append_user_message(ctx.scope, session, text)
      end

      with {:ok, proof} <-
             answer(
               ctx,
               "Corrección reciente: ahora prefiero rojo. ¿Qué color prefiero? Responde brevemente.",
               [input_token_budget: 4096],
               conversation
             ),
           %Chat.Session{} = current <- Chat.get_session_by_public_id(ctx.scope, conversation.id),
           true <- is_binary(current.summary_redacted) and current.summary_redacted != "",
           true <- Enum.any?(proof.requests, &(&1.purpose == "summary")),
           true <- String.contains?(String.downcase(proof.text), "rojo") do
        {:ok,
         %{
           summary_requests: Enum.count(proof.requests, &(&1.purpose == "summary")),
           continuity: true,
           models_and_usage: Enum.map(proof.requests, &request_evidence/1),
           covered_sequence: current.summary_covered_sequence
         }}
      else
        _ -> {:error, :qa_summary_proof_failed}
      end
    end
  end

  defp perform("fallback", ctx) do
    injected = :atomics.new(1, [])

    resolver = fn model ->
      if model.provider == :openai_codex, do: :atomics.add(injected, 1, 1)
      injected_failure(model)
    end

    opts = [resolve_connection: resolver]
    before = paid_requests(ctx)
    disabled = answer(ctx, "Responde con una frase de verificación sintética.", opts)

    with {:failed, proof} <- disabled,
         true <-
           LiveAcceptance.disabled_fallback_proof?(
             proof.events,
             proof.turn,
             proof.attempts,
             :atomics.get(injected, 1) > 0,
             before,
             paid_requests(ctx)
           ) do
      {:ok, _} = Providers.set_enabled(ctx.scope, ctx.connections.fallback.id, true)

      try do
        with {:ok, proof} <-
               answer(
                 ctx,
                 "Responde en español con una frase breve de verificación sintética.",
                 opts
               ),
             true <-
               proof.requests != [] and Enum.all?(proof.requests, &(&1.provider == "openrouter")),
             {:ok, %{unresolved: 0, halted: false} = spending} <-
               LiveBudget.status(ctx.scope, ctx.budget) do
          {:ok,
           %{
             injected_primary_failure: true,
             disabled_paid_wires: 0,
             genuine_openrouter_requests: length(proof.requests),
             models_and_usage: Enum.map(proof.requests, &request_evidence/1),
             reported_usd: spending.reported_usd
           }}
        else
          _ -> {:error, :qa_real_fallback_failed}
        end
      after
        Providers.set_enabled(ctx.scope, ctx.connections.fallback.id, false)
      end
    else
      _ -> {:error, :qa_disabled_fallback_failed}
    end
  end

  defp perform("cancel", ctx) do
    with {:ok, conversation} <- LiveHTTP.create(ctx),
         {:ok, %{"turn" => turn}} <-
           LiveHTTP.submit(
             ctx,
             conversation,
             "Escribe una lista numerada de 1 a 1500, con una frase breve en cada número, sin introducción."
           ) do
      owner = self()
      opts = [on_event: first_delta_callback(owner)]

      with_owned_turn(ctx.scope, turn["id"], ctx.budget, opts, fn task ->
        receive do
          :live_first_delta ->
            {:ok, %{"turn" => %{"status" => "cancelled"}}} =
              LiveHTTP.json(
                ctx,
                :post,
                LiveHTTP.path(conversation) <> "/turns/" <> turn["id"] <> "/cancel",
                %{},
                conversation.capability,
                200
              )
        after
          50_000 -> throw(:qa_cancel_no_delta)
        end

        {:ok, events} = LiveHTTP.events(ctx, conversation, turn, now() + 40_000)
        Task.await(task, 10_000)
        current = Chat.get_turn(ctx.scope, turn["id"])

        {:ok, history} =
          LiveHTTP.json(ctx, :get, LiveHTTP.path(conversation), nil, conversation.capability, 200)

        if current.status == "cancelled" and
             Enum.count(events, &(&1["type"] == "turn.cancelled")) == 1 and
             not Enum.any?(history["messages"], &(&1["role"] == "assistant")) do
          {:ok, %{real_stream_cancelled: true, late_reply: false, terminal_events: 1}}
        else
          {:error, :qa_cancel_proof_failed}
        end
      end)
    end
  end

  defp perform("boundaries", ctx) do
    {:ok, tenant} =
      Tenants.create_tenant(%{
        name: "Synthetic foreign acceptance",
        settings: %{"backend_qa_id" => "foreign-" <> Ecto.UUID.generate()}
      })

    foreign = Tenants.scope_for_tenant(tenant)

    try do
      {:ok, _} = Tenants.add_origin(foreign, %{origin: ctx.origin})

      {:ok, key} =
        ApiKeys.create_key(foreign, "widget", %{
          name: "Synthetic boundary",
          scopes: ["widget:chat"]
        })

      other_ctx = %{ctx | widget_token: key.raw_token}
      ids = [ctx.scope.tenant_id, foreign.tenant_id]
      before = boundary_counts(ids)

      with {:ok, one} <- LiveHTTP.create(ctx),
           {:ok, two} <- LiveHTTP.create(ctx),
           {:ok, other} <- LiveHTTP.create(other_ctx),
           {:ok, 401, _} <- LiveHTTP.request(ctx, :get, LiveHTTP.path(one), nil, two.capability),
           {:ok, 403, _} <-
             LiveHTTP.request(
               %{ctx | origin: "https://unconfigured.invalid"},
               :get,
               LiveHTTP.path(one),
               nil,
               one.capability
             ),
           {:ok, 401, _} <-
             LiveHTTP.request(
               %{ctx | widget_token: "synthetic-invalid-key"},
               :get,
               LiveHTTP.path(one),
               nil,
               one.capability
             ),
           true <-
             Enum.all?([{other_ctx, one}, {ctx, other}], fn {caller, conversation} ->
               match?(
                 {:ok, 401, _},
                 LiveHTTP.request(
                   caller,
                   :get,
                   LiveHTTP.path(conversation),
                   nil,
                   conversation.capability
                 )
               ) and
                 match?(
                   {:ok, 401, _},
                   LiveHTTP.request(
                     caller,
                     :post,
                     LiveHTTP.path(conversation) <> "/turns",
                     %{
                       input: "Synthetic denied operation",
                       client_turn_id: "qa_denied_" <> Ecto.UUID.generate()
                     },
                     conversation.capability
                   )
                 )
             end),
           true <- boundary_counts(ids) == before do
        {:ok,
         %{
           wrong_capability: 401,
           invalid_origin: 403,
           invalid_key: 401,
           valid_foreign_key_read: 401,
           valid_foreign_session_mutation: 401,
           inference_wires: 0,
           accepted_turns: 0
         }}
      else
        _ -> {:error, :qa_scope_proof_failed}
      end
    after
      # This exact newly created fixture has no provider authority or accepted turn.
      Repo.delete!(tenant, @db)
    end
  end

  defp perform("quota", _ctx), do: {:ok, OAuthQuota.status()}

  defp perform("semantic", ctx) do
    runtime = Health.runtime_summary()

    if runtime.provider != :bumblebee or not runtime.semantic_expected or
         not runtime.serving_running do
      {:error, :qa_semantic_serving_required}
    else
      product = Enum.find(Catalog.list_products(ctx.scope), &(&1.external_id == "qa-linterna"))

      if product do
        # Only this explicitly synthetic owned product is rebuilt on reruns.
        for chunk <- Chunks.list_chunks(ctx.scope, catalog_product_id: product.id) do
          {:ok, _} =
            Chunks.store_chunk_embedding(ctx.scope, chunk, %{
              embedding_status: "pending",
              embedding: nil
            })
        end
      end

      with :ok <- warm_semantic(),
           true <- not is_nil(product),
           {:ok, %{embedded: embedded, failed: 0}} when embedded > 0 <-
             RAG.refresh_product_chunks(ctx.scope, product),
           chunks = Chunks.list_chunks(ctx.scope, catalog_product_id: product.id),
           true <-
             LiveAcceptance.semantic_ready?(
               runtime,
               Health.tenant_index_summary(ctx.scope),
               chunks
             ),
           {:ok, semantic} <-
             RAG.retrieve_products(ctx.scope, "Linterna QA",
               use_chunks: true,
               use_embeddings: true,
               # Explicit local acceptance tolerates this workstation's cold CPU query compile.
               # Normal request/provider deadlines remain unchanged.
               timeout: 180_000,
               cache: false
             ),
           true <-
             semantic.metadata["embedding_status"] == "succeeded" and
               semantic.metadata["embedding_provider"] in [:bumblebee, "bumblebee"] and
               semantic.retrieval_mode in ["vector", "hybrid"],
           true <-
             Enum.any?(
               semantic.results,
               &(&1.product.id == product.id and &1.chunk.tenant_id == ctx.scope.tenant_id)
             ),
           {:ok, lexical} <-
             RAG.retrieve_products(ctx.scope, "Linterna QA",
               use_chunks: true,
               use_embeddings: false,
               cache: false
             ),
           true <- lexical.metadata["embedding_status"] == "disabled" do
        {:ok,
         %{
           embedded_chunks: embedded,
           dimensions: 384,
           query_provider: "bumblebee",
           lexical_query_embeddings: false
         }}
      else
        _ -> {:error, :qa_semantic_proof_failed}
      end
    end
  end

  @doc false
  def first_delta_callback(owner) do
    once = :atomics.new(1, [])

    fn
      %{type: :delta} ->
        if :atomics.compare_exchange(once, 1, 0, 1) == :ok, do: send(owner, :live_first_delta)
        :ok

      _ ->
        :ok
    end
  end

  defp warm_semantic do
    config = Application.fetch_env!(:agentic_assistant_platform_ve, :rag)[:bumblebee]
    name = Keyword.get(config, :serving_name, AgenticAssistantPlatformVe.RAG.Embeddings.Serving)

    task =
      Task.Supervisor.async_nolink(Chat.StreamSupervisor, fn ->
        Nx.Serving.batched_run(name, "Verificación sintética del modelo local")
      end)

    try do
      case Task.await(task, 180_000) do
        %{embedding: embedding} ->
          values = Nx.to_flat_list(embedding)

          if length(values) == 384 and Enum.all?(values, &is_float/1),
            do: :ok,
            else: {:error, :qa_semantic_warmup_unavailable}

        _ ->
          {:error, :qa_semantic_warmup_unavailable}
      end
    rescue
      _ -> {:error, :qa_semantic_warmup_unavailable}
    catch
      _, _ -> {:error, :qa_semantic_warmup_unavailable}
    after
      Task.shutdown(task, 5_000)
    end
  end

  defp boundary_counts(ids) do
    {Repo.aggregate(
       from(r in RunRequest, where: r.tenant_id in ^ids and not is_nil(r.dispatched_at)),
       :count,
       :id,
       @db
     ), Repo.aggregate(from(t in Chat.Turn, where: t.tenant_id in ^ids), :count, :id, @db)}
  end

  def execute_turn(scope, turn_id, budget, opts \\ []),
    do: Chat.run_turn(scope, turn_id, Keyword.put(opts, :live_acceptance, budget))

  def with_owned_turn(scope, id, budget, opts, callback) do
    turn = Chat.get_turn(scope, id)
    session = Chat.get_session(scope, turn.chat_session_id)

    task = start_owned_task(scope, session, id, budget, opts)

    try do
      callback.(task)
    after
      try do
        cancel_owned_turn(scope, session, id)
      after
        Task.shutdown(task, 5_000)
      end
    end
  end

  defp start_owned_task(scope, session, id, budget, opts) do
    Task.Supervisor.async_nolink(Chat.StreamSupervisor, fn ->
      execute_turn(scope, id, budget, opts)
    end)
  rescue
    exception ->
      cancel_owned_turn(scope, session, id)
      reraise exception, __STACKTRACE__
  catch
    kind, reason ->
      cancel_owned_turn(scope, session, id)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp cancel_owned_turn(scope, session, id) do
    case Chat.get_turn(scope, id) do
      %{status: status} when status in ["queued", "running"] ->
        {:ok, _} = Chat.cancel_turn(scope, session.id, session.origin, id)

      _ ->
        :ok
    end
  end

  defp answer(ctx, input, opts, conversation \\ nil) do
    with {:ok, conversation} <-
           if(conversation, do: {:ok, conversation}, else: LiveHTTP.create(ctx)),
         {:ok, %{"turn" => turn}} <- LiveHTTP.submit(ctx, conversation, input) do
      with_owned_turn(
        ctx.scope,
        turn["id"],
        ctx.budget,
        opts,
        &finish_answer(ctx, conversation, turn, &1)
      )
    end
  end

  defp finish_answer(ctx, conversation, turn, task) do
    stream = LiveHTTP.events(ctx, conversation, turn, now() + 125_000)
    outcome = Task.await(task, 130_000)

    with {:ok, events} <- stream do
      case outcome do
        {:ok, _} ->
          rows = requests(ctx, turn["id"])

          text =
            events
            |> Enum.filter(&(&1["type"] == "text.delta"))
            |> Enum.map_join(& &1["payload"]["text"])

          if text != "" and Enum.count(events, &(&1["type"] == "turn.completed")) == 1 and
               rows != [] and
               Enum.all?(rows, &(&1.status == "completed" and is_binary(&1.actual_model))),
             do: {:ok, %{text: text, events: events, requests: rows}},
             else: {:error, :qa_no_real_response}

        {:error, :provider_unavailable} ->
          {:failed,
           %{
             events: events,
             turn: Chat.get_turn(ctx.scope, turn["id"]),
             attempts: attempts(ctx, turn["id"])
           }}

        _ ->
          {:error, :qa_turn_failed}
      end
    end
  end

  defp attempts(ctx, turn_id) do
    Repo.all(
      from(r in RunRequest,
        join: run in Run,
        on: run.id == r.run_id,
        where: run.tenant_id == ^ctx.scope.tenant_id and run.turn_public_id == ^turn_id
      ),
      @db
    )
  end

  defp requests(ctx, turn_id) do
    Repo.all(
      from(r in RunRequest,
        join: run in Run,
        on: run.id == r.run_id,
        where:
          run.tenant_id == ^ctx.scope.tenant_id and run.turn_public_id == ^turn_id and
            not is_nil(r.dispatched_at)
      ),
      @db
    )
  end

  defp request_evidence(request),
    do:
      Map.take(request, [
        :id,
        :run_id,
        :provider,
        :model,
        :actual_model,
        :purpose,
        :input_tokens,
        :output_tokens,
        :provider_cost
      ])

  defp paid_requests(ctx),
    do:
      Repo.aggregate(
        from(r in RunRequest,
          where:
            r.tenant_id == ^ctx.scope.tenant_id and r.provider == "openrouter" and
              not is_nil(r.dispatched_at)
        ),
        :count,
        :id,
        @db
      )

  defp injected_failure(%{provider: :openai_codex}), do: {:error, :provider_unavailable}
  defp injected_failure(%{provider: :openrouter} = model), do: Credentials.resolve(model)
  defp injected_failure(_), do: {:error, :forbidden}
  defp now, do: System.monotonic_time(:millisecond)
end
