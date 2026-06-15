defmodule AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunnerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgentMemory
  alias AgenticAssistantPlatformVe.AgentMemory.Contracts.MemoryDerivationContract
  alias AgenticAssistantPlatformVe.AgentMemory.Prompts.MemoryDeriver
  alias AgenticAssistantPlatformVe.AgentMemory.ReasoningAttemptRunner
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage

  defmodule InvalidDerivationThenSuccessProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(request, _opts) do
      case Process.get(:memory_runner_invalid_seen?) do
        true ->
          Response.new(%{
            content: Jason.encode!(valid_derivation_output()),
            provider: "fake",
            model: request.model,
            usage: Usage.new(%{input_tokens: 12, output_tokens: 7}),
            latency_ms: 1
          })

        _other ->
          Process.put(:memory_runner_invalid_seen?, true)

          Response.new(%{
            content: "not-json",
            provider: "fake",
            model: request.model,
            usage: Usage.new(%{input_tokens: 10, output_tokens: 3}),
            latency_ms: 1
          })
      end
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}

    defp valid_derivation_output do
      %{
        "observations" => [],
        "assistant_commitments" => [],
        "negative_findings" => [],
        "candidate_conclusions" => [],
        "peer_card_entries" => [],
        "contradictions" => []
      }
    end
  end

  defmodule RefusalProvider do
    @behaviour AgenticAssistantPlatformVe.LLM.Provider

    @impl true
    def complete(_request, _opts) do
      {:error,
       Error.invalid_response("Provider refused", %{
         "contract_failure" => "missing_message_content",
         "message_refusal_present" => true,
         "raw_response" => "must not persist"
       })}
    end

    @impl true
    def stream(_request, _opts), do: {:error, Error.invalid_request("not used")}
  end

  setup do
    scope = scope_fixture()
    chat_session = chat_session_fixture(scope)
    message = chat_message_fixture(scope, chat_session, "Necesito bombas para pozo")
    {:ok, memory_session} = AgentMemory.upsert_session(scope, chat_session)

    {:ok, event} =
      AgentMemory.append_event(scope, memory_session, %{
        event_key: "runner:#{message.id}",
        event_type: "user_message",
        role: "user",
        content_redacted: message.content_redacted,
        source_start_sequence: message.sequence,
        source_end_sequence: message.sequence,
        source_message_ids: [message.id],
        privacy_class: "redacted_message",
        retention_policy: "recent_7d",
        expires_at: future()
      })

    %{scope: scope, memory_session: memory_session, message: message, event: event}
  end

  test "persists failed and retried runtime attempts with safe metadata", context do
    Process.delete(:memory_runner_invalid_seen?)

    assert {:ok, result} =
             ReasoningAttemptRunner.complete(
               context.scope,
               context.memory_session,
               request(context),
               [
                 provider: :fake,
                 provider_module: InvalidDerivationThenSuccessProvider,
                 model: "fake:test",
                 skip_model_catalog_validation: true,
                 structured_outputs: true,
                 response_format: MemoryDerivationContract.response_format(),
                 llm_response_retry_budget: 1
               ],
               attempt_attrs: attempt_attrs(context),
               validator: &parse_derivation_response/1
             )

    assert length(result.attempts) == 2
    [failed_attempt, succeeded_attempt] = result.attempts

    assert failed_attempt.status == "failed"
    assert failed_attempt.error_type == "invalid_response"
    assert failed_attempt.metadata["contract_failure"] == "invalid_json"
    assert failed_attempt.metadata["response_retry_decision"] == "route_retry"
    assert failed_attempt.metadata["retry_policy"] == "structured_contract_retry"

    assert succeeded_attempt.status == "succeeded"
    assert succeeded_attempt.provider == "fake"
    assert succeeded_attempt.model == "fake:test"
    assert succeeded_attempt.metadata["retry_policy"] == "structured_contract_retry"

    assert succeeded_attempt.sanitized_output["schema_name"] ==
             MemoryDerivationContract.schema_name()

    refute inspect(failed_attempt.metadata) =~ "must not persist"
    refute inspect(succeeded_attempt.metadata) =~ "raw_response"
  end

  test "keeps refusal terminal and records a single failed attempt", context do
    assert {:error, result} =
             ReasoningAttemptRunner.complete(
               context.scope,
               context.memory_session,
               request(context),
               [
                 provider: :fake,
                 provider_module: RefusalProvider,
                 model: "fake:test",
                 skip_model_catalog_validation: true,
                 structured_outputs: true,
                 response_format: MemoryDerivationContract.response_format()
               ],
               attempt_attrs: attempt_attrs(context),
               validator: &parse_derivation_response/1
             )

    assert [failed_attempt] = result.attempts
    assert failed_attempt.status == "failed"
    assert failed_attempt.metadata["message_refusal_present"] == true
    assert failed_attempt.metadata["response_retry_decision"] == "terminal_phase_failure"
    refute inspect(failed_attempt.metadata) =~ "must not persist"
  end

  defp request(context) do
    {:ok, request} =
      MemoryDeriver.build_request(
        context.scope,
        context.memory_session,
        [context.event],
        max_events: 1
      )

    request
  end

  defp attempt_attrs(context) do
    selected_metadata = MemoryDeriver.selected_metadata([context.event])

    %{
      attempt_type: "memory_derivation",
      schema_name: MemoryDerivationContract.schema_name(),
      schema_version: MemoryDerivationContract.schema_version(),
      schema_hash: MemoryDerivationContract.schema_hash(),
      input_hash: selected_metadata["input_hash"],
      source_start_sequence: selected_metadata["source_start_sequence"],
      source_end_sequence: selected_metadata["source_end_sequence"],
      source_message_ids: [context.message.id],
      source_event_ids: [context.event.id],
      metadata: %{
        "task" => "memory_derivation",
        "raw_prompt" => "must not persist"
      }
    }
  end

  defp parse_derivation_response(%Response{} = response) do
    case MemoryDerivationContract.parse(response.content) do
      {:ok, output} ->
        {:ok, output}

      {:error, reason} ->
        {:error,
         Error.invalid_response("Memory derivation output failed contract", %{
           "contract_failure" => inspect(reason)
         })}
    end
  end

  defp future, do: DateTime.add(DateTime.utc_now(:second), 7, :day)
end
