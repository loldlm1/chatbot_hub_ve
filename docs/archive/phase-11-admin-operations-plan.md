# Plan: Phase 11 Admin Operations

**Generated**: 2026-05-09
**Estimated Complexity**: High
**Status**: Implemented

## Overview

Phase 11 adds the first internal operator/admin surface for the hub. The goal is to manage tenants, origins, tokens, connection settings, catalog state, RAG indexing, and safe operational summaries without touching the database manually.

This phase is for **hub operator accounts**, not tenant customer accounts. The `Accounts` context should own internal operators such as `owner`, `admin`, and `viewer`. Tenant-side staff/customer accounts remain a future phase after the tenant-facing admin product model is clearer.

The admin UI should be a quiet operational LiveView dashboard under `/admin`: dense, clean, table-driven, tenant-aware, and built for repeated operations. Long-running work must be enqueued through known Oban workers or context functions, never executed inline from a LiveView process.

## Key Decisions

- Add real database-backed internal operator accounts in `Accounts`.
- Use email/password auth for the first version.
- Add a Mix task to create the first operator from explicit CLI/env input.
- Use `/admin` as the admin entry point.
- Use global internal operator roles for now:
  - `owner`
  - `admin`
  - `viewer`
- Defer tenant customer/staff accounts.
- Add a lightweight persistent `Audit` context for sensitive operator actions.
- Show no full chat transcript or raw customer message content in Phase 11.
- Show safe chat/session/retrieval/LLM summaries only.
- API key UI must show raw generated tokens once, never persist them, never log them, and never place them in flash/session/URLs.
- Catalog sync and RAG reindex controls enqueue known work; there is no arbitrary job enqueue UI.

## Planning References

- Phoenix LiveView security docs via Context7:
  - Use authenticated `live_session` groups with `on_mount` hooks for admin LiveViews.
  - Keep authorization checks centralized for the admin session.
  - Use route-level browser auth plus LiveView mount authorization.
- Project rules:
  - `AGENTS.md`
  - `docs/security.md`
  - `docs/architecture.md`
  - `docs/next-integration-roadmap.md`
- Existing contexts:
  - `lib/chatbot_hub_ve/tenants.ex`
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `lib/chatbot_hub_ve/ecommerce.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/rag.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`

## Non-Goals

- No tenant customer/staff account model.
- No public tenant admin portal.
- No OAuth, SSO, magic links, invites, or MFA in the first admin version.
- No full chat transcript viewer.
- No raw prompt/provider payload viewer.
- No arbitrary Oban job creation UI.
- No persisted raw integration/e-commerce credentials.
- No cart, checkout, order, product mutation, or support handoff controls.
- No broad visual redesign of the public app.

## Prerequisites

- Phase 10 is complete and committed.
- PostgreSQL is available for new migrations.
- `TOKEN_DIGEST_SECRET` remains configured for API key digests.
- Admin password hashing dependency must be selected and added before auth implementation.
- Existing `mix precommit` remains the completion gate.

## Sprint 1: Operator Accounts And Auth Foundation

**Goal**: Add secure internal operator authentication before any admin data is exposed.

**Demo/Validation**:

- A first operator can be created locally through a Mix task.
- `/admin` redirects unauthenticated users to login.
- An authenticated operator can access an empty admin dashboard.
- Logout clears the session.

### Task 1.1: Add Password Hashing Dependency

- **Location**:
  - `mix.exs`
  - `mix.lock`
- **Description**: Add a Phoenix-compatible password hashing dependency, preferably `bcrypt_elixir`, unless implementation research identifies a stronger local convention.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Password hashes are never reversible.
  - Tests can use lower hashing cost in test environment if needed.
  - Dependency choice is documented in the plan implementation notes or README if needed.
- **Validation**:
  - `mix deps.get`
  - `mix compile --warnings-as-errors`

### Task 1.2: Add Accounts Operator Schema

- **Location**:
  - `priv/repo/migrations/*_create_accounts_users.exs`
  - `lib/chatbot_hub_ve/accounts.ex`
  - `lib/chatbot_hub_ve/accounts/user.ex`
  - `test/chatbot_hub_ve/accounts_test.exs`
- **Description**: Add internal operator users. Table name can be `accounts_users`; docs and module names must clarify these are hub operators, not tenant users.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Fields include email, hashed password, role, status, confirmed_at or activated_at, last_login_at, timestamps.
  - Roles are constrained to `owner`, `admin`, `viewer`.
  - Statuses are constrained to `active`, `disabled`.
  - Email is unique using `citext` if practical.
  - Password hashes are never returned in inspect-safe UI data.
