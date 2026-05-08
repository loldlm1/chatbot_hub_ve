# Plan: Phase 6 LLM Provider Boundary

**Generated**: 2026-05-08
**Estimated Complexity**: High

## Overview

Phase 6 adds the first assistant-response path behind internal `ChatbotHubVe.LLM` behaviours. The goal is to let the widget message endpoint return a synchronous assistant response using a deterministic fake provider, while keeping real LLM provider details, provider structs, prompts, keys, and retry mechanics behind a safe internal boundary.

This phase does not add catalog retrieval, embeddings, live facts, tools, external provider adapters, or durable Oban response jobs. Those belong to later phases after the provider boundary is proven.

The immediate result should be:

- A widget user submits a message.
- The app stores the redacted user message.
- The app builds a minimal prompt from the tenant scope and recent redacted messages.
- The app calls the configured fake LLM provider through hub-owned structs.
- The app stores a bounded assistant message in `chat_messages`.
- The widget API returns the assistant message synchronously.
- Safe LLM attempt metadata is stored without raw prompts or provider secrets.

## Decisions

- Use only a fake deterministic provider in Phase 6.
- Keep the widget response synchronous for now.
- Do not add durable Oban LLM jobs yet.
- Store assistant messages in the existing `chat_messages` table with role `assistant`.
- Add a separate LLM attempt table for safe observability and future retries.
- Build only a minimal prompt from recent redacted chat messages.
- Assistant responses must be Spanish-first, Venezuela-aware, e-commerce support oriented, and must not invent live stock, price, delivery, or policy facts.
- Keep routing globally configured for Phase 6, but pass tenant scope into the router so tenant/tier routing can be added without changing callers.
- Keep LangChain-compatible adapter logic internal to `ChatbotHubVe.LLM`; controllers, `Chat`, jobs, and future RAG modules must use hub-owned structs.
- Implement bounded retry for retryable typed errors using the same compact in-memory request. Do not use fallback LLM agents in Phase 6.
- If retries are exhausted, store failed attempt metadata and return a safe `assistant_unavailable` error; do not persist a fake assistant answer for provider failure.

## Clarifications

### Tenant-Specific LLM Use

Phase 6 does not persist tenant-specific provider settings yet. It makes the LLM router tenant-aware by accepting `ChatbotHubVe.Tenants.Scope`, but it still routes to the configured fake provider and default fake model.

This means each request is scoped to its tenant/session/messages, but all tenants use the fake fallback provider in this phase. Later phases can add tenant-tier or tenant-specific provider settings without rewriting the widget or chat flow.

### Retry Strategy

Retry should happen inside the same response-generation workflow, using the same compact prompt/request already built in memory. This avoids handing the task to a fallback agent that would need to read larger context and spend extra tokens.

Phase 6 retry rules should be conservative:

- Retry only typed transient errors such as `:timeout`, `:rate_limited`, or `:temporary_unavailable`.
- Do not retry `:invalid_request`, `:configuration_error`, `:safety_blocked`, or malformed provider output.
- Record each provider call as a separate attempt row with the same input hash and incrementing attempt number.
- Do not persist raw prompts just to support retries.
- Future durable Oban retries should rebuild from bounded redacted recent messages or be planned with explicit sanitized snapshot rules.

## Prerequisites

- Phase 5 Chat Session And Widget API is complete.
- `chat_messages` already supports `assistant` role.
- `config :chatbot_hub_ve, :llm` already has `default_provider`, `default_model`, `max_input_characters`, and `max_output_tokens`.
- `:langchain` exists in `mix.exs`, but this phase should not expose LangChain structs outside `ChatbotHubVe.LLM`.
- `Mox` exists for behaviour tests.

## Sprint 1: LLM Domain Boundary

**Goal**: Add hub-owned LLM request/response/error structs, provider behaviour, and fake provider without touching widget routes yet.

**Demo/Validation**:

- A unit test can call the fake provider through the LLM router and receive a deterministic Spanish response.
- Provider output uses only hub-owned structs.
- No controller or `Chat` code depends on LangChain structs.

