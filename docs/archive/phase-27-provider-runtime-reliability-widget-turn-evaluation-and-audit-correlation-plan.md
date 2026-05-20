# Phase 27: Provider Runtime Reliability, Widget-Turn Evaluation, And Audit Correlation

**Generated**: 2026-05-19
**Estimated Complexity**: High
**Status**: Completed

## Overview

Phase 27 makes the live chatbot runtime easier to trust before broad prompt and
model quality tuning. The latest manual QA showed two separate failure classes:

- A provider request can time out on the Hub side even when the provider console
  later appears to show successful requests. The Hub currently stores the
  provider response body id for successful Cerebras attempts, but it does not
  deterministically capture enough provider-correlation metadata, timing, and
  safe headers to compare Hub attempts with Cerebras or OpenRouter dashboards.
- After a long-running failed turn, the widget recovery polling can hit the same
  rate-limit bucket used for session creation. This masks the real provider
  failure with the public `Demasiados mensajes` state and can make the widget
  look unavailable even though the shopper did not send too many messages.

This phase therefore prioritizes runtime reliability, audit correlation, and
widget-turn evaluation parity. A small realistic corpus is included only to prove
that the reliability work behaves like the real widget. Broad prompt/model
quality tuning is intentionally deferred to Phase 29 after the audit trail is
accurate enough to diagnose failures.

## Current Findings

- Latest inspected session: `chat_sess_VO9M_zrnYXnNORq5peaM0gjD`.
- Turn 1 succeeded, but planner and answer provider requests were both inserted
  at `2026-05-19 12:53:17Z`, proving the current workflow can send two provider
  calls in the same second.
- Turn 2 failed in the planner phase with `timeout`, metadata
  `configured_timeout_ms: 90000`, `elapsed_ms: 95004`,
  `transport_reason: "timeout"`, and `failure_category: "receive_timeout"`.
- No provider token counts were stored for the failed planner attempt, meaning
  the Hub did not receive a usable provider response.
- Widget session restore polling continued while the failed turn was unresolved
  and eventually received Hub-side `429` on `GET /api/v1/widget/sessions/:id`.
  The widget converted that to `Demasiados mensajes`, obscuring the real
  `receive_timeout` failure.
- Existing evaluation harnesses mostly call direct chat paths such as
  `Chat.respond_to_user_message/4`, so they do not exercise the widget turn,
  Oban worker, session snapshot, retry, and admin UX path exactly as manual QA.

## Provider Documentation Notes

- Cerebras applies rate limits across request and token windows, and any
  exhausted metric can trigger limiting. Its docs show free `gpt-oss-120b`
  request limits and custom rate-limit headers such as
  `x-ratelimit-remaining-requests-day` and
  `x-ratelimit-remaining-tokens-minute`.
- Cerebras chat-completion responses include body `id`, `usage`, and
  `time_info` with `queue_time`, `prompt_time`, `completion_time`,
  `total_time`, and `created`. The dashboard request id shown in manual QA is
  not clearly documented as a response-body field, so this phase must capture
  safe request-id-like response headers when present and fall back to response
  body id plus timing when not present.
- OpenRouter exposes `X-Generation-Id` on responses and a
  `GET /api/v1/generation?id=...` endpoint for post-run request/cost/timing
  metadata. OpenRouter also supports request observability metadata on newer
  endpoints, but this phase should keep the existing chat-completions route
  unless a later phase explicitly migrates API shapes.

References:

- Cerebras rate limits:
  `https://inference-docs.cerebras.ai/support/rate-limits`
- Cerebras chat completions:
  `https://inference-docs.cerebras.ai/api-reference/chat-completions`
- OpenRouter generation metadata:
  `https://openrouter.ai/docs/api/api-reference/generations/get-generation`
- OpenRouter response caching and `X-Generation-Id`:
  `https://openrouter.ai/docs/guides/features/response-caching`

## Prerequisites

- Staging tenant remains configured with `cerebras/gpt-oss-120b` as the live
  route while OpenRouter credits are unavailable.
- Live Cerebras QA must respect short-interval pacing and the current account
  limits. Treat `1` request per second as the safe provider-request floor even
  if the account also advertises higher minute/day limits.
- Browser-facing changes must preserve widget-token-only browser auth, origin
  validation, bounded sanitized transcript storage, and read-only e-commerce
  contract behavior.
- No provider keys, raw prompts, raw customer messages, hidden reasoning, or
  sensitive headers may be rendered in browser/admin surfaces.

## Sprint 1: Provider Correlation Manifest

**Goal**: Make every Hub LLM attempt auditable against provider logs as far as
the provider exposes safe identifiers.

**Demo/Validation**:

- Run focused provider tests with fake successful, timeout, `429`, and `500`
  responses.
- Inspect an admin attempt detail and verify the operator can see safe Hub and
  provider correlation fields without secrets or raw prompts.
- Run one live Cerebras attempt and verify the attempt stores provider body id,
  timing, usage, and safe response headers if exposed.

