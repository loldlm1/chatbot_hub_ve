# Plan: Phase 5 Chat Session And Widget API

**Generated**: 2026-05-08
**Estimated Complexity**: High

## Overview

Phase 5 adds the first browser-facing widget API. The goal is to let a storefront visitor start or resume an anonymous chat session and submit bounded user messages safely. This phase does not generate real assistant responses; that belongs to Phase 6 when the LLM provider boundary is planned and implemented.

The widget API sits on top of the completed foundations:

- Phase 1: tenant identity and origin allowlist.
- Phase 2: widget token verification and token secrecy.
- Phase 3: read-only e-commerce provider boundary.
- Phase 4: tenant-scoped catalog read model.

This phase must keep browser credentials low-privilege, enforce origin validation, avoid permanent raw transcript storage, and add public-facing rate limits before any heavier LLM/RAG work exists.

## Decisions

- Include session start/resume and user-message submit.
- Do not generate a real assistant response in Phase 5.
- Use `Authorization: Bearer <widget_token>` for widget auth.
- Use these widget routes:
  - `POST /api/v1/widget/sessions`
  - `GET /api/v1/widget/sessions/:session_id`
  - `POST /api/v1/widget/sessions/:session_id/messages`
- Add CORS handling from tenant origin allowlists.
- Use `Hammer` for public/widget API rate limiting.
- Use public opaque session IDs such as `chat_sess_...`; do not expose database IDs.
- Keep recent message retention at 7 days.
- Keep user messages capped at 1,500 characters.
- Keep assistant-message limits configured for later use, but do not create assistant responses yet.
- Start with deterministic redaction for emails, phone-like values, and obvious token/secret-like strings.
- Store minimal anonymous metadata only.

## Clarifications

### Hammer Rate Limiting

`Hammer` tracks how many times a key performs an action inside a time window. A key can be a composed string such as `widget:session:create:<tenant_public_id>:<origin>:<ip>`.

For each request, the API asks the limiter whether the request is allowed. If the request is under the limit, it continues. If it is over the limit, the API returns `429 Too Many Requests` with a `Retry-After` header.

This solves several problems:

- Protects public widget routes from repeated abuse.
- Reduces brute-force token attempts.
- Limits accidental frontend loops.
- Protects the database from session/message spam.
- Creates a safer boundary before LLM calls are introduced, because later LLM calls will be more expensive.

### Deterministic Redaction

Deterministic redaction means replacing obvious sensitive patterns in the same way every time before storing recent messages.

Examples:

- `ana@example.com` becomes `[EMAIL]`.
- `+58 412-123-4567` becomes `[PHONE]`.
- `chv_wgt_abc123...` or `Bearer abc...` becomes `[TOKEN]`.
- `password: secret123` becomes `password: [REDACTED]`.

These values come from user-submitted widget messages. Users may accidentally paste emails, phone numbers, tokens, passwords, or other sensitive text into chat. Phase 5 should store only the redacted message text, not the raw original message. This is intentionally simple and deterministic; deeper PII detection can be planned later.

Recommended default: implement a small `Chat.Redactor` module with conservative regexes, tests, and no external dependency.

## Prerequisites

- Phase 1 Tenant Foundation is complete.
- Phase 2 Token And Access Boundary is complete.
- Phase 4 Catalog Read Model And Sync is complete.
- `Hammer` already exists in `mix.exs`.
- Tenant origins are configured for widget clients.
- Widget tokens exist through `ApiKeys.create_key/3`.

## Sprint 1: Chat Data Model

**Goal**: Add tenant-scoped chat session and bounded message storage without browser/API routes yet.

**Demo/Validation**:

- A tenant-scoped chat session can be created with a public ID.
- A user message can be stored redacted and bounded.
- Tests prove cross-tenant access is blocked at the context level.

### Task 1.1: Generate Chat Sessions Migration

- **Location**: `priv/repo/migrations/*_create_chat_sessions.exs`
- **Description**: Add the tenant-scoped chat session table.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `public_id`, `status`, `origin`, `anonymous_ref`, `metadata`, `last_seen_at`, `expires_at`, and timestamps.
  - `public_id` is unique and opaque with a prefix such as `chat_sess_`.
  - `tenant_id` references `tenants`.
  - `status` is constrained to values such as `active`, `closed`, and `expired`.
  - Indexes exist for tenant/status, tenant/public ID, last seen, and expiration.
  - No database ID is required by browser clients.