### Task 1.1: Add LLM Provider Behaviour

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider.ex`
  - `lib/chatbot_hub_ve/llm/request.ex`
  - `lib/chatbot_hub_ve/llm/message.ex`
  - `lib/chatbot_hub_ve/llm/response.ex`
  - `lib/chatbot_hub_ve/llm/usage.ex`
  - `lib/chatbot_hub_ve/llm/error.ex`
- **Description**: Define the app-owned provider contract and data structures for assistant generation.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Provider behaviour exposes one focused callback, such as `complete(request, opts)`.
  - Request includes tenant scope, session public ID, input messages, model, max output tokens, and safe metadata.
  - Message struct supports `system`, `user`, and `assistant` roles.
  - Response includes assistant content, provider, model, usage, latency metadata, and safe response metadata.
  - Error struct has typed reasons such as `:timeout`, `:rate_limited`, `:temporary_unavailable`, `:invalid_request`, `:configuration_error`, `:safety_blocked`, and `:invalid_response`.
  - No raw provider keys, raw prompts, or provider SDK structs are required by callers.
- **Validation**:
  - `test/chatbot_hub_ve/llm/provider_test.exs`

### Task 1.2: Add Fake Provider

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/fake.ex`
  - `test/chatbot_hub_ve/llm/providers/fake_test.exs`
- **Description**: Add deterministic fake provider for development and tests.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Returns Spanish e-commerce support style by default.
  - Does not claim live price, stock, delivery dates, refunds, or policy facts.
  - Can simulate typed failures through request metadata or test options.
  - Returns deterministic usage estimates, model name, and provider name.
  - Enforces configured assistant output size.
- **Validation**:
  - Tests for success, timeout simulation, invalid request simulation, and output bounds.

### Task 1.3: Add LLM Router

- **Location**:
  - `lib/chatbot_hub_ve/llm.ex`
  - `lib/chatbot_hub_ve/llm/router.ex`
  - `config/config.exs`
  - `config/test.exs`
- **Description**: Resolve configured provider and model from app config while accepting tenant scope for future routing.
- **Dependencies**: Task 1.1, Task 1.2.
- **Acceptance Criteria**:
  - Defaults to fake provider and `fake:test`.
  - Accepts tenant scope without trusting raw tenant params.
  - Returns typed configuration errors for unknown providers or missing config.
  - Does not call real providers in test.
  - Keeps future tenant-tier routing as an internal router concern.
- **Validation**:
  - Router tests for default fake provider, unknown provider, and tenant scope pass-through.

## Sprint 2: Prompt Assembly And Attempt Observability

**Goal**: Build minimal safe prompt context and record provider attempts without storing raw prompts.

**Demo/Validation**:

- A prompt builder can create a small Spanish assistant request from recent redacted messages.
- An LLM attempt row records provider/model/status/latency/token metadata without raw prompt text.

### Task 2.1: Add Minimal Prompt Builder

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Build minimal LLM messages from tenant scope, session, and recent redacted chat messages.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Includes a system message for Spanish, Venezuela-aware, e-commerce support tone.
  - Explicitly tells the assistant not to invent stock, price, delivery, refund, or policy facts.
  - Includes only bounded recent redacted messages.
  - Excludes raw widget tokens, integration tokens, provider keys, origin internals, database IDs, and unapproved metadata.
  - Respects `:llm` `max_input_characters`.
  - Returns a stable input hash for attempt records.
- **Validation**:
  - Tests prove redacted content only, size limits, no token leakage, and no live-fact claims in the system instruction.

### Task 2.2: Add LLM Attempts Migration

- **Location**:
  - `priv/repo/migrations/*_create_llm_attempts.exs`
- **Description**: Add safe provider-attempt metadata for observability and future usage accounting.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `chat_session_id`, `user_message_id`, nullable `assistant_message_id`, `provider`, `model`, `status`, `attempt_number`, `input_hash`, `input_message_count`, `latency_ms`, `input_tokens`, `output_tokens`, `estimated_cost_micros`, `error_type`, `error_message`, `metadata`, and timestamps.
  - `tenant_id` references `tenants`.
  - `chat_session_id`, `user_message_id`, and `assistant_message_id` reference `chat_messages` or `chat_sessions` where appropriate.
  - Status is constrained to values such as `started`, `succeeded`, `failed`, and `retrying`.
  - Error message is sanitized and bounded.
  - No raw prompt, raw customer message, provider key, or provider request/response body is stored.
  - Indexes support tenant/session lookup and user-message attempt lookup.