- **Validation**:
  - Accounts context tests for create, authenticate, invalid password, disabled operator, role validation, unique email.

### Task 1.3: Add Session Token Storage

- **Location**:
  - `priv/repo/migrations/*_create_accounts_user_tokens.exs`
  - `lib/chatbot_hub_ve/accounts/user_token.ex`
  - `lib/chatbot_hub_ve/accounts.ex`
- **Description**: Add session token storage for browser admin sessions using hashed tokens.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Raw session tokens are stored only as hashes.
  - Expiration is enforced.
  - Logout deletes the current session token.
  - Disabled operators cannot keep using old sessions after auth checks refresh their status.
- **Validation**:
  - Tests for token generation, lookup, expiration, logout, disabled operator rejection.

### Task 1.4: Add First Operator Mix Task

- **Location**:
  - `lib/mix/tasks/accounts.create_operator.ex`
  - `README.md`
  - `.envrc.example`
- **Description**: Add a Mix task to create or update the first internal operator from explicit CLI args or env vars.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Supports email, password, role.
  - Defaults role to `owner` only when no owner exists or when explicitly passed.
  - Does not log the password.
  - Can be run in dev and through release eval instructions later.
- **Validation**:
  - Task test or focused manual dry run in test database.

### Task 1.5: Add Browser Auth Routes And Plugs

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/controllers/admin/session_controller.ex`
  - `lib/chatbot_hub_ve_web/user_auth.ex` or `admin_auth.ex`
  - `test/chatbot_hub_ve_web/controllers/admin/session_controller_test.exs`
- **Description**: Add login/logout routes and browser session auth helpers for internal operators.
- **Dependencies**: Tasks 1.2, 1.3.
- **Acceptance Criteria**:
  - `/admin/login` supports email/password.
  - `/admin/logout` clears the session token.
  - Auth helpers assign `current_operator`.
  - Unauthenticated `/admin` access redirects to login.
  - Auth errors are generic and do not reveal whether an email exists.
- **Validation**:
  - Conn tests for login success, invalid login, logout, redirect behavior.

### Task 1.6: Add Admin LiveSession And Empty Dashboard

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/live/admin_live_auth.ex`
  - `lib/chatbot_hub_ve_web/live/admin/dashboard_live.ex`
  - `lib/chatbot_hub_ve_web/components/layouts.ex`
  - `test/chatbot_hub_ve_web/live/admin/dashboard_live_test.exs`
- **Description**: Add `/admin` authenticated LiveView session and a minimal dashboard shell.
- **Dependencies**: Task 1.5.
- **Acceptance Criteria**:
  - Admin LiveViews are grouped under an authenticated `live_session`.
  - `on_mount` checks operator auth and role status.
  - LiveViews receive `current_operator`.
  - Layout uses `<Layouts.app flash={@flash} ...>` conventions or a dedicated admin layout that preserves project rules.
- **Validation**:
  - LiveView tests for authenticated render and unauthenticated redirect.

## Sprint 2: Audit Foundation

**Goal**: Record sensitive operator actions before admin workflows can mutate tenant or credential state.

**Demo/Validation**:

- Login/logout and first admin actions create safe audit events.
- Audit metadata excludes raw tokens, passwords, prompts, provider payloads, and customer text.

### Task 2.1: Add Audit Event Schema And Context

- **Location**:
  - `priv/repo/migrations/*_create_audit_events.exs`
  - `lib/chatbot_hub_ve/audit.ex`
  - `lib/chatbot_hub_ve/audit/event.ex`
  - `test/chatbot_hub_ve/audit_test.exs`
- **Description**: Add lightweight persistent audit events for operator actions.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Fields include operator user id, tenant id nullable, action, target_type, target_id, metadata, IP, user agent, timestamps.
  - Metadata is sanitized through an allowlist/denylist utility.
  - Context supports tenant-scoped and global audit queries.
  - DB indexes support operator, tenant, action, target, and inserted_at lookups.
- **Validation**:
  - Tests for create/list, metadata redaction, tenant filtering.

### Task 2.2: Add Audit Helpers For Conn And LiveView Actions

- **Location**:
  - `lib/chatbot_hub_ve_web/admin_audit.ex`
  - `lib/chatbot_hub_ve_web/controllers/admin/session_controller.ex`
  - `lib/chatbot_hub_ve_web/live/admin/*`
