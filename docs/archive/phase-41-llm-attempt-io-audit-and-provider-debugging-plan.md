# Phase 41: LLM Attempt I/O Audit And Provider Debugging

**Generated**: 2026-05-25
**Estimated Complexity**: High
**Status**: Complete

## Completion Notes

- Added short-lived tenant-scoped LLM attempt I/O audits with sanitized exact
  provider request, response, and error JSON snapshots.
- Added authenticated admin attempt detail route with provider path metadata,
  prompt manifests, structured-output audits, native tool-loop audits, workflow
  steps, retrieval traces, linked messages, and sibling attempts.
- Added OpenRouter provider path statistics with failure/retry/cost visibility.
- Added seven-day retention pruning for attempt I/O audits.
- Added path-aware audit JSON sanitization so machine/debug identifiers and
  token budgets remain visible while secrets, hidden reasoning, and
  natural-language PII remain redacted.
- Verified with focused tests, `mix precommit`, staging health checks, admin
  browser smoke, and an OpenRouter widget QA session.

## Overview

Phase 41 adds a dedicated admin audit path for individual LLM attempts. The goal
is to make every provider request debuggable from the admin UI: exact sanitized
provider input JSON, exact sanitized provider output/error JSON, attempt state,
OpenRouter provider path labels, retry/fallback context, prompt manifests, and
provider failure statistics.

This phase is audit-only. It must not change chatbot behavior, model routing,
provider retries, prompt content, product retrieval, final-answer validation, or
the public widget API. It gives operators enough evidence to explain failures
and make future routing/backend decisions without reading logs or external
provider dashboards.

## Confirmed Product Decisions

- Store the exact provider request body sent by the backend, after existing
  application redaction/sanitization and before the HTTP call.
- Store the provider response body or provider error body for every attempt,
  whether it succeeds, fails, retries, times out after a response, or fails
  provider-shape validation.
- Store content, tool calls, usage, provider routing metadata, response ids,
  OpenRouter provider responses, and errors when present.
- Strip credentials, headers, API keys, authorization material, raw secrets, and
  hidden/private reasoning text. Keep safe reasoning metadata such as type,
  length, count, and configured effort.
- Retain attempt I/O audits for seven days, then prune completely.
- The detail route is admin-authenticated only:
  `/admin/tenants/:tenant_id/llm-attempts/:attempt_id`.
- Link the route from existing chat session and chat turn audit attempt tables.
- Add provider-path statistics grouped by OpenRouter provider labels such as
  `deepinfra/bf16`, `novita/fp4`, `google-vertex/global`, `phala`, or
  `baseten/fp4`, with success/failure counts and cost/latency signals.

## Recommended Extra Audit Data

Alongside request and response JSON, the attempt inspector should show:

- Request/response SHA-256 hashes and byte sizes, so operators can compare
  attempts without expanding large payloads.
- Provider HTTP status, OpenRouter generation id/body id, endpoint id,
  provider name, model permaslug, route candidate id, route candidate role, and
  provider strategy.
- Request flags: `response_format`, schema name/hash, `structured_outputs`,
  `tools`, `tool_choice`, `parallel_tool_calls`, reasoning effort, provider
  `require_parameters`, retry policy, and retry budget remaining.
- Attempt timeline: created, completed/failed, latency, provider pacing gap,
  retry-after/cooldown, turn deadline, and whether the widget saw a terminal
  state before timeout.
- Token/cost accounting: provider usage tokens, normalized tokens, estimated
  cost micros, and total turn/session cost context.
- Contract diagnostics: parse status, contract failure, JSON parse error
  position/token, finish reason, message keys, content type/length, tool-call
  count, and refusal presence.
- Linked artifacts: exact safe prompt manifest, structured output audit,
  native tool-loop audit, provider path events, workflow steps, retrieval trace,
  and assistant/user messages.
- Provider statistics: recent failed retries by OpenRouter provider path,
  failure category, model, workflow phase, retry policy, average latency, and
  estimated wasted cost.

## Non-Goals

- Do not store raw API keys, authorization headers, widget tokens, integration
  credentials, admin tokens, or provider secrets.
- Do not store permanent full transcripts beyond existing retention policy.
- Do not expose attempt I/O through public/widget APIs.
- Do not add model-routing changes in this phase; this phase supplies evidence
  for future routing decisions.