### Task 1.1: Define Provider Correlation Metadata Contract

- **Location**:
  - `lib/chatbot_hub_ve/llm/`
  - `lib/chatbot_hub_ve/llm/providers/`
  - `test/chatbot_hub_ve/llm/`
- **Description**: Add a small shared provider-correlation shape used by
  Cerebras and OpenRouter. Include fields such as provider, model, route id,
  Hub attempt id, Hub request start/end timestamps, elapsed ms, HTTP status,
  response body id, request-id-like headers, generation id, time-info fields,
  rate-limit headers, and failure category.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Correlation metadata is structured and safe by construction.
  - Header capture is allowlisted; authorization, cookies, keys, and raw
    request/response payloads are never stored.
  - The contract supports provider responses and transport failures.
- **Validation**:
  - Unit tests for safe metadata normalization and header allowlisting.

### Task 1.2: Capture Cerebras Correlation Fields

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `test/chatbot_hub_ve/llm/providers/cerebras_test.exs`
- **Description**: Persist Cerebras body `id`, `time_info`, usage, safe
  rate-limit headers, and any response headers matching safe request-id names
  such as `x-request-id`, `request-id`, `x-correlation-id`, or provider-specific
  equivalents if present.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Successful attempts expose enough metadata to compare against the Cerebras
    dashboard time, status, tokens, and body id.
  - Timeout attempts store Hub-side start/end/elapsed metadata and explicitly
    show that no provider response was received.
  - The implementation does not assume that the Cerebras dashboard request id is
    available unless it is actually returned by the API.
- **Validation**:
  - Bypass tests for success, timeout, `429`, and server error.

### Task 1.3: Capture OpenRouter Correlation Fields

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router*_test.exs`
- **Description**: Normalize OpenRouter body id, `X-Generation-Id`,
  `openrouter_metadata`, safe provider metadata, and error response metadata.
  Add a small internal helper that can later query `/api/v1/generation` by
  generation id, but keep automatic post-run querying off by default.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Non-streaming and streaming paths store the same generation id field when
    available.
  - Future `/generation` lookup can be enabled without changing attempt schema.
  - Errors keep exact safe error class/status while redacting sensitive text.
- **Validation**:
  - Existing OpenRouter tests updated for `X-Generation-Id`.
  - New tests for missing generation id and provider error bodies.

### Task 1.4: Add Admin Correlation Display

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
- **Description**: Add compact provider-correlation fields to chat session and
  turn audit. Show Hub attempt id, workflow phase, route, provider body id,
  generation id, request-id-like header value if captured, status, elapsed time,
  provider timing, rate-limit snapshot, and failure category.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - Operators can compare Hub attempt rows with Cerebras/OpenRouter dashboards.
  - Timeout rows clearly say whether the Hub received no provider response.
  - No raw prompts, reasoning, API keys, or unallowlisted headers are exposed.
- **Validation**:
  - LiveView/admin operation tests for safe display and missing-field fallback.

## Sprint 2: Deterministic Provider Pacing

**Goal**: Prevent avoidable provider bursts across Cerebras and OpenRouter while
keeping latency predictable and auditable.

**Demo/Validation**:

- Run a planned widget turn and verify planner and answer attempts are at least
  the configured gap apart.
- Confirm the wait is logged in workflow/attempt metadata.
- Confirm tests still pass with fake providers and no real sleep in unit tests.

### Task 2.1: Add Provider Pacing Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_pacer.ex`
  - `lib/chatbot_hub_ve/application.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/llm/provider_pacer_test.exs`
- **Description**: Add a supervised provider pacer that enforces a minimum gap
  between requests by provider, model/route, and tenant. Default the gap to
  `1100ms` for Cerebras and OpenRouter staging-safe routes, with configuration
  for future provider-specific overrides.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Pacing serializes short-interval provider calls per tenant/provider route.
  - Unit tests use injectable clock/sleep or a no-sleep test mode.
  - Pacing does not replace existing concurrency limiting; it complements it.
- **Validation**:
  - Unit tests for single tenant, multiple tenants, multiple providers, and
    disabled/test mode.

### Task 2.2: Apply Pacing Around Provider Calls

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Wrap `complete_with_capacity/3` and streaming provider paths
  with the pacing policy for OpenRouter and Cerebras. Store wait time and pacing
  key in attempt metadata or workflow-step metadata.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Planned `planner -> answer` calls no longer happen in the same second.
  - Direct-answer and future streaming paths share the same pacing contract.
  - Pacing wait is visible in admin audit.
- **Validation**:
  - Focused chat workflow tests asserting pacing metadata.
  - Existing provider fallback and retry tests continue to pass.

### Task 2.3: Classify Provider Timeout Versus Provider Response

- **Location**:
  - `lib/chatbot_hub_ve/llm/error.ex`
  - provider modules
  - admin diagnostics