- **Validation**:
  - Migration up/rollback/up sequence.

### Task 1.2: Generate Chat Messages Migration

- **Location**: `priv/repo/migrations/*_create_chat_messages.exs`
- **Description**: Add bounded recent message storage for chat sessions.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `chat_session_id`, `role`, `sequence`, `content_redacted`, `content_hash`, `redaction_metadata`, `metadata`, `retention_until`, and timestamps.
  - `role` is constrained to values such as `user`, `assistant`, and `system`, even though Phase 5 only writes `user`.
  - `content_redacted` is bounded by configured max length.
  - Raw message content is not stored.
  - Unique index prevents duplicate sequence numbers per session.
  - Indexes exist for tenant/session and retention cleanup.
- **Validation**:
  - Migration up/rollback/up sequence.

### Task 1.3: Add Chat Session Schema

- **Location**: `lib/chatbot_hub_ve/chat/session.ex`
- **Description**: Add session schema, changesets, public ID generation, and status validation.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Public IDs use `chat_sess_` prefix.
  - Session origin is stored only after widget auth/origin validation.
  - Metadata is a map and kept minimal.
  - Changesets pair validations with database constraints.
- **Validation**:
  - Unit tests for public ID shape, status validation, and required fields.

### Task 1.4: Add Chat Message Schema

- **Location**: `lib/chatbot_hub_ve/chat/message.ex`
- **Description**: Add message schema and changesets for redacted message storage.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Only redacted content is accepted.
  - Message role is validated.
  - Retention timestamp is required.
  - Message sequence is required and unique per session.
  - Tenant ID must match session tenant through context code.
- **Validation**:
  - Unit tests for valid user message, invalid role, missing retention, and unique sequence constraint.

### Task 1.5: Add Chat Redactor

- **Location**: `lib/chatbot_hub_ve/chat/redactor.ex`
- **Description**: Add deterministic redaction for obvious sensitive patterns.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Redacts email addresses to `[EMAIL]`.
  - Redacts common phone-like values to `[PHONE]`.
  - Redacts obvious token/header patterns to `[TOKEN]`.
  - Redacts password/secret/api-key assignments to `[REDACTED]`.
  - Returns metadata about which redactions occurred.
  - Does not call external services.
- **Validation**:
  - Unit tests with emails, phone values, widget tokens, bearer values, passwords, and normal text.

## Sprint 2: Chat Context

**Goal**: Add tenant-scoped chat session lifecycle and user-message persistence behind context functions.

**Demo/Validation**:

- A trusted tenant scope can start/resume sessions and append a redacted user message.
- Disabled/expired sessions reject new messages.
- Cross-tenant session access fails.

### Task 2.1: Add Chat Context

- **Location**: `lib/chatbot_hub_ve/chat.ex`
- **Description**: Add context functions for session lifecycle and user message append.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Functions accept `ChatbotHubVe.Tenants.Scope`.
  - Supports `start_session/2`, `get_session/2`, `get_session_by_public_id/2`, `resume_session/2`, and `append_user_message/3`.
  - Enforces tenant ownership inside context functions.
  - Updates `last_seen_at` on resume/message append.
  - Does not store raw message content.
  - Applies configured retention and max character limits.
- **Validation**:
  - `test/chatbot_hub_ve/chat_test.exs`

### Task 2.2: Add Session Resume Rules

- **Location**: `lib/chatbot_hub_ve/chat.ex`
- **Description**: Define when sessions are resumable.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Active, unexpired sessions can be resumed.
  - Closed or expired sessions cannot accept new messages.
  - Resume does not create a duplicate session.
  - Missing sessions return safe `:not_found` errors.
- **Validation**:
  - Context tests for active, closed, expired, and missing sessions.

### Task 2.3: Add Message Sequencing

- **Location**: `lib/chatbot_hub_ve/chat.ex`
- **Description**: Assign monotonically increasing message sequence numbers per session.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - First message sequence starts at `1`.
  - Later messages increment by one.
  - Race risks are limited by database uniqueness and transaction usage.
  - Duplicate sequence conflicts are handled as errors, not silent overwrites.
- **Validation**:
  - Context tests for multi-message sequence behavior.

## Sprint 3: Widget Auth, CORS, And Rate Limits

**Goal**: Add reusable web boundary components for widget authentication, tenant origin CORS, and public API rate limiting.

**Demo/Validation**:

- Widget requests authenticate with `Authorization: Bearer <widget_token>`.
- Invalid origin/token/type/scope/tenant status fails before context work.
- Over-limit requests return `429`.

### Task 3.1: Add Widget Auth Plug

- **Location**: `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`
- **Description**: Authenticate widget requests using tenant public ID, origin, and bearer widget token.
- **Dependencies**: Phase 2 `ApiKeys.verify_widget_token/4`.
- **Acceptance Criteria**:
  - Reads `Authorization: Bearer <widget_token>`.
  - Reads `tenant_public_id` from request params/body where appropriate.
  - Reads browser `Origin` header.
  - Calls `ApiKeys.verify_widget_token/4`.
  - Assigns trusted `:tenant_scope` and safe widget auth metadata.
  - Returns JSON errors without token/origin leakage details.
  - Rejects missing, malformed, wrong-type, revoked, expired, disabled-tenant, and origin-mismatch cases.
- **Validation**:
  - Plug/conn tests through widget endpoints.

### Task 3.2: Add Widget CORS Plug

- **Location**: `lib/chatbot_hub_ve_web/plugs/widget_cors.ex`
- **Description**: Handle CORS for widget routes using tenant origin allowlists.
- **Dependencies**: Tenant origins and widget auth inputs.
- **Acceptance Criteria**:
  - Handles `OPTIONS` preflight for widget routes.
  - Allows only configured tenant origins.
  - Supports `authorization` and `content-type` headers.
  - Does not use wildcard origins with credentials.
  - Returns safe denial for disallowed origins.
- **Validation**:
  - Conn tests for allowed origin, disallowed origin, missing origin, and preflight.

### Task 3.3: Add Hammer Rate Limiter Module

- **Location**:
  - `lib/chatbot_hub_ve/rate_limit.ex`
  - `lib/chatbot_hub_ve/application.ex`
  - `config/config.exs`
- **Description**: Add a project rate limiter using Hammer and supervise it.
- **Dependencies**: Existing `:hammer` dependency.
- **Acceptance Criteria**:
  - Defines a rate limiter module with ETS backend unless project config says otherwise.
  - Starts under application supervision.
  - Config exposes widget session/message/token-failure limits.
  - Tests can isolate or reset limiter state.
- **Validation**:
  - Compile and focused rate-limit tests.

### Task 3.4: Add Widget Rate Limit Plug

