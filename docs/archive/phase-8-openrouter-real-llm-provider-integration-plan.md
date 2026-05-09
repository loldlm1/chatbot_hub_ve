# Plan: Phase 8 OpenRouter Real LLM Provider Integration

**Generated**: 2026-05-09
**Estimated Complexity**: High
**Status**: Implemented

## Overview

Phase 8 adds the first real chat-completion provider through OpenRouter while preserving the internal `ChatbotHubVe.LLM` boundary created in Phase 6 and the RAG grounding path created in Phase 7.

The goal is to move from deterministic fake answers to production-capable assistant responses with:

- OpenRouter provider adapter behind `ChatbotHubVe.LLM.Provider`.
- Streaming widget chat over SSE as the primary real-chat path.
- Existing synchronous widget message endpoint preserved for compatibility and tests.
- Privacy-safe, price-first model/provider routing.
- Strict model allowlist and max-price guards to prevent accidental expensive routing.
- Minimal reasoning by default with controlled escalation.
- Read-only internal tool calling for safe RAG/catalog workflows.
- Bounded prompt context assembly with rolling session compaction.
- Per-message and per-tenant cost controls.
- Manual benchmark tooling for real model quality, latency, throughput, and cost checks.

This phase does not add cart, checkout, order mutation, product mutation, support handoff, admin credential screens, persistent e-commerce secret storage, or a full `Usage` rollup system.

## Key Decisions

- Keep the current synchronous endpoint:
  - `POST /api/v1/widget/sessions/:session_id/messages`
- Add a new SSE streaming endpoint:
  - `POST /api/v1/widget/sessions/:session_id/messages/stream`
- Use OpenRouter only through internal `ChatbotHubVe.LLM` modules.
- Use exact model IDs, not broad `latest` aliases, for production defaults.
- Default model fallback order:
  1. `openai/gpt-oss-120b`
  2. `openai/gpt-oss-20b`
  3. `google/gemma-4-26b-a4b-it`
  4. Optional guarded fallback: `google/gemma-4-31b-it`
- Initial monthly target budget: `$50-$100` at around `10,000` messages/day.
- Target prompt input budget is `5,120` tokens for a normal grounded assistant response.
- Normal per-request prompt cap is `8,192` input tokens so early chat quality is not too tight.
- Allow optional soft overflow up to `10,240` input tokens for high-value grounded answers when budget policy allows it.
- Keep a hard app-level prompt cap at `12,288` input tokens unless a future phase intentionally changes cost policy.
- Compact accumulated session context around `12,000-16,000` recent-message tokens into a small durable summary.
- Always reserve completion/tool budget before assembling prompt context.
- Default routing is cheapest acceptable answer, not fastest answer.
- Use privacy-safe routing first with `data_collection: "deny"`.
- Use provider `require_parameters: true` so tools/reasoning/structured output requests only hit compatible providers.
- Use provider `max_price` plus app-side preflight cost estimates to block expensive providers or model drift.
- Exclude known high-latency or privacy-risk providers by app config until benchmarks prove they are acceptable.
- Use reasoning with `exclude: true` so reasoning is not returned or stored.
- Default reasoning effort is `minimal`; escalate only for complex or low-confidence cases.
- Tools are read-only and executed by Phoenix, never by the LLM directly.

## Current Model Snapshot

OpenRouter model data was checked during planning from `https://openrouter.ai/api/v1/models` and model endpoint APIs.

Assumptions for cost estimates:

- `1,500` input tokens/message.
- `250` output tokens/message.
- `10,000` messages/day.
- 30-day month.

These estimates represent expected average prompt size, not the target or maximum prompt budget. Phase 8 targets around `5,120` input tokens for rich grounded responses and allows an `8,192` normal cap, but the prompt assembler should not try to fill that budget on every message.