- **Description**: Tighten failure labels so operators can distinguish:
  Hub transport receive timeout, provider HTTP `408`, provider `429`, provider
  unavailable, provider returned invalid JSON, and client cancellation.
- **Dependencies**: Sprint 1, Task 2.2.
- **Acceptance Criteria**:
  - A timeout with no provider response is shown as Hub-side receive timeout.
  - A provider HTTP response keeps provider status/code/request-id fields.
  - Admin failure summary does not collapse these into ambiguous unavailable
    labels.
- **Validation**:
  - Provider tests plus admin operation tests.

## Sprint 3: Widget Recovery And Rate-Limit Semantics

**Goal**: Keep widget recovery durable without masking real assistant failures
as shopper message spam.

**Demo/Validation**:

- Simulate a long-running or failed turn, hide/unhide the widget, and verify the
  failed-turn retry card remains visible.
- Confirm terminal snapshot polling no longer trips the session-create limit.
- Confirm public copy distinguishes provider failure from user rate limiting.

### Task 3.1: Split Session Create And Session Snapshot Rate Limits

- **Location**:
  - `config/config.exs`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Keep strict `session_create` limits for new sessions, but add
  a separate `session_show` or `session_snapshot` limit for session restore and
  terminal polling. Use a higher but bounded default such as `60/min` per
  tenant/session/IP.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Session creation remains protected from abuse.
  - Snapshot polling for one long turn does not hit the creation bucket.
  - `429` from snapshot polling uses copy that does not blame the shopper for
    too many messages.
- **Validation**:
  - Controller tests for create and show using separate buckets.

### Task 3.2: Add Backoff To Terminal Refresh

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - widget browser smoke tests
- **Description**: Replace fixed `3s` polling up to `50` attempts with bounded
  backoff and status-aware refresh. Keep the transcript visible, keep the
  restored pending/failed message anchored, and stop polling once a turn reaches
  terminal state.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Long turns poll frequently enough for UX but do not self-DOS Hub.
  - Hide/unhide and checkout overlap flows recover to pending, completed, or
    failed state correctly.
  - The retry button is visible when a failed turn exists.
- **Validation**:
  - JS/browser smoke for hide/unhide while a turn is pending.

### Task 3.3: Refine Public Error Copy

- **Location**:
  - `assets/js/widget_frame.js`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
- **Description**: Preserve safe public states while avoiding misleading copy.
  User message rate limit should still say `Demasiados mensajes`; session
  recovery rate limit should say a softer recovery message; provider timeout
  should keep the retryable assistant failure card.
- **Dependencies**: Tasks 3.1-3.2.
- **Acceptance Criteria**:
  - Provider failures remain retryable and visible.
  - Session recovery failures do not reset the widget into greeting-only state.
  - The header status does not stay `No disponible` when only a recoverable
    snapshot poll failed.
- **Validation**:
  - Widget controller tests and browser smoke.

## Sprint 4: Widget-Turn Evaluation Harness

**Goal**: Make automated evaluation exercise the same durable path as the real
widget: widget turn row, Oban worker, workflow steps, attempts, session snapshot,
retry, and admin audit.

**Demo/Validation**:

- Run a dry-run plan showing expected widget-turn cases and provider request
  budget.
- Run one small live Cerebras widget-turn smoke with pacing enabled.
- Open admin chat audit and verify turns, attempts, provider correlation, and
  retrieval traces match manual QA surfaces.

### Task 4.1: Add Widget-Turn Runner Adapter

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add a runner mode that uses `Chat.start_widget_turn/4` and
  `Chat.run_widget_turn/2` for evaluation. Keep direct chat runner available
  only for legacy comparison or unit-speed checks.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Evaluation-created chats have real `chat_turns`, workflow steps, attempts,
    runtime diagnostics, and session snapshot behavior.
  - Evaluation metadata still marks tenant, case id, prompt budget, and runner
    kind.
  - Failures report the failed turn id and audit URL/path.
- **Validation**:
  - Unit tests asserting widget-turn rows exist after evaluation.

### Task 4.2: Update Broad Corpus Defaults To Widget-Turn Path

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Make the main broad corpus and tool-smoke commands default to
  widget-turn runner mode. Add clear dry-run output for planned provider
  requests, pacing duration, expected token ceiling, and session count.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Operators cannot accidentally run the broad corpus through the direct chat
    path unless they intentionally pass an override.
  - Dry-run output explains estimated minimum runtime from provider pacing.
  - Staging runbook commands reflect the new path.
- **Validation**:
  - Mix task or operation tests for dry-run metadata.

### Task 4.3: Add 1-2 Browser Parity Smokes

- **Location**:
  - `.qa/web/` or existing compact browser QA scripts
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a compact browser smoke for true widget parity:
  send one message, verify pending state, verify final/failed state, verify
  retry card for a controlled failure, and verify no `Nuevo chat`/close/header
  regressions.
- **Dependencies**: Tasks 3.2-4.2.
- **Acceptance Criteria**:
  - Browser smoke is bounded and does not dump token-bearing DOM logs.
  - Screenshots/traces are captured only on failure.
  - Smoke can run against staging after deploy.