- **Description**: Add small helper functions to capture operator, tenant, IP, user agent, and safe metadata consistently.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Login/logout events are recorded.
  - Future LiveViews can call one helper for sensitive actions.
  - Audit helper refuses or redacts sensitive keys.
- **Validation**:
  - Conn/LiveView tests assert audit records for login/logout and sample action.

## Sprint 3: Tenant And Origin Operations

**Goal**: Let operators inspect and manage tenant state through tenant-aware screens.

**Demo/Validation**:

- Operators can list tenants, open a tenant detail page, update status/tier/settings, and manage allowed widget origins.
- Viewer role can read but cannot mutate.

### Task 3.1: Add Admin Tenant Listing

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.html.heex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add tenant list with status/tier filters and links to detail pages.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Shows tenant name, public id, status, tier, origin count, and timestamps.
  - Does not expose sensitive settings values beyond safe metadata.
  - Handles empty state.
- **Validation**:
  - LiveView tests for listing, filtering, empty state.

### Task 3.2: Add Tenant Detail And Safe Edit Form

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/form_component.ex`
  - `lib/chatbot_hub_ve/tenants.ex`
- **Description**: Add tenant detail page and safe status/tier/settings edits.
- **Dependencies**: Task 3.1, Sprint 2.
- **Acceptance Criteria**:
  - `owner` and `admin` can update tenant status/tier.
  - `viewer` cannot update.
  - Disabled tenants are clearly marked.
  - Every mutation writes an audit event.
- **Validation**:
  - LiveView tests for allowed update, forbidden viewer update, audit creation.

### Task 3.3: Add Tenant Origin Management

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/origins_component.ex`
  - `lib/chatbot_hub_ve/tenants.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenant_origins_test.exs`
- **Description**: Add origin add/disable controls using existing `Tenants.add_origin/2` and `Tenants.disable_origin/2`.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Operators can add normalized widget origins.
  - Operators can disable origins.
  - Existing validation errors render safely.
  - Mutations are audited.
- **Validation**:
  - Tests for add, duplicate/invalid origin, disable, viewer forbidden.

## Sprint 4: Token And Connection Operations

**Goal**: Manage tenant API keys and connection settings safely from admin.

**Demo/Validation**:

- Operator can create a widget/integration/admin token for a tenant and see the raw token exactly once.
- Operator can revoke or rotate tokens.
- Operator can manage safe e-commerce connection settings without storing raw provider credentials.

### Task 4.1: Add Tenant API Key List

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.html.heex`
  - `test/chatbot_hub_ve_web/live/admin/api_keys_live_test.exs`
- **Description**: Add tenant-scoped API key list for widget, integration, and admin token records.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Shows name, token type, prefix, scopes, status, expiration, last used, rotated/revoked state.
  - Never shows token digest or raw token.
  - Filters by token type/status.
- **Validation**:
  - Tests prove digest/raw token are absent from rendered HTML.

### Task 4.2: Add One-Time Token Creation Flow

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/form_component.ex`
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `docs/security.md`
- **Description**: Add token creation through `ApiKeys.create_key/3` with a one-time raw token reveal.
- **Dependencies**: Task 4.1, Sprint 2.
- **Acceptance Criteria**:
  - Raw token is displayed only in the immediate creation response view.
  - Raw token is not stored in database, audit metadata, logs, flash, URL params, session, telemetry, or long-lived assigns.
  - Integration/admin token creation is restricted to `owner` unless explicitly loosened during implementation.
  - Audit records include token type and key id/prefix only, not raw token.
- **Validation**:
  - Tests assert raw token is shown once and absent after navigation/reload.
  - Tests assert raw token and digest are absent from audit records.

### Task 4.3: Add Token Revoke And Rotate Actions

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
  - `lib/chatbot_hub_ve/api_keys.ex`
- **Description**: Add revoke and rotate actions using existing `ApiKeys.revoke_key/2` and `ApiKeys.rotate_key/3`.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Revocation changes status and audits action.
  - Rotation creates replacement and marks old token rotated.
  - Raw rotated token is revealed once under the same safety rules.
  - Viewer role cannot mutate.
- **Validation**:
  - LiveView tests for revoke, rotate, one-time reveal, viewer forbidden.

### Task 4.4: Add E-Commerce Connection Settings UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/form_component.ex`
  - `lib/chatbot_hub_ve/ecommerce.ex`
  - `test/chatbot_hub_ve_web/live/admin/connections_live_test.exs`