| Model | Providers Seen | Compatible Providers Seen For Reasoning + Tools + Structured Outputs | Prompt $/M | Completion $/M | Approx Monthly Cost |
|---|---:|---:|---:|---:|---:|
| `openai/gpt-oss-120b` | 19 | 8 | `$0.039` | `$0.18` | `$31.05` |
| `openai/gpt-oss-20b` | 12 | 5 | `$0.03` | `$0.14` | `$24.00` |
| `google/gemma-4-26b-a4b-it` | 10 | 4 | `$0.06` | `$0.33` | `$51.75` |
| `google/gemma-4-31b-it` | 6 | 4 | `$0.13` | `$0.38` | `$87.00` |
| `deepseek/deepseek-v4-flash` | 8 | available | `$0.14` | `$0.28` | `$84.00` |
| `meta-llama/llama-3.3-70b-instruct` | 15 | lacks reasoning parameter in current model metadata | `$0.10` | `$0.32` | `$69.00` |

`deepseek/deepseek-v4-flash` and some Qwen/Alibaba routes remain useful benchmark candidates, but they should not be included in the initial default routing if we want to avoid high-latency or geography/privacy concerns.

## Context Window And Compaction Policy

Phase 8 should use a larger working context than the early fake-provider phases, but it should still treat context as a scarce budget.

- Model maximum context is not the app budget. For example, `openai/gpt-oss-120b` currently advertises a `131,072` token context length through OpenRouter, but using that full window for normal widget chat would be too expensive and slow.
- Target per-request input budget: `5,120` tokens.
- Normal per-request input cap: `8,192` tokens.
- Soft overflow limit: `10,240`, only when the request needs extra product grounding or recent chat state and budget policy allows it.
- Hard input-token cap: `12,288`.
- Session compaction trigger: around `12,000` accumulated recent-message tokens.
- Forced compaction guard: around `16,000` accumulated recent-message tokens.
- Compacted session summary target: around `2,000` tokens, with a future maximum around `5,000` tokens for unusually complex sessions.
- Default completion cap: `500` output tokens.
- Reasoning budget: `minimal` by default, with `exclude: true`.
- Tool-loop budget: max 1 or 2 rounds, with bounded tool result payloads.

Context should be assembled in this priority order:

1. System and safety instructions.
2. Tenant/store identity and assistant tone.
3. Current user message.
4. Compact session summary.
5. Recent redacted conversation turns.
6. RAG product snippets, citations, and live facts.
7. Enabled read-only tool schemas.

When context is too large, shrink in this order:

1. Trim product snippets and metadata.
2. Reduce the number of retrieved products.
3. Compact older conversation turns into the session summary.
4. Keep only the latest high-signal redacted turns.
5. Never drop system instructions, tenant scope, token/security boundaries, or the current user message.

At `10,000` messages/day, a true `8,192` input-token average could push monthly cost above the initial `$50-$100` target for some fallback models. The larger window is acceptable as a cap, but budget policy and prompt assembly should keep ordinary requests below the cap whenever possible.

Long-running sessions should follow a Codex-style pattern: once recent conversation context grows to roughly `12,000` tokens, compact older turns into a concise summary and continue with a fresh working context made from summary, latest turns, RAG, live facts, and tool definitions. If a session reaches roughly `16,000` accumulated recent-message tokens, force compaction before more provider calls. Do not wait until the provider's full model context limit is close to exhaustion.

## Planning References

- OpenRouter model metadata: `https://openrouter.ai/api/v1/models`
- OpenRouter chat completions: `https://openrouter.ai/docs/api-reference/chat-completion`
- OpenRouter provider routing: `https://openrouter.ai/docs/guides/routing/provider-selection`
- OpenRouter streaming: `https://openrouter.ai/docs/api-reference/streaming`
- OpenRouter reasoning tokens: `https://openrouter.ai/docs/use-cases/reasoning-tokens`
- OpenRouter tool calling: `https://openrouter.ai/docs/guides/features/tool-calling`

## OpenRouter Request Policy

The provider adapter should build requests with this policy by default:

```json
{
  "models": [
    "openai/gpt-oss-120b",
    "openai/gpt-oss-20b",
    "google/gemma-4-26b-a4b-it"
  ],
  "stream": true,
  "max_completion_tokens": 500,
  "reasoning": {
    "effort": "minimal",
    "exclude": true
  },
  "provider": {
    "allow_fallbacks": true,
    "require_parameters": true,
    "data_collection": "deny",
    "sort": {
      "by": "price",
      "partition": "model"
    },
    "preferred_max_latency": {
      "p90": 3
    },
    "max_price": {
      "prompt": 0.15,
      "completion": 0.75
    }
  }
}
```

