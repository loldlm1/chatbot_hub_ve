# Plan: Phase 2 Token And Access Boundary

**Generated**: 2026-05-08
**Estimated Complexity**: Medium-High

## Overview

Build the secure token boundary before browser chat, e-commerce integration APIs, admin screens, or LLM workflows depend on credentials. This phase adds the `ApiKeys` context, token digest storage, token creation/verification, revocation/rotation metadata, widget origin validation, fixtures, tests, and environment documentation.

The implementation should stay backend/context-only. No public widget endpoint, server-to-server e-commerce endpoint, admin LiveView, chat session, or catalog sync behavior belongs in this phase.

## Phase 0 Sanity Check

Confirmed before this plan:

- Phase 1 Tenant Foundation is complete.
- `Tenants.Scope` exists and is the trusted tenant identity object.
- `tenant_origins` exists for future browser widget origin allowlisting.
- `direnv exec . mix precommit` passed after Phase 1.
- `inotify-tools` is installed and Phoenix boots without the file watcher warning.
- `main` is clean and currently ahead of `origin/main` by local commits.

## Confirmed Decisions

- Raw token prefixes:
  - `chv_wgt_...` for browser widget tokens.
  - `chv_int_...` for server-to-server integration tokens.
  - `chv_adm_...` for tenant/admin tokens.
- Token types:
  - `widget`
  - `integration`
  - `admin`
- Use HMAC-SHA256 token digests with a high-entropy `TOKEN_DIGEST_SECRET`.
- Store only token digests and safe metadata. Never store raw token values.
- Show raw generated tokens only once by returning them from creation/rotation functions.
- Tokens support optional `expires_at`.
- Rotation creates a new raw token and records replacement metadata. For zero-downtime rollout, create/deploy the replacement before revoking the old token.
- Widget validation requires:
  - active tenant
  - active widget token
  - required widget scope
  - matching active `tenant_origins` entry for the request `Origin`
- Phase 2 stays backend/context-only.

## Assumed Initial Scopes

The previous clarification list included these recommended scopes. Unless changed before implementation, use them:

- `widget:chat`
- `integration:catalog:read`
- `integration:policies:read`
- `integration:live_facts:read`
- `admin:tenant:read`
- `admin:tenant:write`
- `admin:tokens:write`

Keep scopes as strings on token metadata so later phases can add new scopes without schema changes.

## Secret Generation

Operators do not manually create HMAC digests. They generate one high-entropy secret/pepper once, store it in `.envrc` or the production secret manager, and the app computes HMAC-SHA256 digests.

Recommended local command:

```bash
printf 'export TOKEN_DIGEST_SECRET="%s"\n' "$(mix phx.gen.secret)" >> .envrc
direnv allow
```

Alternative command:

```bash
printf 'export TOKEN_DIGEST_SECRET="%s"\n' "$(openssl rand -base64 64)" >> .envrc
direnv allow
```

The implementation should document this in `README.md` and add a commented example to `.envrc.example`.

## Prerequisites

- Phase 1 migrations are applied locally.
- `.envrc` contains database env vars.
- `TOKEN_DIGEST_SECRET` exists in `.envrc` before final validation.
- `mix precommit` passes before implementation starts.
- Migrations generated with `mix ecto.gen.migration`.
- No new dependencies expected.

## Non-Goals

- No browser chat endpoint.
- No e-commerce integration endpoint.
- No admin UI for token management.
- No operator account authentication.
- No session tokens.
- No cart, checkout, order, product mutation, or support handoff behavior.
- No external provider API calls.

## Sprint 1: Runtime Secret Configuration

**Goal:** Make token digesting depend on runtime configuration, not hardcoded secrets.

**Demo/Validation:**

- App config can read `TOKEN_DIGEST_SECRET`.
- Tests can use a deterministic test secret.
- Missing secret fails clearly in non-test runtime paths.

### Task 1.1: Add Token Digest Runtime Config

- **Location:** `config/runtime.exs`, `config/test.exs`
- **Description:** Add runtime configuration for token digest secret.
- **Dependencies:** None.
- **Acceptance Criteria:**
  - Runtime config reads `TOKEN_DIGEST_SECRET`.
  - Production raises a clear error if the secret is missing.
  - Test config provides a deterministic test-only secret or uses test env safely.
  - The secret is not logged or rendered.