- **Validation**:
  - Migration up/rollback/up sequence.

### Task 2.3: Add LLM Attempt Schema And Context Helpers

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `test/chatbot_hub_ve/llm/attempts_test.exs`
- **Description**: Add schema and functions for recording safe attempt lifecycle.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Context helpers require tenant scope.
  - Attempts are tenant scoped.
  - Attempt metadata rejects raw prompt/content fields.
  - Error data is sanitized and bounded.
  - Tests cover tenant isolation and successful/failed attempt recording.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempts_test.exs`

## Sprint 3: Chat Response Lifecycle

**Goal**: Connect `Chat` to `LLM` so a stored user message can produce a stored assistant message synchronously.

**Demo/Validation**:

- A context test can submit a user message and receive a stored assistant message from the fake provider.
- Retryable fake provider failures retry the same compact request before returning an error.

### Task 3.1: Add Assistant Message Creation

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
- **Description**: Extend the Chat context with assistant-message append logic.
- **Dependencies**: Sprint 1, Sprint 2.
- **Acceptance Criteria**:
  - Assistant messages use role `assistant`.
  - Assistant content is bounded by `:chat` `max_assistant_message_characters`.
  - Assistant messages use the same tenant/session ownership checks as user messages.
  - Assistant message sequence follows the user message.
  - Assistant content is stored in `content_redacted`; raw provider response bodies are not stored.
  - Metadata stores only safe provider/model/usage hints.
- **Validation**:
  - Tests for assistant sequence, bounds, tenant isolation, and safe metadata.

### Task 3.2: Add Response Generation Function

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Add a context-level function that appends a user message, calls the LLM router, records attempts, and appends the assistant response on success.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Function accepts trusted tenant scope, session public ID or session struct, user content, and safe metadata.
  - User message is stored before the provider call.
  - Prompt builder uses recent redacted messages, including the new user message.
  - Successful provider call stores assistant message and marks attempt succeeded.
  - Provider failure keeps the user message, records failed attempts, and does not create an assistant message.
  - Return shape is explicit, for example `{:ok, %{session, user_message, assistant_message, attempt}}` or `{:error, %{user_message, attempts, reason}}`.
- **Validation**:
  - Tests for success, provider failure, invalid provider config, and session closed/expired behavior.

### Task 3.3: Add Bounded Retry Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/retry_policy.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/llm/retry_policy_test.exs`
- **Description**: Retry typed transient provider errors using the same compact request.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Default max attempts is small, such as `2`.
  - Retryable errors are limited to `:timeout`, `:rate_limited`, and `:temporary_unavailable`.
  - Non-retryable errors are not retried.
  - Each provider call creates a separate attempt row with incremented `attempt_number`.
  - All retries share the same input hash.
  - No fallback LLM agent is called.
  - Exhausted retries return a safe typed error.
- **Validation**:
  - Tests prove retry count, non-retry behavior, and no assistant message when retries fail.

## Sprint 4: Widget API Integration

**Goal**: Replace the Phase 5 `assistant_response: nil` placeholder with synchronous fake-provider assistant responses.

**Demo/Validation**:

- `POST /api/v1/widget/sessions/:session_id/messages` returns both user message and assistant response.
- Provider failures return safe JSON errors without leaking prompts, provider internals, or secrets.

### Task 4.1: Update Widget Message Controller

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Call the new Chat response function from the widget message endpoint.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - On success, returns stored user message and assistant message JSON.
  - Assistant response JSON exposes public-safe fields only: role, sequence, content, metadata, and timestamp.
  - Does not expose attempt IDs, provider internals, database IDs, prompt content, or provider errors.
  - Rate limiting remains in place.
  - Origin/token/tenant checks remain unchanged.
  - Existing message validation errors still return safe JSON.
- **Validation**:
  - Controller tests for success, auth failure, origin failure, message required, provider failure, and no secret leakage.