- Do not add a new frontend framework or JSON viewer dependency.
- Do not store hidden/private reasoning text. Keep metadata only.

## Data Model

Add a tenant-scoped `llm_attempt_io_audits` table with one row per attempt.

Suggested fields:

- `tenant_id`
- `chat_session_id`
- `user_message_id`
- `llm_attempt_id`
- `workflow_phase`
- `provider`
- `model`
- `attempt_status`
- `request_json_redacted`
- `response_json_redacted`
- `error_json_redacted`
- `request_sha256`
- `response_sha256`
- `request_bytes`
- `response_bytes`
- `openrouter_provider_name`
- `openrouter_endpoint_id`
- `openrouter_model_permaslug`
- `openrouter_status`
- `provider_generation_id`
- `provider_body_id`
- `finish_reason`
- `contract_failure`
- `failure_category`
- `retention_policy`
- `expires_at`
- timestamps

Indexes:

- Unique index on `llm_attempt_id`.
- Tenant/session index for chat audit joins.
- Tenant/provider/model/status index for admin filtering.
- Tenant/OpenRouter provider/failure index for provider statistics.
- `expires_at` index for pruning.

## Sprint 1: Capture Safe Attempt I/O

**Goal**: Persist sanitized request/response snapshots for each provider attempt
without changing runtime behavior.

**Demo/Validation**:

- Unit tests show exact request body storage for OpenRouter and Cerebras.
- Unit tests show success and failure response bodies are stored.
- Tests prove secrets and hidden reasoning are removed.
- Existing chat tests continue to pass.

### Task 1.1: Add Attempt I/O Audit Schema And Migration

- **Location**:
  - `priv/repo/migrations/*_create_llm_attempt_io_audits.exs`
  - `lib/chatbot_hub_ve/llm/attempt_io_audit.ex`
  - `lib/chatbot_hub_ve/llm/attempt_io_audits.ex`
  - `test/chatbot_hub_ve/llm/attempt_io_audits_test.exs`
- **Description**: Create the short-lived, tenant-scoped audit table and
  context module for insert/list/get/prune operations.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `llm_attempt_id` is unique.
  - Tenant scoping is enforced in every read/write function.
  - `request_json_redacted`, `response_json_redacted`, and
    `error_json_redacted` default to `{}`.
  - `expires_at` defaults to seven days from capture.
  - Large strings are bounded; maps/lists are accepted only after sanitizer.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_io_audits_test.exs`
  - Migration rollback/reapply locally.

### Task 1.2: Build Provider Payload Sanitizer

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_io_sanitizer.ex`
  - `test/chatbot_hub_ve/llm/attempt_io_sanitizer_test.exs`
- **Description**: Normalize request/response/error payloads into safe,
  pretty-printable JSON maps.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Removes keys matching credentials, tokens, authorization, cookies, secrets,
    provider raw headers, and raw internal errors.
  - Removes hidden/private reasoning content fields while retaining safe
    metadata such as reasoning type, length, detail count, and effort.
  - Preserves `messages`, `response_format`, `structured_outputs`, `tools`,
    `tool_choice`, `provider`, `models`, `usage`, `choices.message.content`,
    `choices.message.tool_calls`, `provider_responses`, and provider error
    body fields when safe.
  - Bounds individual strings and total encoded byte size with explicit
    truncation markers.
  - Computes SHA-256 and byte counts from sanitized payloads.
- **Validation**:
  - Focused sanitizer tests with OpenRouter success, OpenRouter error, Cerebras
    success, tool-call response, structured-output failure, and injected secrets.

### Task 1.3: Capture Provider Request Bodies

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - provider tests under `test/chatbot_hub_ve/llm/providers/`
- **Description**: Attach the exact sanitized provider request body to the
  started attempt audit after `RequestBuilder.build/2` and before `Req.post/2`.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Request audit records the body actually sent to the provider, including
    `stream:false` for non-stream attempts and `stream:true` for stream attempts
    if stream capture is enabled.
  - Capturing failures do not fail the chat turn.
  - Request capture does not add secrets to attempt metadata.
  - Attempt I/O audit is created for both OpenRouter and Cerebras attempts.
- **Validation**:
  - Provider Bypass/Mox tests assert persisted request JSON matches provider
    body after sanitization.