Notes:

- `partition: "model"` preserves fallback order by model. This keeps `gpt-oss-120b` primary instead of globally selecting the cheapest endpoint across all models.
- `max_price` is the hard provider price guard. If prices drift above the cap, the request should fail safely rather than route expensively.
- App-side model allowlists and budget checks still run before calling OpenRouter.
- The exact request shape must be validated against OpenRouter docs during implementation.

## Prerequisites

- Phase 7 RAG and citations are complete.
- `ChatbotHubVe.LLM` has provider behaviour, request/response/error structs, retry policy, fake provider, and attempt records.
- `Chat.respond_to_user_message/4` can build grounded prompts and store assistant messages.
- `Req` is already the project HTTP client.
- `Bypass` exists for provider adapter tests.
- `OPENROUTER_API_KEY` is available only in server runtime config for local/prod testing.

## Sprint 1: Runtime Config, Model Catalog, Prompt Budget, And Cost Policy

**Goal**: Add OpenRouter configuration, model policy, prompt budgeting, and cost policy without changing chat behavior yet.

**Demo/Validation**:

- The app can load a server-only OpenRouter config.
- Invalid or disallowed model configuration fails safely before any external request.
- Cost estimates are deterministic in tests.

### Task 1.1: Add OpenRouter Runtime Configuration

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - `.envrc.example`
- **Description**: Add disabled-by-default OpenRouter provider configuration and runtime key loading.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `OPENROUTER_API_KEY` is read only from runtime environment.
  - Fake provider remains the default in test and dev unless config explicitly enables OpenRouter.
  - Config includes base URL, default timeout, stream timeout, model fallback order, provider routing defaults, target input tokens, normal input cap, soft input overflow, hard input cap, session compaction threshold, max output tokens, and budget caps.
  - `.envrc.example` documents `OPENROUTER_API_KEY` as optional and server-only.
  - The key is never logged or exposed to LiveView assigns, browser JSON, telemetry, or errors.
- **Validation**:
  - Config unit tests or runtime config tests.
  - Manual review of `.envrc.example`.

### Task 1.2: Add LLM Model Catalog

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `test/chatbot_hub_ve/llm/model_catalog_test.exs`
- **Description**: Represent approved OpenRouter models, prices, provider constraints, and capabilities in app-owned data.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Catalog allowlists exact model IDs:
    - `openai/gpt-oss-120b`
    - `openai/gpt-oss-20b`
    - `google/gemma-4-26b-a4b-it`
    - optional guarded `google/gemma-4-31b-it`
  - Catalog stores prompt/completion price per million tokens.
  - Catalog stores capability flags for reasoning, tools, tool choice, and structured outputs.
  - Unknown model IDs return typed configuration errors.
  - Broad aliases such as `latest`, `auto`, or unplanned models are rejected by default.
- **Validation**:
  - Tests for allowed models, rejected models, price lookup, and capability lookup.

### Task 1.3: Add Cost Estimator

- **Location**:
  - `lib/chatbot_hub_ve/llm/cost_estimator.ex`
  - `test/chatbot_hub_ve/llm/cost_estimator_test.exs`
- **Description**: Estimate worst-case request cost before making an OpenRouter call.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Estimates prompt tokens from LLM messages.
  - Uses configured `max_completion_tokens` for worst-case completion cost.
  - Supports model fallback list and returns max possible cost across allowed models.
  - Returns estimated cost in micros.
  - Never depends on raw prompt persistence.
- **Validation**:
  - Tests for 1,500 expected-average input tokens, `5,120` target input tokens, `8,192` normal-cap input tokens, 250/500 output-token caps, model fallback cost, and unknown model rejection.

### Task 1.4: Add Prompt Context Budget Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/prompt_budget.ex`
  - `test/chatbot_hub_ve/llm/prompt_budget_test.exs`
