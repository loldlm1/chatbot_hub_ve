defmodule AgenticAssistantPlatformVe.LLM.AttemptsTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.Usage
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.Event

  test "records started and succeeded attempts with safe metadata" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, %Attempt{} = attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "fake",
               model: "fake:test",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{prompt: "raw", session_public_id: session.public_id}
             })

    assert attempt.tenant_id == scope.tenant_id
    assert attempt.status == "started"
    assert attempt.metadata == %{"session_public_id" => session.public_id}

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(scope, session, "Respuesta",
               metadata: %{provider: "fake"}
             )

    response =
      %Response{
        content: "Respuesta",
        provider: "fake",
        model: "fake:test",
        latency_ms: 12,
        usage:
          Usage.new(%{
            input_tokens: 4,
            output_tokens: 2,
            provider_actual_cost_micros: 9,
            metadata: %{"pricing_scenario_name" => "Fake current"}
          }),
        metadata: %{deterministic: true, provider_response: "raw"}
      }

    assert {:ok, succeeded} = Attempts.mark_succeeded(scope, attempt, response, assistant_message)
    assert succeeded.status == "succeeded"
    assert succeeded.assistant_message_id == assistant_message.id
    assert succeeded.input_tokens == 4
    assert succeeded.output_tokens == 2
    assert succeeded.provider_actual_cost_micros == 9

    assert succeeded.metadata == %{
             "deterministic" => true,
             "pricing_scenario_name" => "Fake current",
             "session_public_id" => session.public_id
           }
  end

  test "records failed attempts and enforces tenant scoping" do
    scope = scope_fixture()
    other_scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "fake",
               model: "fake:test",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{workflow_phase: "answer", route_id: "openrouter/openai/gpt-oss-120b"}
             })

    assert {:error, :not_found} = Attempts.mark_failed(other_scope, attempt, Error.timeout())

    assert {:ok, failed} =
             Attempts.mark_failed(
               scope,
               attempt,
               Error.timeout("Bearer secret123456", %{
                 "provider_retry" => %{"cooldown_ms" => 30_000, "source" => "fallback"}
               }),
               "retrying"
             )

    assert failed.status == "retrying"
    assert failed.error_type == "timeout"
    assert failed.error_message == "[TOKEN]"

    assert failed.metadata == %{
             "failure_category" => "receive_timeout",
             "provider_retry" => %{"cooldown_ms" => 30_000, "source" => "fallback"},
             "route_id" => "openrouter/openai/gpt-oss-120b",
             "workflow_phase" => "answer"
           }

    assert Attempts.list_for_session(scope, session) == [failed]
    assert Attempts.list_for_session(other_scope, session) == []
  end

  test "records organization-owned attempts without tenant usage side effects" do
    tenant = tenant_fixture()
    tenant_scope = AgenticAssistantPlatformVe.Tenants.scope_for_tenant(tenant)
    organization = organization_fixture()
    organization_tenant_fixture(organization, tenant)
    {:ok, assistant} = Assistants.ensure_default_organization_assistant(organization)
    knowledge_scope = Assistants.get_default_knowledge_scope(assistant)
    {:ok, _scope_tenant} = Assistants.add_scope_tenant(knowledge_scope, tenant)
    {:ok, runtime_scope} = RuntimeScope.from_organization_assistant(assistant)

    other_organization = organization_fixture()
    {:ok, other_assistant} = Assistants.ensure_default_organization_assistant(other_organization)
    {:ok, other_runtime_scope} = RuntimeScope.from_organization_assistant(other_assistant)

    session = chat_session_fixture(runtime_scope)
    user_message = chat_message_fixture(runtime_scope, session, "Busco zapatos rojos")

    assert {:ok, %Attempt{} = attempt} =
             Attempts.create_started(runtime_scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "fake",
               model: "fake:test",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "organization prompt"),
               input_message_count: 2,
               metadata: %{prompt: "raw", session_public_id: session.public_id}
             })

    assert attempt.scope_type == "organization"
    assert attempt.tenant_id == nil
    assert attempt.organization_id == organization.id
    assert attempt.assistant_id == assistant.id
    assert attempt.status == "started"
    assert attempt.metadata == %{"session_public_id" => session.public_id}

    assert {:ok, %{message: assistant_message}} =
             Chat.append_assistant_message(runtime_scope, session, "Respuesta")

    response =
      %Response{
        content: "Respuesta",
        provider: "fake",
        model: "fake:test",
        usage: Usage.new(%{input_tokens: 4, output_tokens: 2}),
        metadata: %{deterministic: true}
      }

    assert {:ok, succeeded} =
             Attempts.mark_succeeded(runtime_scope, attempt, response, assistant_message)

    assert succeeded.status == "succeeded"
    assert succeeded.scope_type == "organization"
    assert succeeded.tenant_id == nil
    assert succeeded.organization_id == organization.id
    assert succeeded.assistant_id == assistant.id

    assert Attempts.list_for_session(runtime_scope, session) == [succeeded]
    assert Attempts.list_for_session(other_runtime_scope, session) == []
    assert Attempts.list_for_session(tenant_scope, session) == []
    refute Repo.get_by(Event, idempotency_key: "llm_attempt:#{succeeded.id}:succeeded")
  end

  test "keeps safe structured-output request proof despite request-like key names" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{
                 "structured_output_requested" => true,
                 "structured_output_strict" => true,
                 "structured_output_schema_name" => "assistant_turn_plan",
                 "structured_output_schema_sha256" => String.duplicate("a", 64),
                 "response_format_sent" => true,
                 "provider_response" => "raw body must be removed"
               }
             })

    assert attempt.metadata["structured_output_requested"] == true
    assert attempt.metadata["response_format_sent"] == true
    refute Map.has_key?(attempt.metadata, "provider_response")
  end

  test "redacts sensitive values under otherwise safe metadata keys" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    long_phase = String.duplicate("phase-", 120)

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openrouter/deepseek/deepseek-v4-flash",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => long_phase,
                 "route_id" => "openrouter/deepseek/deepseek-v4-flash Bearer abcdefghijklmnop",
                 "provider_retry" => %{
                   "source" => "fallback Bearer nestedsecrettoken",
                   "raw_response" => "private response"
                 },
                 "hidden_reasoning" => "private chain of thought",
                 "reasoning" => %{"content" => "private reasoning"},
                 "candidate_route_ids" =>
                   Enum.map(1..60, &"openrouter/model-#{&1}-aapv_wgt_secret_token")
               }
             })

    assert String.length(attempt.metadata["workflow_phase"]) == 500
    assert attempt.metadata["route_id"] == "openrouter/deepseek/deepseek-v4-flash [TOKEN]"
    assert attempt.metadata["provider_retry"]["source"] == "fallback [TOKEN]"
    refute Map.has_key?(attempt.metadata["provider_retry"], "raw_response")
    refute Map.has_key?(attempt.metadata, "hidden_reasoning")
    refute Map.has_key?(attempt.metadata, "reasoning")
    assert length(attempt.metadata["candidate_route_ids"]) == 50
    assert Enum.all?(attempt.metadata["candidate_route_ids"], &String.contains?(&1, "[TOKEN]"))
    refute inspect(attempt.metadata) =~ "private"
    refute inspect(attempt.metadata) =~ "secret_token"
    refute inspect(attempt.metadata) =~ "nestedsecrettoken"
  end

  test "classifies structured contract failures separately from provider failures" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2
             })

    assert {:ok, failed} =
             Attempts.mark_failed(
               scope,
               attempt,
               Error.invalid_response("Assistant planner contract is invalid", %{
                 "contract_failure" => "invalid_json"
               })
             )

    assert failed.metadata["failure_category"] == "invalid_structured_output"
    assert failed.metadata["strict_schema_failure_category"] == "invalid_json"
  end

  test "records safe provider usage when a 2xx provider response fails before normalization" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "answer"}
             })

    error =
      Error.invalid_response("Invalid LLM response", %{
        "contract_failure" => "structured_output_truncated_no_content",
        "provider_usage_input_tokens" => 44,
        "provider_usage_output_tokens" => 11,
        "provider_usage_total_tokens" => 55,
        "provider_actual_cost_micros" => 222,
        "provider_correlation" => %{"hub_elapsed_ms" => 702, "http_status" => 200}
      })

    assert {:ok, failed} = Attempts.mark_failed(scope, attempt, error)

    assert failed.status == "failed"
    assert failed.error_type == "invalid_response"
    assert failed.latency_ms == 702
    assert failed.input_tokens == 44
    assert failed.output_tokens == 11
    assert failed.provider_actual_cost_micros == 222
    assert failed.metadata["failure_category"] == "structured_output_truncated"
    assert failed.metadata["contract_failure"] == "structured_output_truncated_no_content"
    assert failed.metadata["provider_usage_input_tokens"] == 44
    assert failed.metadata["provider_usage_output_tokens"] == 11
    assert failed.metadata["provider_usage_total_tokens"] == 55
  end

  test "records provider usage and finish metadata when a successful response fails parsing" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "planner"}
             })

    response = %Response{
      content: ~s({"completion_mode":"answer_now"),
      provider: "openrouter",
      model: "openai/gpt-oss-120b",
      latency_ms: 321,
      usage: Usage.new(%{input_tokens: 15, output_tokens: 9, provider_actual_cost_micros: 24}),
      metadata: %{
        "finish_reason" => "length",
        "provider_correlation" => %{"http_status" => 200},
        "provider_response" => "raw body must be removed"
      }
    }

    error =
      Error.invalid_response("Assistant planner contract is invalid", %{
        "contract_failure" => "invalid_json",
        "planner_output_sha256" => String.duplicate("a", 64)
      })

    assert {:ok, failed} =
             Attempts.mark_failed_from_response(scope, attempt, error, response)

    assert failed.status == "failed"
    assert failed.error_type == "invalid_response"
    assert failed.latency_ms == 321
    assert failed.input_tokens == 15
    assert failed.output_tokens == 9
    assert failed.provider_actual_cost_micros == 24
    assert failed.metadata["finish_reason"] == "length"
    assert failed.metadata["provider_correlation"] == %{"http_status" => 200}
    assert failed.metadata["contract_failure"] == "invalid_json"
    assert failed.metadata["failure_category"] == "invalid_structured_output"
    assert failed.metadata["strict_schema_failure_category"] == "structured_output_truncated"
    refute Map.has_key?(failed.metadata, "provider_response")
  end

  test "reconciles provider actual cost and refreshes the usage event" do
    scope = scope_fixture()
    session = chat_session_fixture(scope)
    user_message = chat_message_fixture(scope, session, "Hola")

    assert {:ok, attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: user_message.id,
               provider: "openrouter",
               model: "openai/gpt-oss-120b",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "prompt"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "answer"}
             })

    assert {:ok, succeeded} =
             Attempts.mark_intermediate_succeeded(
               scope,
               attempt,
               %Response{
                 content: "Respuesta",
                 provider: "openrouter",
                 model: "openai/gpt-oss-120b",
                 usage: Usage.new(%{input_tokens: 10, output_tokens: 2})
               },
               %{"workflow_phase" => "answer"}
             )

    assert Repo.get_by(Event, idempotency_key: "llm_attempt:#{succeeded.id}:succeeded")
           |> Map.fetch!(:provider_actual_cost_micros) == 0

    assert {:ok, reconciled} =
             Attempts.reconcile_provider_usage(scope, succeeded, %{
               input_tokens: 10,
               output_tokens: 2,
               estimated_cost_micros: 6,
               provider_actual_cost_micros: 123,
               metadata: %{
                 "usage_source" => "openrouter_generation",
                 "provider_actual_cost_unit" => "openrouter_credits",
                 "generation_reconciliation_status" => "succeeded"
               }
             })

    assert reconciled.provider_actual_cost_micros == 123
    assert reconciled.metadata["usage_source"] == "openrouter_generation"

    event = Repo.get_by!(Event, idempotency_key: "llm_attempt:#{succeeded.id}:succeeded")
    assert event.provider_actual_cost_micros == 123

    assert event.metadata == %{
             "generation_reconciliation_status" => "succeeded",
             "provider_actual_cost_unit" => "openrouter_credits",
             "usage_source" => "openrouter_generation"
           }
  end
end