### Task 1.4: Capture Provider Response And Error Bodies

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/attempt_io_audits.ex`
  - provider tests under `test/chatbot_hub_ve/llm/providers/`
- **Description**: Update attempt I/O rows with sanitized success responses,
  provider HTTP errors, provider-shape parse failures, and transport error
  summaries.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Successful responses include provider response body, tool calls, content,
    usage, ids, and OpenRouter provider responses.
  - HTTP error responses include status and sanitized error body.
  - Transport failures include safe error class, timeout/correlation metadata,
    and no stack traces or secrets.
  - Provider-shape failures retain the exact sanitized response body that caused
    normalization failure.
  - Hidden reasoning text is stripped while reasoning diagnostics remain.
- **Validation**:
  - Tests for success, `invalid_response`, HTTP 4xx/5xx, and receive timeout
    paths.

## Sprint 2: Attempt Detail Admin Path

**Goal**: Add an authenticated admin page for one attempt with request/output
JSON, state labels, provider path, prompt manifest, and linked diagnostics.

**Demo/Validation**:

- Existing chat session/turn audit tables link each attempt id to the new page.
- Attempt page shows request JSON, response/error JSON, status labels, provider
  path labels, and linked artifacts.
- Admin LiveView tests prove tenant scoping and access control.

### Task 2.1: Add AdminOperations Attempt Audit Read Model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Add `AdminOperations.llm_attempt_audit/2` returning a
  tenant-safe attempt detail payload.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Returns attempt, session, turn/user message, assistant message, I/O audit,
    context manifest, structured output audit, tool-loop audit, workflow steps,
    retrieval traces, provider path events, and related retry attempts.
  - Returns `{:error, :not_found}` for another tenant's attempt.
  - Payload uses safe maps already sanitized by lower layers.
- **Validation**:
  - AdminOperations tests for success, missing audit row, failed attempt, and
    cross-tenant denial.

### Task 2.2: Add Attempt Detail Route And LiveView

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/live/admin/llm_attempts_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/llm_attempts_live_test.exs`
- **Description**: Add `/admin/tenants/:tenant_id/llm-attempts/:attempt_id`
  under the authenticated admin LiveView session.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Page header shows tenant, attempt id, status, workflow phase, provider,
    model, OpenRouter provider name/path, and timestamps.
  - Top summary cards show status, failure category, contract failure, HTTP
    status, latency, tokens, cost, retry policy, and provider path.
  - Request JSON and response/error JSON are shown as formatted `<pre>` blocks
    in collapsible sections with copy-friendly layout.
  - Prompt manifest layers are shown below the request JSON, with token
    estimates and pretty JSON for structured layers.
  - Linked artifacts include structured output JSON, native tool loop,
    provider path events, workflow steps, retrieval trace, and conversation
    snippets.
  - Missing I/O audit row shows a clear empty state instead of crashing.
- **Validation**:
  - LiveView tests for render, missing audit row, failed attempt, and cross
    tenant access.

### Task 2.3: Link Attempt Rows From Existing Audit Pages

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - related LiveView tests
- **Description**: Make attempt ids in existing LLM attempt tables link to the
  new attempt detail page.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Session and turn audit pages link every attempt id.
  - Link preserves tenant scope and works for succeeded and failed attempts.
  - Existing table density remains readable; no nested cards are added.
- **Validation**:
  - LiveView tests assert attempt detail links are present.

## Sprint 3: Provider Failure Statistics

**Goal**: Make expensive/repeated provider failures visible so future routing
work can avoid costly bad provider paths.

**Demo/Validation**:

- Admin audit shows recent provider path failure/success statistics grouped by
  OpenRouter provider path.
- Operators can identify providers with repeated retries, high failed cost, or
  poor latency.

### Task 3.1: Enrich Provider Path Events With I/O Audit Data

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - `lib/chatbot_hub_ve/llm/attempt_io_audits.ex`
  - `test/chatbot_hub_ve/llm/provider_path_events_test.exs`
- **Description**: Ensure provider path events can expose provider labels,
  response ids, failure category, status, latency, tokens, and estimated cost
  without duplicating full payloads.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - OpenRouter `provider_responses` map to separate provider-path rows when
    present.
  - Provider labels are normalized for display as `provider_name` plus optional
    endpoint/model detail.
  - Failed attempt rows include estimated failed cost and retry policy.
  - Existing provider path retention remains seven days.