- **Description**: Define app-owned input, output, RAG, recent-message, summary, and tool-schema budgets before any provider call.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Target input budget is `5,120` tokens.
  - Normal input cap is `8,192` tokens.
  - Soft overflow limit is `10,240` tokens and requires an explicit policy decision.
  - Hard input cap is `12,288` tokens.
  - Session compaction trigger is configurable around `12,000` accumulated recent-message tokens.
  - Forced compaction guard is configurable around `16,000` accumulated recent-message tokens.
  - Compacted session summary target is configurable around `2,000` tokens, with future policy room up to `5,000` tokens.
  - Default completion cap is `500` output tokens.
  - Budget policy reserves space for required system instructions, tenant identity, current user message, and completion output.
  - Budget policy exposes deterministic shrink/compact decisions for session summaries, recent messages, RAG snippets, and tool schemas.
  - Token estimates are deterministic and local; a future tokenizer can replace the estimator without changing callers.
  - No raw prompt or raw transcript is persisted as part of budgeting.
- **Validation**:
  - Tests for target budget, normal cap, soft overflow, hard cap rejection, required-context reservation, compaction threshold, and shrink priority.

### Task 1.5: Add Budget Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/budget_policy.ex`
  - `test/chatbot_hub_ve/llm/budget_policy_test.exs`
- **Description**: Enforce per-message and per-tenant daily cost caps using existing `llm_attempts` metadata.
- **Dependencies**: Task 1.3, Task 1.4.
- **Acceptance Criteria**:
  - Blocks requests exceeding configured max cost per message.
  - Blocks requests if tenant daily spend estimate exceeds configured cap.
  - Uses prompt-budget estimates and max completion tokens for worst-case preflight checks.
  - Queries existing `llm_attempts.estimated_cost_micros` for current UTC day.
  - Fails safely with typed `:budget_exceeded` or configuration error.
  - Does not require a new `Usage` context in Phase 8.
- **Validation**:
  - Tests for allowed request, per-message block, daily cap block, and tenant isolation.

## Sprint 2: OpenRouter Non-Streaming Provider Adapter

**Goal**: Add OpenRouter as a real provider behind the existing LLM behaviour using non-streaming first.

**Demo/Validation**:

- A test can call the OpenRouter adapter through `Bypass` and receive a normalized `ChatbotHubVe.LLM.Response`.
- No real OpenRouter network calls run in test.

### Task 2.1: Extend LLM Error Types

- **Location**:
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `test/chatbot_hub_ve/llm/provider_test.exs`
- **Description**: Add or confirm typed errors required by OpenRouter.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Supports `:unauthorized`, `:payment_required`, `:content_too_large`, `:budget_exceeded`, `:provider_unavailable`, and existing transient errors.
  - Error messages are bounded and sanitized.
  - Provider metadata excludes request body, prompts, keys, raw response body, and tokens.
- **Validation**:
  - Error struct tests.

### Task 2.2: Add OpenRouter Request Builder

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Convert hub-owned LLM requests into OpenRouter chat-completion JSON.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Uses `models` fallback list instead of one broad alias.
  - Sends `max_completion_tokens`, `reasoning`, `provider`, `tools`, `tool_choice`, and `stream` only when supported by policy.
  - Includes `session_id` with safe session public ID.
  - Includes safe metadata only, within OpenRouter metadata limits.
  - Uses `provider.data_collection: "deny"`, `require_parameters: true`, `allow_fallbacks: true`, and price-first routing.
  - Uses `provider.max_price` to prevent expensive provider routing.
  - Does not include raw keys or internal database IDs.
- **Validation**:
  - Tests inspect generated JSON for policy fields and absence of secrets.