- **Validation**:
  - `token-efficient-web-qa` compact Chromium smoke.

## Sprint 5: Small Reliability Proof Corpus

**Goal**: Prove the runtime improvements without doing full prompt/model tuning.

**Demo/Validation**:

- Run a small Cerebras-only live corpus through widget-turn mode.
- Confirm no self-inflicted snapshot `429`, no same-second provider bursts, and
  no ambiguous provider-correlation rows.
- Produce a short PASS/FAIL summary in the Phase 27 plan.

### Task 5.1: Define Minimal Reliability Corpus

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional fixture file under `priv/evaluation/`
- **Description**: Add a small 6-8 turn corpus focused on runtime behaviors:
  broad query with weak RAG, follow-up correction, vague recommendation, product
  reference follow-up, no-match request, hide/unhide recovery, and retryable
  failure path.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Corpus is small enough to run under current Cerebras free limits.
  - Cases are realistic but not intended to tune prompts yet.
  - Each case has expected audit properties, not only text quality assertions.
- **Validation**:
  - Dry-run validates provider request count and minimum pacing time.

### Task 5.2: Run Fake-Provider And Live Cerebras Proof

- **Location**:
  - operations module
  - `docs/archive/phase-27-provider-runtime-reliability-widget-turn-evaluation-and-audit-correlation-plan.md`
- **Description**: Run fake-provider proof first, then one live Cerebras pass
  if quota is available. Respect the deterministic provider gap and stop on the
  first provider auth/quota/configuration issue.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Plan records command, timestamp, session ids, attempt ids, provider request
    count, token usage, latency, failures, and whether provider IDs were
    captured.
  - Any live failure has enough audit metadata to decide Hub-side versus
    provider-side next action.
- **Validation**:
  - Fake-provider tests plus one bounded staging command.

## Sprint 6: Audit Parity And Turn Path Hardening

**Goal**: Close the remaining Phase 27 operator-audit gap by making chat turn
audit pages safe for structured workflow metadata and by proving a two-turn
widget-turn smoke path.

**Demo/Validation**:

- Open the latest staging turn audit created by the Phase 27 live proof and
  verify the page renders without a server internal error.
- Verify structured planner metadata such as `tool_plan` renders as a compact
  readable summary plus safe JSON details, not as a raw map/list in HEEx.
- Run one two-turn widget-turn smoke so audit rows clearly prove linked chat
  continuity, not only a one-turn provider-runtime proof.

### Task 6.1: Fix Structured Metadata Rendering In Turn Audit

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - tests under `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Render `tool_plan`, `tool_results`, provider correlation,
  pacing, and manifest fields through safe string/JSON helpers instead of
  directly rendering maps or lists.
- **Dependencies**: Sprint 1 and Sprint 4.
- **Acceptance Criteria**:
  - Turn audit does not crash when planner metadata contains a list of tool
    calls.
  - Operators see a concise tool summary such as
    `search_products · 1 planned tool`.
  - Full structured details remain available as safe JSON without raw prompts,
    keys, hidden reasoning, or unallowlisted headers.
- **Validation**:
  - Regression test with a planner workflow step whose `tool_plan` is a list of
    maps.
  - Staging audit page opens for the latest Phase 27 smoke turn.

### Task 6.2: Show Effective Runtime Settings On Audit Pages

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
- **Description**: Make session and turn audit pages show the effective runtime
  contract used by evaluation/manual turns: response mode, workflow contract,
  context budget, daily cap when available, and evaluation runner when present.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Session metadata preserves `evaluation_runner` for evaluation-created chats.
  - Turn audit uses turn metadata and attempt/workflow metadata to show the
    actual runtime path.
  - Operators can distinguish tenant settings from one-turn smoke overrides.
- **Validation**:
  - Admin operation or LiveView tests assert the runtime metadata is visible.

### Task 6.3: Add Two-Turn Widget-Turn Smoke Proof

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `docs/deployment/staging-runbook.md`
  - this plan audit log
- **Description**: Keep the one-turn proof as a provider-runtime smoke, but add
  a bounded two-turn smoke command that exercises linked context through the
  widget-turn runner.
- **Dependencies**: Tasks 6.1-6.2.
- **Acceptance Criteria**:
  - The Phase 27 audit log clearly names which smoke proves provider
    correlation and which smoke proves two-turn continuity.
  - The two-turn smoke respects provider pacing and Cerebras RPM constraints.
  - The resulting session has exactly two completed turns and auditable planner
    and answer attempts.
- **Validation**:
  - One bounded staging live command, stopped on auth/quota/configuration
    issues.

## Sprint 7: Price Reference Contract And Live-Facts Context

**Goal**: Extend the read-only e-commerce contract and Hub runtime surfaces so
VES storefront prices can carry an optional USD/reference-price context, the
latest exchange-rate value, and the exchange-rate update time without breaking
older stores that only return `currency` and `price`.

**Demo/Validation**:

- Normalize catalog product and live-facts payloads that include optional
  reference pricing fields.
- Confirm RAG grounding, server-side tool outputs, public widget grounding, and
  product cards expose only safe pricing context.
- Deploy the Hub changes first; perform full end-to-end QA after the Spree
  Store VE contract API sends the optional reference fields.

### Task 7.1: Document The Optional Price Reference Contract

- **Location**:
  - `docs/ecommerce-integration-contract.md`
  - `priv/examples/ecommerce_contract/product.json`
  - `priv/examples/ecommerce_contract/live_facts_response.json`
- **Description**: Add optional, read-only fields for reference currency,
  reference price, local/reference exchange rate, exchange-rate update time, and
  price update time. Specify that `exchange_rate` means local `currency` units
  per one `reference_currency` unit, for example VES per USD.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Existing contract consumers remain valid when these fields are absent.
  - The contract explains that these fields are informational only and must not
    enable cart, checkout, or product mutation behavior.
- **Validation**:
  - Review example payloads and focused normalizer tests.

### Task 7.2: Normalize And Preserve Reference Pricing In Hub Runtime Data

- **Location**:
  - `lib/chatbot_hub_ve/ecommerce/product.ex`
  - `lib/chatbot_hub_ve/ecommerce/live_fact.ex`
  - `lib/chatbot_hub_ve/ecommerce/normalizer.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