- **Location**: `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
- **Description**: Enforce public/widget route rate limits.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Session create limit key includes tenant public ID, origin, and remote IP.
  - Message create limit key includes tenant public ID, session public ID, and remote IP.
  - Token/auth failure limit is stricter than normal traffic.
  - Over-limit responses return `429` and `Retry-After`.
  - Rate-limit keys never include raw tokens or message content.
- **Validation**:
  - Conn tests prove allowed requests pass and over-limit requests are denied.

## Sprint 4: Widget JSON API

**Goal**: Add the public REST JSON v1 widget endpoints for sessions and user-message submission.

**Demo/Validation**:

- A valid widget client can start a session, resume it, and submit a user message.
- No real assistant response is generated.
- Browser-facing responses include only safe public IDs and safe metadata.

### Task 4.1: Add Widget Session Controller

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `lib/chatbot_hub_ve_web/router.ex`
- **Description**: Add session create and show/resume endpoints.
- **Dependencies**: Sprint 2 and Sprint 3.
- **Acceptance Criteria**:
  - `POST /api/v1/widget/sessions` creates or resumes a session for the verified tenant.
  - `GET /api/v1/widget/sessions/:session_id` resumes/fetches a verified tenant session.
  - Responses include public session ID, status, retention info, and safe timestamps.
  - Responses do not include database IDs, widget token values, integration/admin tokens, or raw user metadata.
- **Validation**:
  - Conn tests for success, invalid auth, invalid origin, revoked token, wrong token type, disabled tenant, and cross-tenant session ID.

### Task 4.2: Add Widget Message Controller

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `lib/chatbot_hub_ve_web/router.ex`
- **Description**: Add user-message submission endpoint without assistant generation.
- **Dependencies**: Sprint 2 and Sprint 3.
- **Acceptance Criteria**:
  - `POST /api/v1/widget/sessions/:session_id/messages` appends one redacted user message.
  - Request validates message presence and configured length.
  - Response includes message public/safe fields and `assistant_response: nil` or a clear `pending` placeholder.
  - No LLM provider is called.
  - Raw user message is not logged by controller code and is not stored.
- **Validation**:
  - Conn tests for success, too-long message, missing message, expired session, invalid origin, invalid token, and rate limit denial.

### Task 4.3: Add Widget JSON Error Helpers

- **Location**: `lib/chatbot_hub_ve_web/controllers/api/v1/widget/error_helpers.ex`
- **Description**: Keep widget JSON error responses consistent and safe.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Error responses use stable machine-readable codes.
  - Sensitive details are collapsed to safe messages.
  - Authorization failures do not reveal whether token, tenant, or origin was the specific problem.
- **Validation**:
  - Conn tests assert error shapes.

## Sprint 5: Documentation And Roadmap State

**Goal**: Document the widget/session boundary and keep roadmap state accurate.

**Demo/Validation**:

- Docs clearly explain widget auth, CORS, rate limits, retention, redaction, and non-goals.
- Full precommit passes.

### Task 5.1: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document Phase 5 widget API behavior and boundaries.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Docs state widget tokens are browser-safe but low privilege.
  - Docs state integration/admin tokens are never used in browser routes.
  - Docs explain bounded redacted recent message storage.
  - Docs explain rate limiting and CORS origin validation.
  - Roadmap marks Phase 5 complete after implementation and Phase 6 as next.
- **Validation**:
  - Manual docs review.

### Task 5.2: Archive Phase Plan

- **Location**: `docs/archive/phase-5-chat-session-and-widget-api-plan.md`
- **Description**: Move this plan into archive after implementation.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Active roadmap remains concise.
  - Detailed phase plan remains available for history.
- **Validation**:
  - Manual file/path review.

### Task 5.3: Final Verification

- **Location**: Whole project.
- **Description**: Run focused and full checks.
- **Dependencies**: All implementation tasks.
- **Acceptance Criteria**:
  - Chat context tests pass.
  - Widget API conn tests pass.
  - Existing tenant, API key, e-commerce, and catalog tests still pass.
  - Migrations can run and rollback.
  - Full precommit passes.
- **Validation**:
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix ecto.rollback --step 2`
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix test test/chatbot_hub_ve/chat_test.exs`
  - `direnv exec . mix test test/chatbot_hub_ve_web/controllers/api/v1/widget`
  - `direnv exec . mix test test/chatbot_hub_ve/tenants_test.exs test/chatbot_hub_ve/api_keys_test.exs`
  - `direnv exec . mix test test/chatbot_hub_ve/ecommerce test/chatbot_hub_ve/ecommerce_test.exs test/chatbot_hub_ve/catalog_test.exs`
  - `direnv exec . mix precommit`

## Testing Strategy

- Use context tests for tenant scoping, session lifecycle, redaction, retention, and message sequencing.
- Use controller/conn tests for widget auth, CORS, rate limiting, and JSON response shapes.
- Test invalid origin, missing origin, revoked widget token, wrong token type, expired token, disabled tenant, and cross-tenant session access.
- Test that raw widget tokens and raw user messages are not stored in database fields created by this phase.
- Test rate-limit denial with `429` and `Retry-After`.
- Test CORS preflight before normal request handling.
- Keep LLM/assistant response generation out of scope.

## Potential Risks And Gotchas

- CORS preflight does not always include the same data as the final request. The implementation must still validate final request auth/origin, not rely on preflight alone.
- Avoid logging request bodies in widget controllers because raw user messages can be sensitive.
- Rate-limit keys must not include raw tokens or raw message text.
- Redaction is not perfect PII detection. It reduces obvious sensitive storage but should not be presented as complete privacy filtering.
- Deterministic redaction can alter user meaning. The raw message should not be retained to "fix" this in Phase 5.
- Message sequence increments can race. Use a transaction and database uniqueness to keep failures explicit.
- Browser-safe widget tokens are still credentials. They should be low-privilege, origin-restricted, revocable, and rate-limited.
- Real assistant responses are intentionally delayed until Phase 6 to avoid mixing session storage with provider behavior.

## Rollback Plan

- Roll back chat session/message migrations.
- Remove `Chat` context modules and tests.
- Remove widget plugs/controllers/routes and tests.
- Remove `RateLimit` supervision/config if nothing else uses it yet.
- Revert docs and roadmap updates.
- No e-commerce provider data or catalog data needs rollback because Phase 5 should not mutate those systems.