### Task 2.3: Add OpenRouter HTTP Client

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router_test.exs`
- **Description**: Implement non-streaming OpenRouter calls using `Req`.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Uses `Authorization: Bearer <OPENROUTER_API_KEY>`.
  - Maps success responses to `ChatbotHubVe.LLM.Response`.
  - Normalizes usage tokens and estimated cost.
  - Captures safe routing metadata when enabled.
  - Maps 400/401/402/403/408/413/422/429/500/502/503 into typed errors.
  - Handles malformed JSON and missing choices as `:invalid_response`.
  - Never logs provider key, raw prompt, raw response body, or raw provider error payload.
- **Validation**:
  - `Bypass` tests for success, auth failure, insufficient credits, rate limit, timeout, content too large, malformed payload, and safe metadata.

### Task 2.4: Wire OpenRouter Into LLM Router

- **Location**:
  - `config/config.exs`
  - `config/test.exs`
  - `lib/chatbot_hub_ve/llm/router.ex`
  - `test/chatbot_hub_ve/llm/router_test.exs`
- **Description**: Allow OpenRouter to be selected through existing provider routing without changing callers.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Fake provider remains the default in tests.
  - OpenRouter can be selected by config or opts.
  - Missing API key returns safe configuration error.
  - Disallowed model config fails before network call.
- **Validation**:
  - Router tests for fake default, OpenRouter selected, missing key, and disallowed model.

## Sprint 3: SSE Streaming Provider And Widget Endpoint

**Goal**: Add streaming as the primary real chat path while preserving the existing synchronous endpoint.

**Demo/Validation**:

- A widget request can receive SSE events for assistant token deltas.
- The final assistant message is stored after the stream completes.
- The current synchronous endpoint still works.

### Task 3.1: Add LLM Stream Events

- **Location**:
  - `lib/chatbot_hub_ve/llm/stream_event.ex`
  - `lib/chatbot_hub_ve/llm/provider.ex`
  - `test/chatbot_hub_ve/llm/provider_test.exs`
- **Description**: Extend the provider boundary with app-owned stream events.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Stream events include `:started`, `:delta`, `:tool_call_delta`, `:completed`, and `:failed`.
  - Events carry only safe metadata.
  - Provider behaviour supports streaming without exposing OpenRouter chunk structs to `Chat` or controllers.
  - Fake provider can stream deterministic deltas for tests.
- **Validation**:
  - Unit tests for event struct validation and fake stream output.

### Task 3.2: Add OpenRouter SSE Parser

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/stream_parser_test.exs`
- **Description**: Parse OpenRouter SSE chunks into safe stream events.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Ignores SSE comments such as OpenRouter processing heartbeats.
  - Parses content deltas.
  - Parses final usage chunk when present.
  - Parses tool-call deltas enough for the tool loop.
  - Handles pre-token JSON errors and mid-stream error events safely.
  - Bounds accumulated content size.
- **Validation**:
  - Tests for comments, deltas, usage, tool calls, malformed chunks, and mid-stream errors.

### Task 3.3: Add Streaming OpenRouter Provider Function

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router_stream_test.exs`
- **Description**: Stream OpenRouter responses through `Req` and emit app-owned events.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Sends `stream: true`.
  - Supports request timeout and stream idle timeout.
  - Supports client cancellation where feasible.
  - Returns final usage and cost metadata.
  - Uses the same privacy, price, parameter, and model allowlist policy as non-streaming.
  - Does not persist partial chunks by itself.
- **Validation**:
  - Bypass streaming tests for normal stream, usage final chunk, pre-token error, mid-stream error, timeout, and cancellation.

### Task 3.4: Add Chat Streaming Lifecycle

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_stream_response_test.exs`
- **Description**: Add context-level streaming response generation.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - User message is stored first.
  - RAG grounding and retrieval trace creation happen before provider call.
  - Prompt assembly uses the prompt context budget before provider call.
  - Old conversation turns compact into the session summary when the context would exceed budget.
  - Accumulated recent conversation compacts before it approaches provider model limits.
  - RAG snippets shrink before required system instructions, tenant identity, or current user message.
  - LLM attempt starts before streaming provider call.
  - Deltas are yielded to the caller without permanent partial transcript storage.
  - On completed stream, final assistant message is stored once.
  - Attempt is marked succeeded with final usage.
  - On failure before completion, attempt is marked failed and no partial assistant message is stored.
  - Retrieval trace is linked to assistant message and attempt after success.
- **Validation**:
  - Tests for successful stream, provider failure, stream timeout, cancellation, and tenant isolation.