- **Description**: Add list/create/update UI for tenant e-commerce connection settings.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Shows provider, base URL, status, auth strategy, credential hint, safe settings, timestamps.
  - Does not accept or persist raw provider token/API key values.
  - Mutations are audited.
- **Validation**:
  - Tests for create/update, tenant isolation, secret-field rejection/redaction.

## Sprint 5: Catalog, Sync, RAG, And Job Operations

**Goal**: Give operators safe visibility and narrow controls over catalog sync and RAG indexing.

**Demo/Validation**:

- Operators can inspect catalog products and sync runs.
- Operators can enqueue known sync/reindex actions.
- Operators can see job summaries without arbitrary job manipulation.

### Task 5.1: Add Catalog Product Read-Only Screens

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/catalog_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/catalog_live/show.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
  - `test/chatbot_hub_ve_web/live/admin/catalog_live_test.exs`
- **Description**: Add tenant-scoped product list/detail screens.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - List supports search/status filters.
  - Detail shows safe product fields, sync status, source checksum, URL, and RAG status.
  - No product mutation controls.
- **Validation**:
  - Tests for tenant isolation, filters, no secret metadata rendering.

### Task 5.2: Add Sync Run Status Screens

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/sync_runs_live/index.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
  - `test/chatbot_hub_ve_web/live/admin/sync_runs_live_test.exs`
- **Description**: Add tenant-scoped sync run list/detail with success/failure counts and sanitized error fields.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Shows recent sync runs by tenant/connection/status.
  - Errors are sanitized and bounded.
  - No raw runtime integration tokens are shown.
- **Validation**:
  - Tests for filtering, sanitized errors, tenant isolation.