- **Validation**:
  - Provider path tests cover multiple OpenRouter provider responses.

### Task 3.2: Add Provider Statistics Read Model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Add a read model for recent provider path statistics grouped
  by tenant, provider, requested model, OpenRouter provider name, workflow
  phase, retry policy, path status, and failure category.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Includes success count, failure count, retry count, total attempts, average
    latency, p95-like max latency if cheap to calculate, input/output tokens,
    estimated cost, and failed estimated cost.
  - Supports a default seven-day window.
  - Supports filtering by provider/model/workflow phase/status for future UI.
- **Validation**:
  - Context tests seed multiple attempts and verify grouped totals.

### Task 3.3: Add Provider Statistics Admin Section

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/llm_attempts_live/show.ex`
  - LiveView tests
- **Description**: Surface provider statistics where operators already debug
  chat behavior.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Activity page shows a compact tenant-level provider reliability table.
  - Chat session audit keeps its existing provider statistics but adds failed
    cost and retry count when available.
  - Attempt detail page shows the attempt's provider path plus tenant recent
    stats for the same requested model/provider.
  - Empty states are clear and compact.
- **Validation**:
  - LiveView tests for populated and empty statistics.

## Sprint 4: Retention, QA, And Operator Handoff

**Goal**: Prove the feature safely in local tests and staging, then document how
operators use it for provider/runtime debugging.

**Demo/Validation**:

- `mix precommit` passes.
- Staging deploy passes.
- A real OpenRouter widget QA produces attempt I/O audit rows visible in admin.
- The attempt detail page clearly shows request JSON, response JSON, and
  OpenRouter provider path labels.

### Task 4.1: Add Pruning For Attempt I/O Audits

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_io_audits.ex`
  - existing pruning worker/task modules
  - tests for retention pruning
- **Description**: Prune expired `llm_attempt_io_audits` rows with the same
  seven-day retention approach used by structured output and provider path
  audits.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Expired rows are deleted.
  - Dry-run count is available if current pruning modules support it.
  - Pruning is tenant-safe when scoped and globally safe when run by system job.
- **Validation**:
  - Pruning tests.

### Task 4.2: Add Admin Copy And Debugging Guide

- **Location**:
  - `docs/llm-provider-evaluation.md` or a new focused docs file under `docs/`
  - attempt detail LiveView copy
- **Description**: Explain how to interpret attempt I/O, provider responses,
  retry labels, and expensive provider failures.
- **Dependencies**: Sprints 2 and 3.
- **Acceptance Criteria**:
  - Documentation explains request JSON, response JSON, provider path stats,
    retry policy, structured contract failure, and hidden reasoning redaction.
  - Admin copy is concise and does not expose internal implementation jargon to
    non-technical operators more than necessary.
- **Validation**:
  - Docs review and LiveView render tests.

### Task 4.3: Full Verification And Staging QA

- **Location**:
  - test suite
  - staging admin path
- **Description**: Run local verification and staging proof.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Focused tests pass for attempt I/O audits, provider clients,
    AdminOperations, and LiveViews.
  - `mix precommit` passes.
  - Staging deploy passes and `/up` is healthy.
  - A real OpenRouter widget QA creates attempt I/O rows for success, tool-call,
    final-answer, and any retry attempt that occurs naturally.
  - Admin attempt detail page is manually checked on staging for the QA session.
- **Validation**:
  - Focused `mix test` commands.
  - `mix precommit`.
  - Staging health check.
  - Manual admin audit of one OpenRouter attempt.

## Sprint 5: Audit JSON Redaction Precision Follow-up

**Goal**: Keep admin JSON audit sections useful by preserving machine/debug
fields while still redacting real secrets, hidden reasoning, and customer text
PII.

**Context**:

- Phase 41 stores sanitized request/response JSON, but the chat text redactor is
  too broad for every JSON string. It can replace provider ids, generation ids,
  timestamps, or other machine fields with markers such as `[PHONE]`.
- `max_tokens`, token counts, provider ids, model slugs, endpoint ids, SHA
  values, SKUs, external ids, status fields, and OpenRouter provider labels are
  operational audit fields. They should remain visible unless the key is a real
  credential-bearing field.