### Task 3.5: Add Widget SSE Endpoint

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_stream_controller_test.exs`
- **Description**: Add `POST /api/v1/widget/sessions/:session_id/messages/stream`.
- **Dependencies**: Task 3.4.
- **Acceptance Criteria**:
  - Uses the same widget auth, origin validation, CORS, and rate limits as existing message submit.
  - Sends `text/event-stream` response.
  - Emits safe events:
    - `message_started`
    - `delta`
    - `tool_call`
    - `completed`
    - `error`
  - `completed` includes safe assistant message JSON and grounding citations.
  - Errors do not expose provider internals, prompts, tokens, keys, tenant internals, or raw OpenRouter payloads.
  - Existing synchronous endpoint remains unchanged and tested.
- **Validation**:
  - Controller tests for auth, CORS, success stream, provider error, rate limit, and no sensitive fields.

## Sprint 4: Read-Only Tool Calling

**Goal**: Allow the model to request safe internal read-only tools while Phoenix retains full control.

**Demo/Validation**:

- The OpenRouter provider can return a tool call.
- Phoenix validates and executes a safe internal tool.
- The model receives the tool result and returns a final answer.

### Task 4.1: Add Tool Definitions

- **Location**:
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `lib/chatbot_hub_ve/llm/tool.ex`
  - `test/chatbot_hub_ve/llm/tools_test.exs`
- **Description**: Define allowed tool schemas and capabilities.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Supported tools are read-only only.
  - Initial tools:
    - `search_products`
    - `get_product_context`
    - `get_live_facts` only when a trusted runtime integration token is explicitly available.
  - Tool schemas use JSON-schema-compatible maps.
  - Tool names, args, and result payloads are bounded.
  - No cart, checkout, order, product mutation, or support handoff tools exist.
- **Validation**:
  - Tests for schema shape, safe tool list, and disabled live-facts tool without runtime token.

### Task 4.2: Add Tool Executor

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_executor.ex`
  - `test/chatbot_hub_ve/llm/tool_executor_test.exs`
- **Description**: Execute validated tool calls through existing contexts.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Requires trusted tenant scope.
  - `search_products` calls the local `RAG`/catalog retrieval path.
  - `get_product_context` returns safe citation/product context only.
  - `get_live_facts` uses Phase 7 live-facts enrichment only when a server-side runtime token is present.
  - Rejects unknown tools, unsafe args, cross-tenant product IDs, and oversized results.
  - Tool results never expose database IDs, tokens, prompts, provider payloads, or raw e-commerce responses.
- **Validation**:
  - Tests for successful tools, unknown tool, unsafe args, tenant isolation, and result bounds.

### Task 4.3: Add Bounded Tool Loop

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_loop.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/llm/tool_loop_test.exs`
  - `test/chatbot_hub_ve/chat_stream_response_test.exs`
- **Description**: Run a conservative agentic loop for tool calls.
- **Dependencies**: Task 4.2, Sprint 3.
- **Acceptance Criteria**:
  - Max tool rounds defaults to 1 or 2.
  - Parallel tool calls are disabled initially.
  - Tool loop tracks tool-call count in safe metadata.
  - Tool failures return safe tool results rather than crashing the chat path.
  - Tool loop cannot call mutation tools.
  - Reasoning effort can escalate from `minimal` to `low` only when tool loop is active.
- **Validation**:
  - Tests for no-tool response, one tool round, max rounds exceeded, tool failure, and no mutation tools.

## Sprint 5: Concurrency, Rate, And Budget Guards

**Goal**: Make the OpenRouter path robust for `1,000+` concurrent widget users and around `10,000` messages/day.

**Demo/Validation**:

- Requests are limited before external provider calls.
- Tenant and global cost caps prevent runaway spend.

### Task 5.1: Add LLM Concurrency Limiter

- **Location**:
  - `lib/chatbot_hub_ve/llm/concurrency_limiter.ex`
  - `lib/chatbot_hub_ve/application.ex`
  - `test/chatbot_hub_ve/llm/concurrency_limiter_test.exs`
- **Description**: Add a small OTP-owned limiter for in-flight provider calls.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Supports global in-flight limit.
  - Supports per-tenant in-flight limit.
  - Releases permits on success, error, timeout, or process exit.
  - Returns typed `:rate_limited` or `:capacity_limited` errors.
  - Defaults are conservative and configurable.
- **Validation**:
  - Tests for acquire/release, per-tenant limit, global limit, and release on task crash.

### Task 5.2: Extend Widget Rate Limits For Streaming

- **Location**:
  - `config/config.exs`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_stream_controller_test.exs`
