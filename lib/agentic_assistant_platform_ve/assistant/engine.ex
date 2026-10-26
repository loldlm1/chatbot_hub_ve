defmodule AgenticAssistantPlatformVe.Assistant.Engine do
  @moduledoc "A scoped native agent with no checkpoint, long-term memory, retry or hosted trace capabilities."
  alias AgenticAssistantPlatformVe.Assistant.{
    Audit,
    Context,
    ConversationState,
    ExecutionGuard,
    Policy,
    Tools
  }

  alias AgenticAssistantPlatformVe.{Providers, Tenants}
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias BeamWeaver.Agent
  alias BeamWeaver.Agent.Middleware.ToolCallNormalization
  alias BeamWeaver.Core.Error
  alias BeamWeaver.Stream.{Envelope, Events}

  def run(scope, snapshot, opts \\ []) do
    with {:ok, context} <-
           Context.build(scope, snapshot, Keyword.take(opts, [:input_token_budget])),
         {:ok, models} <- models(scope),
         context = Context.bind_models(context, models),
         {:ok, run} <-
           Audit.start(scope, Map.put(context.snapshot, :config_hash, context.config_hash)) do
      execute(scope, context, models, run, opts)
    else
      {:error, :not_found} -> {:error, :provider_unavailable}
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :execution_failed}
    end
  end

  defp models(scope) do
    # Native streaming probes use function_exported?/3 on struct adapters. Load
    # our known implementation before adoption so a cold VM cannot choose invoke.
    with {:module, AgenticAssistantPlatformVe.Providers.Model} <-
           Code.ensure_loaded(AgenticAssistantPlatformVe.Providers.Model),
         {:ok, primary} <- Providers.model(scope, :primary) do
      case Providers.model(scope, :fallback) do
        {:ok, fallback} -> {:ok, [primary, fallback]}
        {:error, :not_found} -> {:ok, [primary]}
        error -> error
      end
    end
  end

  defp execute(scope, context, models, run, opts) do
    guard_opts =
      Keyword.take(opts, [
        :resolve_connection,
        :admission,
        :cooldown,
        :timeout,
        :execution_check,
        :live_acceptance,
        :max_output_bytes
      ])
      |> Keyword.put(:audit_run, run)

    case ExecutionGuard.open(scope, models, guard_opts) do
      {:ok, guard} ->
        try do
          if ready = opts[:on_guard], do: ready.(guard)
          result = generate(scope, context, models, guard, opts)
          finish(scope, run, guard, result)
        rescue
          _ -> finish(scope, run, guard, {:error, :execution_failed})
        catch
          _, _ -> finish(scope, run, guard, {:error, :execution_failed})
        after
          ExecutionGuard.close(guard)
        end

      _ ->
        Audit.finish_run(scope, run.id, :failed, %{})
        {:error, :execution_failed}
    end
  end

  defp generate(scope, context, [primary | _] = models, guard, opts) do
    with {:ok, proposed} <- ConversationState.propose(context, models, guard),
         {:ok, agent} <-
           Agent.build(
             name: "tenant_read_assistant",
             model: primary,
             system_prompt: context.system_prompt,
             tools:
               Tools.native(
                 scope,
                 guard,
                 Keyword.take(opts, [:use_embeddings])
                 |> Keyword.put(:retrieval_snapshot, context.snapshot)
               ),
             model_opts: [stream: true, max_tokens: context.limits.answer_tokens, trace: false],
             middleware: [
               ToolCallNormalization.new(max_argument_chars: :unlimited),
               %Policy{
                 scope: scope,
                 guard: guard,
                 input_token_budget: context.limits.input_token_budget
               },
               ConversationState.fallback(models, guard)
             ],
             capability_profile: false,
             validate_tools: false,
             recursion_limit: 12,
             tool_timeout: 6_000,
             step_timeout: 50_000,
             run_timeout: 120_000
           ),
         {:ok, stream} <-
           Agent.stream_events(agent, %{messages: proposed.messages},
             live: true,
             stream_mode: :events,
             max_buffer: 128,
             overflow: :block,
             stream_timeout: 120_000,
             trace: false,
             context: %{assistant_guard: guard}
           ),
         {:ok, text} <- consume(stream, guard, opts),
         :ok <- ExecutionGuard.check(guard),
         {:ok, _} <- Tenants.ensure_active_scope(scope) do
      {text, _} = Redactor.redact(text)
      {:ok, %{text: text, summary: proposed.summary, citations: []}}
    else
      {:error, %Error{type: type}} -> {:error, safe_reason(type)}
      {:error, reason} when is_atom(reason) -> {:error, safe_reason(reason)}
      _ -> {:error, :execution_failed}
    end
  end

  @doc false
  def consume(stream, guard, opts) do
    result =
      Enum.reduce_while(stream, {:ok, [], "", 0, %{}}, fn envelope,
                                                          {:ok, chunks, pending, bytes, tools} =
                                                            acc ->
        with :ok <- ExecutionGuard.check(guard) do
          case project(envelope) do
            {:delta, _text} when map_size(tools) > 0 ->
              {:halt, fail_pending_tools(opts, tools)}

            {:delta, text} when is_binary(text) ->
              if String.valid?(text) and byte_size(text) + bytes <= 65_536 do
                {ready, pending} = Redactor.stream_push(pending, text)

                case emit_text(opts, ready) do
                  :ok -> {:cont, {:ok, [ready | chunks], pending, bytes + byte_size(text), tools}}
                  _ -> {:halt, {:error, :event_unavailable}}
                end
              else
                {:halt, {:error, :output_limit}}
              end

            {:tool_start, id, name} ->
              case emit(opts, %{type: :tool_status, name: name, phase: :started}) do
                :ok -> {:cont, {:ok, chunks, pending, bytes, Map.put(tools, id, name)}}
                _ -> {:halt, {:error, :event_unavailable}}
              end

            {:tool_finish, id, phase} ->
              case Map.pop(tools, id) do
                {nil, _} ->
                  {:cont, acc}

                {name, remaining} ->
                  case emit(opts, %{type: :tool_status, name: name, phase: phase}) do
                    :ok -> {:cont, {:ok, chunks, pending, bytes, remaining}}
                    _ -> {:halt, {:error, :event_unavailable}}
                  end
              end

            {:error, type} ->
              {:halt, {:error, safe_reason(type)}}

            :ignore ->
              {:cont, acc}
          end
        else
          error -> {:halt, error}
        end
      end)

    case result do
      {:ok, _, _, _, tools} when map_size(tools) > 0 ->
        failure = fail_pending_tools(opts, tools)
        ExecutionGuard.cancel(guard)
        failure

      {:ok, [], "", _, _} ->
        {:error, :invalid_provider_response}

      {:ok, chunks, pending, _, _} ->
        {last, _} = Redactor.redact(pending)

        with :ok <- ExecutionGuard.check(guard), :ok <- emit_text(opts, last) do
          text = [last | chunks] |> Enum.reverse() |> IO.iodata_to_binary()
          if text == "", do: {:error, :invalid_provider_response}, else: {:ok, text}
        end

      {:error, _} = error ->
        ExecutionGuard.cancel(guard)
        error
    end
  end

  defp fail_pending_tools(opts, tools) do
    Enum.reduce_while(Map.values(tools), {:error, :tool_unavailable}, fn name, failure ->
      case emit(opts, %{type: :tool_status, name: name, phase: :failed}) do
        :ok -> {:cont, failure}
        _ -> {:halt, {:error, :event_unavailable}}
      end
    end)
  end

  defp emit_text(_opts, ""), do: :ok
  defp emit_text(opts, text), do: emit(opts, %{type: :delta, text: text})

  # Construct new values; never forward native envelopes, message chunks, graph
  # state, reasoning, tool input/output, provider metadata or Done.result.
  defp project(%Envelope{event: %Events.Token{text: text}}), do: {:delta, text}

  defp project(%Envelope{event: %Events.ToolStart{tool_name: name, tool_call_id: id}})
       when name in ["search_products", "read_product_facts"] and is_binary(id) and
              byte_size(id) <= 256,
       do: {:tool_start, id, name}

  defp project(%Envelope{event: %Events.ToolFinish{tool_call_id: id}}),
    do: {:tool_finish, id, :completed}

  defp project(%Envelope{event: %Events.ToolError{tool_call_id: id}}),
    do: {:tool_finish, id, :failed}

  defp project(%Envelope{event: %Events.Error{error: %Error{type: type}}}), do: {:error, type}

  defp project(%Envelope{event: %Events.Error{error: type}}) when is_atom(type),
    do: {:error, type}

  defp project(%Envelope{event: %Events.Error{}}), do: {:error, :execution_failed}

  defp project(%Envelope{event: %Events.Debug{payload: %{type: :interrupt}}}),
    do: {:error, :execution_failed}

  defp project(_), do: :ignore

  defp emit(opts, event) do
    case opts[:on_event] do
      nil -> :ok
      callback when is_function(callback, 1) -> callback.(event)
      _ -> {:error, :event_unavailable}
    end
  end

  defp finish(scope, run, guard, result) do
    counters = ExecutionGuard.snapshot(guard)

    status =
      case result do
        {:ok, _} -> :completed
        {:error, :cancelled} -> :cancelled
        _ -> :failed
      end

    check = fn ->
      with :ok <- ExecutionGuard.check(guard),
           {:ok, _} <- Tenants.ensure_active_scope(scope),
           do: :ok
    end

    gate = if status == :completed, do: check, else: fn -> :ok end

    case Audit.finish_run(scope, run.id, status, counters, execution_check: gate) do
      {:ok, _} ->
        case result do
          {:ok, value} ->
            with :ok <- check.(),
                 {:ok, citations} <- Tools.citations(scope, guard),
                 :ok <- check.(),
                 do: {:ok, value |> Map.put(:run_id, run.id) |> Map.put(:citations, citations)}

          error ->
            error
        end

      {:error, reason}
      when reason in [
             :cancelled,
             :deadline_exceeded,
             :tenant_inactive,
             :forbidden,
             :invalid_scope,
             :not_found
           ] ->
        target = if reason == :cancelled, do: :cancelled, else: :failed
        Audit.finish_run(scope, run.id, target, counters)
        {:error, reason}

      _ ->
        {:error, :accounting_unavailable}
    end
  end

  defp safe_reason(type)
       when type in [
              :provider_unavailable,
              :provider_timeout,
              :rate_limited,
              :provider_cooldown,
              :output_limit,
              :cancelled,
              :forbidden,
              :request_limit,
              :accounting_unavailable,
              :invalid_provider_response,
              :tenant_inactive,
              :deadline_exceeded,
              :provider_authentication_failed,
              :capacity_limited,
              :invalid_scope,
              :not_found,
              :invalid_request,
              :tool_round_limit,
              :tool_call_limit,
              :invalid_tool_call,
              :tool_unavailable,
              :context_limit,
              :summary_unavailable,
              :event_unavailable,
              :stale_attempt,
              :stale_conversation,
              :session_expired,
              :session_closed
            ],
       do: type

  defp safe_reason(_), do: :execution_failed
end