- **Validation:**
  - `direnv exec . mix compile --warnings-as-errors`
  - `MIX_ENV=test mix compile --warnings-as-errors`

### Task 1.2: Document Token Digest Secret Setup

- **Location:** `README.md`, `.envrc.example`
- **Description:** Document how to generate and configure `TOKEN_DIGEST_SECRET`.
- **Dependencies:** Task 1.1.
- **Acceptance Criteria:**
  - README includes the recommended one-liner:
    `printf 'export TOKEN_DIGEST_SECRET="%s"\n' "$(mix phx.gen.secret)" >> .envrc`
  - README clarifies the secret is a digest pepper, not a token.
  - `.envrc.example` includes a commented `TOKEN_DIGEST_SECRET` example.
  - Docs do not include real secrets.
- **Validation:**
  - Documentation review.

## Sprint 2: ApiKeys Schema And Migration

**Goal:** Store tenant-scoped token digests and safe metadata.

**Demo/Validation:**

- `api_keys` table exists.
- Each API key belongs to a tenant.
- Raw token values are impossible to persist through the schema.
- Constraints enforce valid token type and status.

### Task 2.1: Generate ApiKeys Migration

- **Location:** `priv/repo/migrations/*_create_api_keys.exs`
- **Description:** Generate a migration for tenant-owned API keys.
- **Dependencies:** Sprint 1.
- **Acceptance Criteria:**
  - Table includes `tenant_id`, `name`, `token_type`, `token_prefix`, `token_digest`, `scopes`, `status`, `expires_at`, `last_used_at`, `revoked_at`, `rotated_at`, `replaced_by_id`, `metadata`, and timestamps.
  - `tenant_id` references `tenants`.
  - `token_digest` is non-null and unique.
  - `token_prefix` stores a safe short identifier, not the full token.
  - `scopes` uses `{:array, :string}` or equivalent.
  - `metadata` uses `jsonb`/Ecto `:map` and defaults to `{}`.
  - Check constraints cover `token_type IN ('widget', 'integration', 'admin')`.
  - Check constraints cover `status IN ('active', 'revoked')`.
  - Indexes support tenant listing, digest lookup, type/status filtering, and replacement lookup.