- **Description**: Add public endpoint rate limits for streaming message submissions.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Streaming endpoint has tenant/origin/IP/session-aware rate limits.
  - Rate-limit errors return safe `429` responses before provider call.
  - Existing message endpoint limits are preserved.
- **Validation**:
  - Controller tests for repeated stream submissions and `Retry-After`.

### Task 5.3: Add Budget Checks To Chat Path

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/budget_policy.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/chat_stream_response_test.exs`
- **Description**: Enforce cost policy before OpenRouter calls.
- **Dependencies**: Sprint 1, Sprint 3.
- **Acceptance Criteria**:
  - Preflight cost estimate runs before provider call.
  - Budget failures keep the user message, record safe failed attempt metadata where practical, and return safe public errors.
  - Budget failures do not call OpenRouter.
  - Tests prove no Bypass request is made when budget blocks.
- **Validation**:
  - Tests for sync and stream budget blocks.

### Task 5.4: Add Cost Metadata From OpenRouter Responses

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `test/chatbot_hub_ve/llm/attempts_test.exs`
- **Description**: Store normalized actual usage and cost after real provider responses.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Stores input tokens, output tokens, total tokens if available, and estimated cost micros.
  - Stores selected model and safe provider/routing metadata.
  - Does not store raw OpenRouter response body, reasoning text, prompt text, or keys.
- **Validation**:
  - Attempt tests for success, stream success, and safe metadata.

## Sprint 6: Manual Benchmark Tooling

**Goal**: Let the operator manually benchmark real OpenRouter models when budget is available.

**Demo/Validation**:

- `mix openrouter.benchmark` can run only when `OPENROUTER_API_KEY` is present.
- It prints model cost, latency, output tokens/sec, selected provider, and answer quality notes.

### Task 6.1: Add Benchmark Prompt Set

- **Location**:
  - `priv/benchmarks/openrouter_phase_8_prompts.json`
- **Description**: Add a small safe prompt suite for Venezuela e-commerce support.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Prompts do not contain real customer data.
  - Includes product search, product comparison, no-result fallback, policy uncertainty, and Spanish tone checks.
  - Expected behavior is documented without requiring exact output matches.
- **Validation**:
  - Documentation review.

### Task 6.2: Add Benchmark Mix Task

- **Location**:
  - `lib/mix/tasks/openrouter.benchmark.ex`
  - `test/mix/tasks/openrouter_benchmark_test.exs`
- **Description**: Add a manually run benchmark task using current runtime config.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Refuses to run without `OPENROUTER_API_KEY` unless `--dry-run` is passed.
  - Supports model list override.
  - Supports request count limit.
  - Prints estimated and actual cost.
  - Captures p50/p90 latency and output tokens/sec when available.
  - Writes optional JSON/Markdown output under `tmp/`, not tracked docs.
  - Test mode uses fake or Bypass provider only.
- **Validation**:
  - Tests for dry run, missing key refusal, and output parsing.

### Task 6.3: Add Benchmark Result Review Checklist

- **Location**:
  - `docs/llm-provider-evaluation.md`
- **Description**: Document how to decide whether to keep or change fallback order after benchmark results.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Checklist includes cost, Spanish quality, grounding correctness, tool-call correctness, latency, and provider stability.
  - Checklist states that model defaults must not be changed without updating model catalog tests.
- **Validation**:
  - Documentation review.

## Sprint 7: Documentation And Operational Safety

**Goal**: Keep project docs aligned with the real provider, streaming, privacy, and cost boundaries.

**Demo/Validation**:

- Docs explain how Phase 8 works and what is still intentionally deferred.

### Task 7.1: Update LLM Provider Evaluation

- **Location**:
  - `docs/llm-provider-evaluation.md`
- **Description**: Document selected Phase 8 models, fallback order, budget assumptions, and benchmark workflow.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Documents `$50-$100/month` target.
  - Documents GPT-OSS and Gemma fallback choices.
  - Documents exact model allowlist policy.
  - Documents the `5,120` target prompt budget, `8,192` normal cap, `10,240` soft overflow, `12,288` hard cap, `12,000` session compaction trigger, and `16,000` forced compaction guard.
  - Documents provider routing and max-price guards.
- **Validation**:
  - Documentation review.

### Task 7.2: Update Security Docs

- **Location**:
  - `docs/security.md`
  - `.envrc.example`
- **Description**: Document OpenRouter key handling, provider privacy routing, streaming errors, and tool safety.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - `OPENROUTER_API_KEY` is documented as server-only.
  - Streaming responses must not expose provider internals.
  - Tool calls are read-only and tenant-scoped.
  - Reasoning text must not be persisted.
  - Prompt compaction must not persist raw transcripts or raw prompts.
  - Provider payloads and prompts must not be logged.
- **Validation**:
  - Documentation review.

### Task 7.3: Update Roadmap

- **Location**:
  - `docs/next-integration-roadmap.md`
- **Description**: Mark Phase 8 as planned with this detailed plan path.
- **Dependencies**: Plan creation.
- **Acceptance Criteria**:
  - Phase 8 links to this plan.
  - Future Admin Operations remains the next natural phase after provider integration unless re-prioritized.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Focused provider tests:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router_stream_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/stream_parser_test.exs`