- **Description**: Parse the optional product/live-fact price-reference fields
  and preserve them in product metadata or live-fact structs so no database
  migration is required for the backward-compatible contract addition.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Product sync stores safe reference-pricing metadata when the source sends
    it.
  - Live facts retain fresh price-reference fields near answer time.
  - Missing fields preserve current VES-only behavior.
- **Validation**:
  - Focused e-commerce normalizer and catalog tests.

### Task 7.3: Surface Reference Pricing To RAG, Tools, Widget, And Audit

- **Location**:
  - `lib/chatbot_hub_ve/rag/citation.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/llm/tool_executor.ex`
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/*`
  - `assets/js/widget_frame.js`
- **Description**: Include safe reference pricing in final grounding and cards
  so the model can answer USD-budget questions using connected facts, while the
  widget can show a compact reference line when available.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Prompt grounding includes local price, reference price, exchange rate, and
    exchange-rate update time when available.
  - Public widget JSON includes only safe product price fields.
  - Product cards remain unchanged when reference fields are absent.
- **Validation**:
  - Focused RAG, tool, widget controller, and widget JS checks.

### Task 7.4: Deploy Hub Readiness And Record The Spree-Side QA Dependency

- **Location**:
  - `docs/archive/phase-27-provider-runtime-reliability-widget-turn-evaluation-and-audit-correlation-plan.md`
- **Description**: Commit and deploy the Hub-side readiness work, then record
  that end-to-end QA requires the Spree Store VE API to emit the optional fields
  through catalog products and live facts.
- **Dependencies**: Tasks 7.1-7.3.
- **Acceptance Criteria**:
  - Hub deploy passes `/up`.
  - Local tests prove backward compatibility.
  - Plan log explicitly says full runtime QA is pending Spree API update.
- **Validation**:
  - `mix precommit`.
  - Staging `/up` check.

## Sprint 8: Catalog Price Reference Admin QA And Full Sync Proof

**Goal**: Make the new price-reference contract visible to operators, refresh
the whole staging catalog after the Spree Store VE contract update, and close
Phase 27 with a live widget-turn proof that USD-budget questions use connected
reference pricing instead of guessed exchange rates.

**Demo/Validation**:

- Admin catalog index shows local price plus USD/reference price when available.
- Admin catalog product detail shows local price, reference price, exchange
  rate, exchange-rate update time, and product price update time in a readable
  panel.
- Staging full catalog sync runs after deploy and stores reference-pricing
  metadata across the catalog.
- A live widget-turn QA asks a USD-budget product question and the resulting
  answer/product cards can be audited in admin.

### Task 8.1: Add Reference Pricing To Admin Catalog Index And Detail

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/catalog_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/catalog_live/show.ex`
  - tests under `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Render compact local/reference price information on the
  catalog table and a dedicated readable price-reference panel on product
  detail, while leaving the raw safe metadata JSON available for deeper audits.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - Operators can see VES price, USD reference price, exchange rate, and update
    timestamps without opening JSON.
  - Missing reference-pricing fields render as `-` and do not break older
    catalog records.
  - No secrets, credentials, or raw integration metadata are exposed.
- **Validation**:
  - Focused LiveView/catalog tests.
  - Browser admin catalog smoke after staging deploy.

### Task 8.2: Full Staging Catalog Sync And Reference Field Audit

- **Location**:
  - Staging runtime command or admin sync-run path.
  - this plan audit log.
- **Description**: Run a full staging catalog sync after the Hub deploy so all
  products ingest the Spree reference-pricing fields and reindex their RAG
  chunks when changed.
- **Dependencies**: Task 8.1 and deployed Spree contract update.
- **Acceptance Criteria**:
  - Sync run succeeds.
  - Sampled products have `metadata.price_reference`.
  - Any products missing reference fields are counted and documented.
- **Validation**:
  - Staging read-only audit command.

### Task 8.3: Live Widget-Turn USD Budget QA

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex` if a reusable case
    already exists, otherwise staging widget-turn runtime command.
  - Admin chat session/turn audit pages.
  - this plan audit log.
- **Description**: Run one bounded live widget-turn QA using Cerebras and a
  USD-budget prompt, then verify the final answer and product cards rely on the
  connected reference-pricing fields.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - The turn completes without provider/runtime errors.
  - The answer does not invent exchange rates.
  - Grounding/live facts include reference price and exchange-rate metadata.
  - Product cards render local VES price plus compact USD reference when
    selected products have reference fields.
- **Validation**:
  - One live widget-turn QA respecting provider pacing and Cerebras RPM.
  - Admin audit browser smoke for the resulting session/turn.

## Testing Strategy

- Run focused unit tests while implementing:
  - `mix test test/chatbot_hub_ve/llm/provider_pacer_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/cerebras_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router*_test.exs`
  - `mix test test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- Run `mix precommit` before commit unless blocked by environment limits.
- Run a compact browser smoke after deploy for widget recovery and header
  regression checks.
- Run staging live proof with explicit Cerebras pacing, low request count, and
  safe stop conditions.

## Deployment And Smoke QA

1. Commit changes locally.
2. Stop the staging app before deploy if the known port-in-use issue appears.
3. Deploy staging.
4. Verify `/up`.
5. Run fake-provider evaluation proof.
6. Run one bounded Cerebras widget-turn proof respecting provider pacing.
7. Open admin chat session audit and verify:
   - provider correlation rows,
   - no same-second planner/answer burst,
   - no session snapshot `429`,
   - failed-turn retry visibility,
   - widget-turn runner metadata.

## Implementation And Audit Log

**Completed**: 2026-05-19

### Local Validation

- PASS: `mix assets.build`.
- PASS: Focused provider, widget controller, chat response/turn, admin
  operations, and assistant evaluation tests.
- PASS: `mix precommit` with `403` tests and `0` failures after the final
  provider pacing route-key fix.

### Commits

- `dccfbf3 Implement phase 27 runtime reliability`
- `e97b064 Fix provider pacing route keys`
- `443f9a4 Harden phase 27 chat audit pages`

### Staging Deployment

- PASS: Staging deployed with `kamal app stop -d staging && kamal deploy -d
  staging`.
- PASS: Running staging version:
  `e97b064f1685a0a6d901ad95e8daf6f67f6eed3f`.
- PASS: `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Runtime config confirmed:
  - `session_snapshot` rate limit: `60/min`.
  - `session_create` rate limit: `10/min`.
  - Cerebras provider pacing: `1100ms`.
  - OpenRouter provider pacing: `1100ms`.

### Live Widget-Turn Proof

- PASS: Dry-run showed widget-turn runner budget without spending provider
  tokens.
- FAIL, then fixed: The first live widget-turn proof failed before any provider
  request because the provider pacer used `get_in/2` on a
  `%ChatbotHubVe.LLM.Request{}` route struct. This was a Hub-side bug, not a
  provider failure. It was fixed in `e97b064`.
- PASS: Second live Cerebras widget-turn proof succeeded through the real
  widget-turn path.
  - Session: `chat_sess_n9QUCVYwA70uXs39vu5lVpAt`.
  - Turn: `chat_turn_8MFMjpmvfVBxrvASSQfqNGUN`.
  - Attempts: `455` planner, `456` answer.
  - Provider requests: `2`.
  - Token usage: `3119` input, `346` output.
  - Duration: `2143ms`.
  - Model route: `cerebras/gpt-oss-120b`.

### Provider Correlation Evidence

- PASS: Attempt `455` captured Cerebras body id
  `chatcmpl-fd788e41-45f0-47a3-85b2-bc9b6cc2cbf2`, HTTP `200`, Hub elapsed
  `454ms`, `x-request-id`/`cf-ray` value `9fe55421bed02d00-AMS`, and rate-limit
  snapshot.
- PASS: Attempt `456` captured Cerebras body id
  `chatcmpl-3b681b3c-e39d-4e4d-91d8-59f78a0fcd91`, HTTP `200`, Hub elapsed
  `386ms`, `x-request-id`/`cf-ray` value `9fe55427ea442d00-AMS`, and rate-limit
  snapshot.
- PASS: Provider pacing metadata confirmed:
  - Attempt `455`: `wait_ms: 0`, key
    `tenant:2:cerebras:cerebras/gpt-oss-120b`.
  - Attempt `456`: `wait_ms: 447`, key
    `tenant:2:cerebras:cerebras/gpt-oss-120b`.
- PASS: Correlation metadata stayed within the safe metadata allowlist; no raw
  prompts, provider keys, cookies, authorization headers, or raw payloads were
  stored.

### Browser QA

- PASS: Compact Chromium staging storefront smoke:
  `BASE_URL=http://82.39.186.26:34159/ HUB_URL=http://82.39.186.26:34160
  TENANT_PUBLIC_ID=ten_g6PuNsp2Cjaz4cpT npx playwright test --project=chromium
  tests/staging-widget.spec.mjs --reporter=line`
  - `3 passed`.
- PASS: Admin audit browser smoke after creating a staging QA admin operator:
  `BASE_URL=http://82.39.186.26:34160
  CHAT_AUDIT_TENANT_ID=2
  CHAT_AUDIT_SESSION_ID=chat_sess_n9QUCVYwA70uXs39vu5lVpAt
  CHAT_AUDIT_TURN_ID=chat_turn_8MFMjpmvfVBxrvASSQfqNGUN
  npx playwright test --project=chromium tests/admin-chat-audit.spec.mjs
  --reporter=line`
  - `1 passed`.

### Sprint 6 Follow-Up Evidence

- FOUND: The latest Phase 27 turn audit could fail with a server internal error
  because `tool_plan` is a structured list of maps and the LiveView rendered it
  as a plain text value. This was an admin render bug; the underlying
  `AdminOperations.turn_audit/2` data was present and safe.
- FIXED: Turn audit now renders structured workflow metadata through compact
  helpers and safe JSON details. Session and turn audit pages now include a
  `Runtime` panel for response mode, workflow contract, context budget, daily
  cap when available, and evaluation runner.
- PASS: Focused local regression:
  `mix test test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs
  test/chatbot_hub_ve/admin_operations_test.exs
  test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `19 tests`, `0 failures`.
- PASS: Full local gate after Sprint 6:
  - `mix precommit`
  - `405 tests`, `0 failures`.
- PASS: Staging deployed with commit
  `443f9a49c1a5ea3764486f923d8a1f8bbbde1465`.
- PASS: `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Prior one-turn Phase 27 audit page opens through the admin browser
  smoke using public ids:
  - Session: `chat_sess_n9QUCVYwA70uXs39vu5lVpAt`.
  - Turn: `chat_turn_8MFMjpmvfVBxrvASSQfqNGUN`.
- PASS: Two-turn widget-turn smoke completed through the durable widget-turn
  runner.
  - Session: `chat_sess_W3rkNYkHf7fSUOReiOiGh5vb`.
  - Turns:
    - `chat_turn_rszDh1bDvVw3j1_0SQbTZJov`.
    - `chat_turn_Ge4oRTNlK92jGXT1joQjO5E1`.
  - Attempts: `457`, `458`, `459`, `460`.
  - Provider requests: `4`.
  - Token usage: `7611` input, `785` output.
  - Duration: `16596ms`.
  - Model route: `cerebras/gpt-oss-120b`.
- PASS: Provider correlation for the two-turn smoke captured Cerebras body ids,
  safe `x-request-id`/`cf-ray` headers, HTTP `200`, Hub timings, rate-limit
  snapshots, and provider pacing metadata on all four attempts.
- PASS: Admin browser smoke opens the two-turn session/turn audit:
  `CHAT_AUDIT_SESSION_ID=chat_sess_W3rkNYkHf7fSUOReiOiGh5vb
  CHAT_AUDIT_TURN_ID=chat_turn_Ge4oRTNlK92jGXT1joQjO5E1`
  - `1 passed`.
- PASS: Storefront Chromium widget smoke after deploy:
  - `3 passed`.

### Sprint 7 Follow-Up Evidence

- FIXED: The Hub read-only contract now accepts optional price-reference fields
  for catalog products and live facts:
  - `reference_currency`
  - `reference_price` for live facts
  - `reference_price_min` / `reference_price_max` for catalog products
  - `exchange_rate`
  - `exchange_rate_updated_at`
  - `price_updated_at`
- FIXED: Product sync preserves reference-pricing context in safe catalog
  metadata without a database migration, so stores that omit the new optional
  fields continue to work unchanged.
- FIXED: RAG grounding, catalog chunks, server-side tool results, public widget
  grounding, and product cards can surface safe reference-pricing context when
  available.
- PASS: Focused local contract/runtime tests:
  `mix test test/chatbot_hub_ve/ecommerce/normalizer_test.exs
  test/chatbot_hub_ve/ecommerce/http_client_test.exs
  test/chatbot_hub_ve/catalog_test.exs
  test/chatbot_hub_ve/rag/live_facts_test.exs
  test/chatbot_hub_ve/llm/tool_executor_test.exs
  test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `41 tests`, `0 failures`.
- PASS: Widget/chat focused regressions:
  `mix assets.build && mix test
  test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs
  test/chatbot_hub_ve/chat_response_test.exs
  test/chatbot_hub_ve/llm/tool_plan_executor_test.exs`
  - `45 tests`, `0 failures`.
- PASS: Full local gate:
  - `mix precommit`
  - `406 tests`, `0 failures`.
- RESOLVED BY SPRINT 8: The Spree Store VE staging API now emits optional
  reference-pricing fields in catalog products and live facts. Full end-to-end
  USD/reference-price QA is no longer blocked.
- NOTE: Product checksums should continue to change when reference-pricing
  fields change. Live answers should still prefer live facts because local
  prices and exchange rates are volatile.

### Sprint 8 Follow-Up Evidence

- FIXED: Admin catalog index now shows local price plus compact reference price
  and exchange-rate columns.
- FIXED: Admin catalog product detail now shows a readable `Price reference`
  panel with local price, reference price, exchange rate, exchange-rate update
  time, and product price update time while keeping the safe metadata JSON for
  deeper audit.
- PASS: Focused local admin regression:
  `mix test test/chatbot_hub_ve_web/live/admin/catalog_rag_jobs_live_test.exs`
  - `5 tests`, `0 failures`.
- PASS: Full local gate:
  - `mix precommit`
  - `406 tests`, `0 failures`.
- PASS: Staging deployed with commit
  `fe86e8b25a281cc1b831f0a296987ae6a89f714d`.
- PASS: `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Full staging catalog sync succeeded after deploy.
  - Sync run: `3`.
  - Products seen: `126`.
  - Products inserted/updated/soft-deleted: `0/0/0` because the latest
    reference-pricing checksum state was already present.
  - Active products audited: `126`.
  - Active products with complete reference-pricing metadata: `126`.
  - Missing complete reference-pricing metadata: `0`.
  - Sample exchange rate: `VES 520.9142 / USD 1`.
  - Sample exchange-rate update time: `2026-05-20T04:00:00Z`.
- PASS: Admin catalog browser smoke confirmed the `Reference`, `Rate`, and
  product-detail `Price reference` fields on staging.
- PASS: Live widget-turn USD-budget QA completed through the deployed durable
  widget-turn path.
  - Session: `chat_sess_VI6x5oIQQC-2YAIKhnVFPA5f`.
  - Turn: `chat_turn_mru36irQkg5o3HVXramQFmf4`.
  - Attempts: `471` planner, `472` answer.
  - Provider requests: `2`.
  - Token usage: `3927` input, `448` output.
  - Duration: `1958ms`.
  - Model route: `cerebras/gpt-oss-120b`.
  - Server tools: `search_products`.
  - Live facts: `succeeded` on the answer attempt.
  - Result: Answer used catalog products with USD reference prices and did not
    invent an exchange rate.
- PASS: Admin chat audit browser smoke opened the resulting session/turn audit:
  `BASE_URL=http://82.39.186.26:34160
  CHAT_AUDIT_TENANT_ID=2
  CHAT_AUDIT_SESSION_ID=chat_sess_VI6x5oIQQC-2YAIKhnVFPA5f
  CHAT_AUDIT_TURN_ID=chat_turn_mru36irQkg5o3HVXramQFmf4
  npx playwright test --project=chromium tests/admin-chat-audit.spec.mjs
  --reporter=line`
  - `1 passed`.
- PASS: Storefront Chromium widget smoke after deploy:
  `BASE_URL=http://82.39.186.26:34159/ HUB_URL=http://82.39.186.26:34160
  TENANT_PUBLIC_ID=ten_g6PuNsp2Cjaz4cpT npx playwright test
  tests/staging-widget.spec.mjs --project=chromium --reporter=line`
  - `3 passed`.

## Potential Risks And Gotchas

- Cerebras may not expose the dashboard request id shown in the console through
  the API response. The mitigation is to capture all safe request-id-like
  headers when present and always store body `id`, Hub attempt id, exact
  timestamps, usage, and `time_info`.
- A provider timeout can still show as successful in a provider dashboard if the
  provider completed after the Hub receive timeout or if logs are delayed. The
  audit must clearly show Hub receive timeout versus provider confirmed response
  rather than treating one side as authoritative without evidence.
- Provider pacing adds latency. The expected extra `~1.1s` between planner and
  answer is acceptable because it reduces avoidable failures and makes live QA
  more deterministic.
- Increasing session snapshot limits could invite polling abuse if keyed too
  broadly. The limit must remain tenant/session/IP scoped and bounded.
- Widget-turn evaluation is slower than direct chat evaluation because it uses
  the durable path. This is intentional for admin/UX parity; direct mode remains
  available only for targeted low-level tests.

## Rollback Plan

- Disable provider pacing through configuration if it causes unexpected runtime
  regressions.
- Keep the old direct evaluation runner behind an explicit option for emergency
  comparison.
- Revert widget polling/backoff changes independently from provider metadata if
  browser behavior regresses.
- Provider-correlation fields are metadata-only and can be ignored by admin
  screens if a rollback is needed; no secret-bearing data should be persisted.