- **Validation:**
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix ecto.rollback --step 1`
  - `direnv exec . mix ecto.migrate`

### Task 2.2: Add ApiKey Schema

- **Location:** `lib/chatbot_hub_ve/api_keys/api_key.ex`
- **Description:** Add persisted schema and changesets for token metadata.
- **Dependencies:** Task 2.1.
- **Acceptance Criteria:**
  - Schema has no `raw_token` field.
  - Changeset casts safe metadata only.
  - `tenant_id`, `token_digest`, and token type are set by context/system functions, not user attrs.
  - Validates name, type, status, scopes, and optional expiration.
  - Includes unique, foreign-key, and check constraints.
- **Validation:**
  - `direnv exec . mix compile --warnings-as-errors`
  - Focused tests in Sprint 4.

## Sprint 3: Token Crypto And Generation

**Goal:** Generate raw tokens once and persist only HMAC-SHA256 digests.

**Demo/Validation:**

- Token creation returns a raw token once plus persisted metadata.
- Database rows contain digests only.
- Wrong token type/prefix is rejected early.

### Task 3.1: Add Token Crypto Module

- **Location:** `lib/chatbot_hub_ve/api_keys/token_crypto.ex`
- **Description:** Add internal functions for raw token generation, prefix parsing, HMAC digesting, and constant-time digest comparison.
- **Dependencies:** Sprint 1.
- **Acceptance Criteria:**
  - Generates high-entropy tokens with the confirmed prefixes.
  - Computes HMAC-SHA256 digest using `TOKEN_DIGEST_SECRET`.
  - Encodes/stores digest consistently as fixed-length binary or safe encoded string.
  - Uses `Plug.Crypto.secure_compare/2` for equal-length digest comparison.
  - Does not log or inspect raw tokens.
  - Unit tests cover token type prefixes, invalid prefixes, digest determinism, and failed comparisons.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 3.2: Add ApiKeys Context Creation Functions

- **Location:** `lib/chatbot_hub_ve/api_keys.ex`
- **Description:** Add context functions for creating tenant-scoped keys.
- **Dependencies:** Task 2.2, Task 3.1.
- **Acceptance Criteria:**
  - Public functions include `create_key/3` or equivalent accepting `%Tenants.Scope{}`, token type, and safe attrs.
  - Creation returns a result like `{:ok, %{api_key: api_key, raw_token: raw_token}}`.
  - Raw token appears only in the return value.
  - `token_digest` and `tenant_id` are set internally.
  - Widget, integration, and admin default scopes can be validated by type.
  - Caller cannot create token metadata for a different tenant by passing `tenant_id`.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

## Sprint 4: Token Verification And Authorization

**Goal:** Authenticate raw tokens into trusted tenant scopes and enforce type/scope/origin rules.

**Demo/Validation:**

- Raw token validation returns the key metadata and tenant scope.
- Revoked, expired, wrong-type, wrong-scope, disabled-tenant, and wrong-origin tokens fail.

### Task 4.1: Add Generic Token Verification

- **Location:** `lib/chatbot_hub_ve/api_keys.ex`
- **Description:** Add a verification function for integration/admin-style server-side checks.
- **Dependencies:** Sprint 3.
- **Acceptance Criteria:**
  - Function accepts raw token, expected token type, and required scopes.
  - Computes digest and looks up token by digest.
  - Uses constant-time comparison before accepting a match.
  - Verifies token is active and unexpired.
  - Verifies tenant scope exists and is active.
  - Verifies required scopes are included.
  - Updates `last_used_at` without exposing raw token.
  - Returns controlled error atoms such as `:invalid_token`, `:wrong_type`, `:expired`, `:revoked`, `:insufficient_scope`, `:tenant_inactive`.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 4.2: Add Widget Token Verification With Origin

- **Location:** `lib/chatbot_hub_ve/api_keys.ex`
- **Description:** Add widget-specific verification using tenant public ID and browser `Origin`.
- **Dependencies:** Task 4.1, Phase 1 `Tenants.origin_allowed?/2`.
- **Acceptance Criteria:**
  - Function accepts `tenant_public_id`, raw widget token, request origin, and required scopes.
  - Requires token type `widget`.
  - Requires active tenant scope.
  - Requires matching active `tenant_origins` entry.
  - Missing, malformed, or unapproved origin fails.
  - Integration/admin tokens cannot authenticate as widget tokens.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

## Sprint 5: Revocation And Rotation

**Goal:** Support safe token lifecycle management without mutating raw token values.

**Demo/Validation:**

- Tokens can be revoked.
- Rotation creates a replacement token and records lineage.
- Old tokens fail after revocation.

### Task 5.1: Add Revocation

- **Location:** `lib/chatbot_hub_ve/api_keys.ex`
- **Description:** Add scoped revocation functions.
- **Dependencies:** Sprint 4.
- **Acceptance Criteria:**
  - Function accepts `%Tenants.Scope{}` and key ID.
  - Only revokes keys belonging to the scope tenant.
  - Sets `status: "revoked"` and `revoked_at`.
  - Revoked tokens fail verification.
  - Revoking another tenant's key returns controlled not-found/error result.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 5.2: Add Rotation

- **Location:** `lib/chatbot_hub_ve/api_keys.ex`
- **Description:** Add token replacement flow.
- **Dependencies:** Task 5.1.
- **Acceptance Criteria:**
  - Rotation creates a new active key with the same tenant, type, and scopes unless overridden safely.
  - Rotation returns the new raw token once.
  - Old key records `rotated_at` and `replaced_by_id`.
  - Old token can be revoked immediately by the rotation function, or through an explicit follow-up revocation path for staged rollout.
  - Tests document whichever behavior is implemented.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

## Sprint 6: Fixtures, Documentation, And Final Verification

**Goal:** Make tokens easy to test in later phases and keep security docs aligned.

**Demo/Validation:**

- Future tests can create tenant-scoped keys through fixtures.
- Docs explain token prefixes, digest secret setup, and raw-token-once behavior.
- `mix precommit` passes.

### Task 6.1: Add ApiKey Fixtures

- **Location:** `test/support/fixtures/api_keys_fixtures.ex`, `test/support/data_case.ex`
- **Description:** Add test helpers for tenant-scoped token creation and verification setup.
- **Dependencies:** Sprints 1-5.
- **Acceptance Criteria:**
  - Fixtures create keys through `ChatbotHubVe.ApiKeys`.
  - Fixtures return raw token only when the test needs it.
  - Fixtures can create widget/integration/admin keys with safe defaults.
  - Fixtures do not bypass digest creation.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 6.2: Add ApiKeys Tests

- **Location:** `test/chatbot_hub_ve/api_keys_test.exs`
- **Description:** Cover creation, digest storage, verification, revocation, rotation, tenant isolation, and widget origin validation.
- **Dependencies:** Sprints 1-5.
- **Acceptance Criteria:**
  - Tests prove raw token is not persisted.
  - Tests cover token type mismatch.
  - Tests cover scope mismatch.
  - Tests cover expired token.
  - Tests cover revoked token.
  - Tests cover disabled tenant.
  - Tests cover widget origin allowed/denied/missing.
  - Tests cover cross-tenant revocation/listing isolation.
  - Tests cover rotation behavior and replacement metadata.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 6.3: Update Documentation

- **Location:** `README.md`, `.envrc.example`, `docs/security.md`, `docs/architecture.md`
- **Description:** Document token setup and lifecycle rules.
- **Dependencies:** Sprints 1-5.
- **Acceptance Criteria:**
  - README includes `TOKEN_DIGEST_SECRET` generation command.
  - `.envrc.example` includes commented `TOKEN_DIGEST_SECRET`.
  - Security docs explain token digest storage, raw-token-once behavior, constant-time comparison, and origin validation.
  - Architecture docs name `ApiKeys` as the credential boundary.
- **Validation:**
  - Documentation review.

### Task 6.4: Run Final Verification

- **Location:** Project root.
- **Description:** Run the full validation ladder.
- **Dependencies:** All previous tasks.
- **Acceptance Criteria:**
  - Focused `ApiKeys` tests pass.
  - Tenant tests still pass.
  - Migrations migrate/rollback/migrate cleanly.
  - Formatting passes.
  - Compilation with warnings as errors passes.
  - Full test suite passes.
  - `mix precommit` passes through `direnv exec .`.
  - Fresh `mix phx.server` boot has no inotify warning.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/api_keys_test.exs`
  - `direnv exec . mix test test/chatbot_hub_ve/tenants_test.exs`
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix ecto.rollback --step 1`
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix compile --warnings-as-errors`
  - `direnv exec . mix format --check-formatted`
  - `direnv exec . mix precommit`