- Focused chat tests:
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - `mix test test/chatbot_hub_ve/chat_stream_response_test.exs`
- Focused widget tests:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_stream_controller_test.exs`
- Budget/concurrency tests:
  - `mix test test/chatbot_hub_ve/llm/prompt_budget_test.exs`
  - `mix test test/chatbot_hub_ve/llm/budget_policy_test.exs`
  - `mix test test/chatbot_hub_ve/llm/concurrency_limiter_test.exs`
- Final gate:
  - `mix precommit`

No tests should call the real OpenRouter API. Real API checks belong only to the manual benchmark task.

## Potential Risks And Gotchas

- **Provider price drift**: OpenRouter prices can change. Mitigate with exact model allowlist, model catalog tests, provider `max_price`, and app-side budget checks.
- **Provider feature drift**: Some endpoints may not support all parameters. Mitigate with `require_parameters: true` and model endpoint benchmark checks.
- **Streaming persistence risk**: Do not persist partial chunks. Store only final assistant message after successful completion.
- **Client cancellation**: Cancellation support varies by provider. Treat cancellation as best effort and track it in attempt metadata.
- **Reasoning cost**: Reasoning tokens are output tokens and can increase cost. Default to minimal reasoning and `exclude: true`.
- **Context window cost drift**: `8,192` input tokens is acceptable as a normal cap, but filling it on every message can exceed the initial budget. Mitigate with a `5,120` target, prompt budgeting, session compaction around `12,000-16,000` accumulated recent-message tokens, RAG trimming, and per-tenant spend caps.
- **Tool loop runaway**: Tool calls can multiply requests. Limit tool rounds to 1 or 2 and disable parallel tool calls initially.
- **Privacy restrictions reduce provider pool**: `data_collection: "deny"` and ignored providers can reduce fallback options. Benchmark before loosening privacy settings.
- **High concurrency bursts**: Average daily traffic is small, but bursts can exhaust provider or app resources. Use in-flight limits and rate limits before external calls.
- **Live facts remain credential-limited**: `get_live_facts` cannot run automatically for widget traffic until secure server-side e-commerce credential storage/admin configuration exists.
- **SSE proxy behavior**: Production proxy settings must allow streaming and avoid buffering SSE responses.

## Rollback Plan

- Keep fake provider as default and switch config back to fake if OpenRouter is unstable.
- Keep the existing synchronous endpoint unchanged so clients can fall back.
- Disable the streaming route by config or router flag if SSE causes deployment issues.
- Disable tools by setting max tool rounds to `0`.
- Remove OpenRouter from the configured provider list without changing RAG or widget session flows.
- Leave `llm_attempts` metadata compatible because Phase 8 should not require destructive schema changes.