### Task 4.2: Add Safe Provider Failure API Response

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/error_helpers.ex`
- **Description**: Map LLM generation failures to safe public API errors.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Retry-exhausted transient errors return `503` with code `assistant_unavailable`.
  - Invalid provider configuration returns `503` with the same safe public code.
  - Invalid prompt/request errors return safe `422` only when caused by user input bounds.
  - Raw prompt, provider response, stack traces, and provider error details are not returned.
- **Validation**:
  - Controller tests assert response codes and absence of sensitive values.

## Sprint 5: Docs, Config, And Handoff

**Goal**: Update durable documentation and keep the phase ready for Phase 7 retrieval.

**Demo/Validation**:

- Docs explain the LLM boundary, fake provider, retry strategy, and non-goals.
- `mix precommit` passes.

### Task 5.1: Update Documentation

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document what Phase 6 adds and what remains deferred.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Architecture docs explain `LLM` internal boundary and fake provider.
  - Security docs explain prompt/key/error handling and no raw prompt persistence.
  - LLM evaluation docs note that real providers remain deferred.
  - Roadmap marks Phase 6 complete only after implementation and archives this plan.
- **Validation**:
  - Documentation review against `AGENTS.md`.

### Task 5.2: Verify Full Phase

- **Location**: project root.
- **Description**: Run migration and test checks.
- **Dependencies**: All implementation tasks.
- **Acceptance Criteria**:
  - `mix ecto.migrate` passes.
  - `mix ecto.rollback --step 1` passes for the Phase 6 migration.
  - `mix ecto.migrate` passes again.
  - Focused LLM/chat/widget tests pass.
  - `mix precommit` passes.
- **Validation**:
  - Capture exact commands and results in final handoff.

## Testing Strategy

- Unit-test `LLM` structs, fake provider, router, retry policy, and typed errors.
- Unit-test prompt builder for Spanish tone, no live-fact invention, max input bounds, redacted-only content, and no token leakage.
- Data-test LLM attempt records for tenant scoping, sanitized errors, retry attempt numbering, and no raw prompt persistence.
- Context-test `Chat` response generation for success, provider failures, retry behavior, assistant message persistence, sequence ordering, and closed/expired sessions.
- Controller-test widget message submit for successful assistant response, provider unavailable, auth/origin failures, rate limiting still present, and no sensitive values in JSON.
- Run `mix precommit` after implementation.

## Potential Risks & Gotchas

- **Prompt leakage**: The app must not persist raw prompts or return prompt text in errors. Mitigation: attempt table stores only input hash/count and safe metadata.
- **Retry token waste**: Retrying with a fallback agent can consume more tokens and context. Mitigation: retry only the same provider request with a bounded max attempt count; no fallback LLM agent in Phase 6.
- **Partial writes**: User message should remain stored if provider generation fails, but assistant message should not be created. Mitigation: make response generation return an explicit partial-success error shape.
- **Synchronous latency**: Real providers could make widget requests slow. Mitigation: Phase 6 uses fake provider only; future real-provider phases can move generation to Oban or streaming.
- **Invented commerce facts**: Without RAG/live facts, the assistant must not claim stock, prices, delivery dates, or policies. Mitigation: system prompt and fake provider tests enforce this.
- **Provider lock-in**: LangChain structs should not leak into app contexts. Mitigation: hub-owned structs define the boundary; adapters translate internally.
- **Attempt table growth**: Attempts can grow quickly under traffic. Mitigation: keep safe indexes now; pruning/rollups remain Phase 9 work.
- **Concurrent message submits**: Existing sequence uniqueness protects duplicates, but context code should keep transactional sequence assignment. Mitigation: add tests for sequential assistant/user messages and rely on unique DB constraints.

## Rollback Plan

- Roll back the Phase 6 LLM attempts migration.
- Revert `ChatbotHubVe.LLM` modules, prompt builder, retry policy, and tests.
- Restore widget message controller to the Phase 5 response shape with `assistant_response: nil`.
- Keep Phase 5 chat/session/widget-token foundations intact.
- If configuration causes runtime issues, set `config :chatbot_hub_ve, :llm, default_provider: :fake` or temporarily bypass response generation in the widget message controller while preserving user-message storage.