## Testing Strategy

- Use context/data tests only for this phase.
- Use `ChatbotHubVe.DataCase` and SQL sandbox.
- Keep tests centered on externally visible behavior:
  - raw token returned once
  - digest-only storage
  - type prefix validation
  - HMAC digest determinism
  - constant-time digest comparison path
  - tenant scope resolution
  - scope enforcement
  - origin enforcement for widget tokens
  - expiration/revocation/rotation
  - cross-tenant isolation
- Do not test private implementation details unless needed for security behavior.

## Potential Risks And Gotchas

- **Digest secret missing:** Production must fail clearly if `TOKEN_DIGEST_SECRET` is absent. Tests should have a safe deterministic test secret.
- **Confusing token vs secret:** `TOKEN_DIGEST_SECRET` is not an API token. It is the HMAC pepper used to digest raw tokens.
- **Raw token leakage:** Avoid logging/inspecting raw token results in tests, errors, telemetry, or docs.
- **Prefix trust:** Prefixes are ergonomics only. Authorization must rely on digest lookup, type, scope, tenant, status, and expiration checks.
- **Rotation disruption:** Immediate revocation of an old widget token will break storefront clients still using it. For zero-downtime rollout, create/deploy a replacement before revoking the old token.
- **Scope creep:** Do not add HTTP endpoints or admin UI in this phase. Keep credential semantics stable first.
- **Digest lookup timing:** Database lookup by digest is necessary, but accepted matches should still use constant-time comparison before authorization succeeds.
- **Origin semantics:** `tenant_origins` validates browser `Origin` headers only. It does not authenticate server-to-server integration clients.

## Open Questions Before Implementation

No blocking questions remain if the assumed initial scopes are accepted. Revisit before coding only if scope names, rotation behavior, or token lifetime defaults should change.

## Rollback Plan

- Roll back the `api_keys` migration if Phase 2 needs to be reverted before later phases depend on it.
- Remove `ChatbotHubVe.ApiKeys`, token crypto modules, fixtures, tests, and docs in the same rollback branch.
- Remove `TOKEN_DIGEST_SECRET` documentation only after code no longer reads it.
- If tokens have been issued outside development, treat digest format, prefixes, and scopes as compatibility concerns and create a migration/deprecation plan instead of deleting them directly.