### Task 5.3: Add Controlled Catalog Sync Action

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/sync_runs_live/index.ex`
  - `lib/chatbot_hub_ve/catalog/workers/*` or `lib/chatbot_hub_ve/catalog.ex`
  - `test/chatbot_hub_ve_web/live/admin/sync_actions_test.exs`
- **Description**: Add a narrow `Sync now` operation that enqueues known catalog sync work instead of running inline.
- **Dependencies**: Task 5.2, Sprint 2.
- **Acceptance Criteria**:
  - The action is restricted to `owner`/`admin`.
  - If a runtime integration token is required, it is accepted only for that action, never persisted, never audited, and never assigned after the event.
  - The UI does not support arbitrary job creation.
  - Action is audited without secrets.
- **Validation**:
  - Tests for enqueue behavior, role restrictions, secret redaction, audit event.

### Task 5.4: Add RAG Chunk Status And Reindex Controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/rag_live/index.ex`
  - `lib/chatbot_hub_ve/rag/chunks.ex`
  - `lib/chatbot_hub_ve/rag/workers/product_chunk_index_worker.ex`
  - `test/chatbot_hub_ve_web/live/admin/rag_live_test.exs`
- **Description**: Add RAG index status and controlled reindex actions for a product or tenant.
- **Dependencies**: Task 5.1, Sprint 2.
- **Acceptance Criteria**:
  - Shows chunk counts by status/model/dimension.
  - Shows stale/failed embedding counts.
  - Can enqueue known product/tenant reindex jobs.
  - Reindex actions are audited.
- **Validation**:
  - Tests for chunk stats, enqueue, tenant isolation, viewer forbidden.

### Task 5.5: Add Job Status Summary

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/jobs_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/jobs_live_test.exs`
- **Description**: Add read-only Oban job summaries for known queues.
- **Dependencies**: Tasks 5.3, 5.4.
- **Acceptance Criteria**:
  - Shows counts by queue/state.
  - Shows recent failed jobs with bounded/sanitized errors.
  - Does not expose raw args that could contain secrets.
  - Does not allow arbitrary retry/cancel in Phase 11 unless explicitly added with audit and role checks.
- **Validation**:
  - Tests for state counts, sanitized args/errors, role access.

## Sprint 6: Safe Operational Summaries

**Goal**: Show useful health and support signals without exposing private conversation content.

**Demo/Validation**:

- Admin dashboard summarizes tenant activity, chat session counts, LLM attempt status, retrieval status, and cost estimates where available.
- No full chat content is rendered.

### Task 6.1: Add Tenant Operations Summary Context

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Add query functions for safe dashboard summaries.
- **Dependencies**: Previous sprints.
- **Acceptance Criteria**:
  - Summaries include tenant counts, active/disabled counts, catalog product counts, sync status counts, RAG chunk counts, chat session counts, LLM attempt status counts.
  - Queries are bounded and indexed where practical.
  - No raw messages, prompts, provider payloads, tokens, or credentials are returned.
- **Validation**:
  - Context tests for values, tenant scoping, no sensitive fields.

### Task 6.2: Expand Admin Dashboard

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/dashboard_live.ex`
  - `lib/chatbot_hub_ve_web/live/admin/dashboard_live.html.heex`
  - `test/chatbot_hub_ve_web/live/admin/dashboard_live_test.exs`
- **Description**: Replace empty dashboard with dense operational overview.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Shows compact status bands/cards and tables.
  - Links to tenant, catalog, sync, RAG, token, and job screens.
  - Uses restrained LiveView UI patterns and no marketing layout.
  - Viewer role can access read-only dashboard.
- **Validation**:
  - LiveView tests for dashboard render and sensitive content absence.

### Task 6.3: Add Safe Chat And LLM Summaries

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenant_activity_live/*`
  - `test/chatbot_hub_ve_web/live/admin/tenant_activity_live_test.exs`
- **Description**: Add safe per-tenant activity summary without full chat transcript access.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Shows session counts, message counts, summary counts, retrieval trace counts, LLM attempt counts/status, estimated cost totals if already available.
  - Does not render `Chat.Message.content_redacted` in Phase 11.
  - Does not render raw prompts/provider payloads.
- **Validation**:
  - Tests insert messages and assert content is absent while counts are present.

## Sprint 7: Documentation, Hardening, And Final Review

**Goal**: Make the admin surface understandable, testable, and safe to operate.

**Demo/Validation**:

- README explains first operator creation.
- Security docs describe admin token and audit rules.
- Full precommit passes.

### Task 7.1: Update Documentation

- **Location**:
  - `README.md`
  - `.envrc.example`
  - `docs/security.md`
  - `docs/architecture.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document admin setup, first operator creation, audit behavior, token reveal rules, and admin non-goals.
- **Dependencies**: Previous sprints.
- **Acceptance Criteria**:
  - Local setup docs include first operator command.
  - Security docs cover admin sessions, roles, audit events, token reveal, and no transcript policy.
  - Roadmap marks Phase 11 complete only after implementation and verification.
- **Validation**:
  - Documentation review.

### Task 7.2: Add Security Regression Tests

- **Location**:
  - `test/chatbot_hub_ve_web/live/admin/*`
  - `test/chatbot_hub_ve/accounts_test.exs`
  - `test/chatbot_hub_ve/audit_test.exs`
- **Description**: Add focused tests for the highest-risk admin paths.
- **Dependencies**: Previous sprints.
- **Acceptance Criteria**:
  - Cross-tenant admin data leakage is tested.
  - Viewer mutation denial is tested.
  - Raw token reveal is one-time only.
  - Audit redaction is tested.
  - Chat content non-rendering is tested.
- **Validation**:
  - Focused test files.
  - `mix precommit`.

### Task 7.3: Final Diff And Migration Review

- **Location**:
  - Migrations
  - `mix.exs`
  - `mix.lock`
  - Admin contexts/LiveViews/tests
- **Description**: Review admin migrations, dependency changes, tenant scoping, token handling, and UI routes before handoff.
- **Dependencies**: Tasks 7.1, 7.2.
- **Acceptance Criteria**:
  - Migrations are reversible or clearly documented.
  - No raw tokens/secrets appear in diffs except test fixtures with fake values.
  - `mix precommit` passes.
- **Validation**:
  - `git diff --check`
  - `mix precommit`

## Sprint 8: Admin QA Hardening

**Goal**: Close the first browser QA findings without creating a new roadmap phase.

**Demo/Validation**:

- Fresh local asset builds generate admin CSS without relying on an unsupported Tailwind standalone binary.
- Invalid admin login flashes render in the expected top-right toast position.
- Re-running the first-operator task rotates the password without accidentally demoting or enabling/disabling an existing operator.
- The server can be restarted and the admin login can be checked through Playwright.

### Task 8.1: Make Tailwind Builds Reproducible On Local Ubuntu

- **Location**:
  - `assets/package.json`
  - `assets/package-lock.json`
  - `assets/css/app.css`
  - `config/config.exs`
  - `mix.exs`
- **Description**: Use the npm-managed Tailwind CLI path from Phoenix Mix aliases so CSS builds do not depend on the Phoenix standalone Tailwind binary when that binary is unsupported on the local CPU.
- **Acceptance Criteria**:
  - `mix assets.build` succeeds from a clean `priv/static/assets`.
  - daisyUI and theme styles continue to compile.
  - JS bundling remains CommonJS-compatible with Phoenix vendor files.
- **Validation**:
  - `rm -rf priv/static/assets && mix assets.build`

### Task 8.2: Verify Admin Flash Placement

- **Location**:
  - `lib/chatbot_hub_ve_web/components/core_components.ex`
  - `lib/chatbot_hub_ve_web/components/layouts.ex`
- **Description**: Confirm the existing Phoenix/daisyUI flash component renders with compiled CSS and no longer appears as unstyled page text.
- **Acceptance Criteria**:
  - Invalid login error appears as a toast, not as raw text in the lower-left page flow.
  - Flash close control remains keyboard and screen-reader friendly.
- **Validation**:
  - Playwright invalid-login check.

### Task 8.3: Make Operator Updates Safer

- **Location**:
  - `lib/mix/tasks/accounts.create_operator.ex`
  - `test/mix/tasks/accounts_create_operator_test.exs`
- **Description**: Preserve existing operator role/status unless explicitly passed through CLI/env while still allowing password rotation.
- **Acceptance Criteria**:
  - New operator still defaults to `owner` only when no owner exists.
  - Existing operator password rotation does not change role/status by default.
  - Explicit `--role` or `ADMIN_ROLE` still changes role.
  - Auth writes that carry password/session-token hashes are not emitted through Ecto query logs.
- **Validation**:
  - `mix test test/mix/tasks/accounts_create_operator_test.exs`

## Testing Strategy

- Context tests:
  - `Accounts` operator creation/auth/session tokens.
  - `Audit` event creation and metadata redaction.
  - `AdminOperations` summary queries.
- Controller tests:
  - Login/logout/session protection.
- LiveView tests:
  - Authenticated admin access.
  - Unauthenticated redirects.
  - Role-based read/mutate behavior.
  - Tenant list/detail/origins.
  - API key create/revoke/rotate one-time token reveal.
  - Connection settings.
  - Catalog/sync/RAG/job summaries.
- Security regression tests:
  - No raw token/digest rendering after one-time reveal.
  - No chat message content rendering.
  - No cross-tenant data leakage.
  - Audit logs do not store secrets.
- Final gate:
  - `mix format`
  - `mix compile --warnings-as-errors`
  - focused test files while building
  - `mix precommit`

## Potential Risks And Gotchas

- **Token reveal vs project secrecy rules**: The existing backend contract returns raw tokens once. The admin UI must keep this reveal narrowly scoped, avoid flash/session/URL/log/telemetry storage, and add tests proving the raw token disappears after navigation or reload.
- **Integration/admin token browser exposure**: Owner-only creation may still render a raw server-to-server token to an authenticated browser once. Implementation should explicitly reconcile this with `AGENTS.md` wording before coding. If the rule is interpreted strictly, integration/admin token creation should remain CLI/server-side only and the LiveView should create widget tokens only.
- **Runtime e-commerce tokens for sync**: Current connection settings intentionally do not persist raw provider tokens. A `Sync now` control must either accept a one-time runtime token safely or defer real sync triggering until a secret store exists.
- **LiveView assigns can retain sensitive params**: Token and runtime credential forms must avoid storing raw values in socket assigns longer than the current event response.
- **Role model is global first**: Tenant-specific customer admin roles are intentionally deferred.
- **Admin UI can grow too large**: If implementation becomes oversized, split Phase 11 into 11A auth/audit, 11B tenant/token ops, and 11C catalog/RAG ops.
- **Oban args may contain sensitive values**: Job status views must sanitize args and errors, not render raw job payloads.
- **Audit volume can grow**: Add indexes now and keep metadata compact.

## Rollback Plan

- Roll back admin UI routes by removing `/admin` routes and LiveViews.
- Roll back account/audit migrations only before production data depends on them.
- Disable first-operator creation by removing or guarding the Mix task.
- If token UI is unsafe during review, keep API key list/revoke read-only and defer create/rotate reveal to CLI-only.
- If sync trigger handling is unsafe without a secret store, keep sync status screens and defer `Sync now`.

## Open Assumptions

- `accounts_users` are internal hub operators, not tenant accounts.
- Phase 11 includes controlled enqueue actions for known operations, not arbitrary job creation.
- Integration/admin token creation in browser is owner-only unless security review narrows it further.
- Full chat transcript access remains out of scope.