- Natural-language fields such as message `content`, `answer_text`, queries,
  conclusions, summaries, error details, and prompt/user text should continue to
  use privacy redaction.

### Task 5.1: Add Path-aware Audit JSON Sanitization

- **Location**:
  - `lib/chatbot_hub_ve/audit/json_sanitizer.ex`
  - `lib/chatbot_hub_ve/llm/attempt_io_sanitizer.ex`
  - structured-output and native tool-loop audit sanitizers
  - focused tests under `test/chatbot_hub_ve/llm/`
- **Description**: Introduce a shared, path-aware JSON sanitizer for admin audit
  payloads.
- **Acceptance Criteria**:
  - Credential keys and raw secret-bearing strings are still redacted.
  - Hidden/private reasoning fields still store metadata only.
  - Machine ids and provider metadata are not redacted by phone/email regexes.
  - Token budget and usage fields such as `max_tokens`, `prompt_tokens`, and
    `input_token_estimate` are preserved.
  - Human text fields still redact email, phone, bearer/widget tokens, and
    secret assignments.
- **Validation**:
  - Focused sanitizer tests cover provider ids, token budget fields,
    natural-language content, hidden reasoning, and secret keys.

### Task 5.2: Normalize Admin JSON Rendering

- **Location**:
  - Admin JSON helpers/components and JSON `<pre>` call sites where practical.
- **Description**: Ensure formatted JSON blocks are readable and do not apply
  overly broad display-only redaction to already-sanitized audit payloads.
- **Acceptance Criteria**:
  - Existing safe JSON sections preserve non-sensitive debug fields.
  - Long JSON values are scrollable/readable without changing stored data.
  - Admin-only access boundaries remain unchanged.
- **Validation**:
  - Focused LiveView/browser smoke for the attempt detail path.

## Testing Strategy

- **Unit tests**:
  - Sanitizer removes secrets and hidden reasoning while preserving useful JSON.
  - Attempt I/O context enforces tenant scoping, retention, and byte/hash
    metadata.
  - Provider path stats aggregate success/failure/cost correctly.
- **Provider tests**:
  - OpenRouter request/response/error capture.
  - Cerebras request/response/error capture.
  - Provider-shape failure captures the received body.
- **Admin context tests**:
  - Attempt audit read model returns all linked artifacts.
  - Cross-tenant attempt access is denied.
- **LiveView tests**:
  - Attempt detail renders succeeded and failed attempts.
  - Session and turn audit tables link to attempt detail.
  - Provider statistics render empty and populated states.
- **System checks**:
  - `mix precommit`.
  - Staging deploy and `/up`.
  - Real OpenRouter widget QA followed by admin attempt inspection.

## Potential Risks And Gotchas

- **Sensitive data retention**: The request body contains prompt messages. The
  app already uses redacted messages, but the sanitizer must still remove
  tokens, credentials, headers, and hidden reasoning before persistence.
- **Database growth**: Exact request/response JSON can be large. Use seven-day
  retention, byte caps, and truncation markers.
- **Debuggability vs. exactness**: Truncation can make the audit less exact. The
  plan should keep payloads exact up to the configured cap and expose SHA/byte
  metadata so truncation is obvious.
- **Provider differences**: OpenRouter and Cerebras response shapes differ.
  Keep provider-specific capture close to provider clients but normalize the
  admin read model.
- **Streamed attempts**: Widget flows currently use non-stream provider calls in
  the backend runtime path, but if a stream path is audited, capture the final
  accumulated body/events rather than every chunk unless a future phase needs
  chunk-level audit.
- **Hidden reasoning**: Some providers return reasoning fields. Store metadata
  only, not reasoning text.
- **Operator overload**: Raw JSON is necessary, but the page should lead with
  state, provider path, cost, and failure labels before showing large payloads.

## Rollback Plan

- Revert the Phase 41 commits to remove the admin route and capture hooks.
- Drop `llm_attempt_io_audits` if the migration has been applied and rollback
  is needed before production.
- Existing `llm_attempts`, structured output audits, provider path events, chat
  sessions, and widget behavior remain compatible because this phase is
  additive.
- If payload capture causes unexpected storage pressure, disable capture through
  app config while keeping the table and UI empty states.
