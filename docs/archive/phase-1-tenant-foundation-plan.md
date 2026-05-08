# Plan: Phase 1 Tenant Foundation

**Generated**: 2026-05-08
**Estimated Complexity**: Medium

## Overview

Build the tenant foundation before adding tokens, chat, catalog sync, LLM calls, or admin screens. This phase creates the durable tenant model, tenant-owned origin records, and a scope pattern that future contexts must accept instead of trusting raw tenant IDs from params.

The implementation should stay backend-only. No admin UI, widget API, token system, catalog model, chat session, or e-commerce adapter belongs in this phase.

## Phase 0 Sanity Check

Confirmed before this plan:

- `direnv` is installed.
- `.envrc` exists and is allowed.
- `direnv exec . mix precommit` passed.
- `GET /up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- `GET /api/v1/status` returned `{"status":"ok","app":"chatbot_hub_ve","api_version":"v1","first_vertical":"ecommerce"}`.
- Port `4000` was confirmed working with the existing Phoenix process, then that process was stopped so the next implementation run can boot fresh code.

## Confirmed Decisions

- Use internal integer IDs for database relations and a separate public identifier for browser/API references.
- Generate tenant public IDs as URL-safe strings with the `ten_` prefix, such as `ten_abc123`. The implementation should still use enough randomness to avoid collisions.
- Store tenant status and tier as strings in the database, validated by changesets.
- Initial statuses: `active`, `disabled`, `suspended`.
- Initial tiers: `starter`, `growth`, `enterprise`.
- Store non-sensitive tenant settings in a `jsonb`/Ecto `:map` field.
- Store allowed browser origins in a separate `tenant_origins` table, not inside a single array field, so origin management can be tenant-scoped and indexed from the beginning.

## Tenant Origins Clarification

`tenant_origins` represents the storefront/browser origins that are allowed to use a tenant's future widget chat API. Examples:

- `https://store.example.com`
- `https://www.store.example.com`
- `http://localhost:5173` for local storefront development, if explicitly allowed

It is not the full tenant authentication system and it does not authenticate server-to-server e-commerce clients by itself.

Future browser chat requests should require both:

- a browser-safe widget token
- a matching request `Origin` stored in `tenant_origins`

Future server-to-server integration clients should use integration/admin tokens and token digest lookup. Those clients should not rely on `tenant_origins` for authentication.

## Prerequisites

- Local database credentials loaded through `.envrc`.
- `mix precommit` passing before implementation starts.
- Migrations generated with `mix ecto.gen.migration`.
- No new dependencies expected.

## Non-Goals

- No operator accounts or admin authentication.
- No browser widget token implementation.
- No integration/admin token implementation.
- No chat sessions or messages.
- No catalog/e-commerce integration schema.
- No LiveView/admin UI.
- No production tenant onboarding flow.

## Sprint 1: Tenant Schema And Context

**Goal:** Create the core tenant record and safe context APIs.

**Demo/Validation:**

- A tenant can be created, fetched by internal ID, fetched by public ID, updated, disabled, and listed through `ChatbotHubVe.Tenants`.
- Invalid status, invalid tier, missing name, or duplicate public ID fails safely.
- `mix test test/chatbot_hub_ve/tenants_test.exs` passes.

### Task 1.1: Generate Tenant Migration

- **Location:** `priv/repo/migrations/*_create_tenants.exs`
- **Description:** Generate a migration for the `tenants` table.
- **Dependencies:** None.
- **Acceptance Criteria:**
  - Table includes `name`, `public_id`, `status`, `tier`, `settings`, timestamps.
  - `public_id` is non-null and unique.
  - `status` is non-null with a safe default such as `active`.
  - `tier` is non-null with a safe default such as `starter`.
  - `settings` defaults to an empty map.
  - Migration includes indexes needed by context lookups.
- **Validation:**
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`

### Task 1.2: Add Tenant Schema

- **Location:** `lib/chatbot_hub_ve/tenants/tenant.ex`
- **Description:** Add the `ChatbotHubVe.Tenants.Tenant` schema and changeset.
- **Dependencies:** Task 1.1.
- **Acceptance Criteria:**
  - Schema uses Ecto `field :name, :string`, `field :public_id, :string`, `field :status, :string`, `field :tier, :string`, and `field :settings, :map`.
  - Changeset casts only externally editable fields.
  - `public_id` is generated programmatically and is not accepted from normal user params unless a deliberate internal changeset path is created.
  - Changeset validates required fields and inclusion for status/tier.
  - Changeset includes `unique_constraint(:public_id)`.
- **Validation:**
  - `mix compile --warnings-as-errors`
  - Focused schema/context tests in Task 1.4.

### Task 1.3: Add Tenants Context

- **Location:** `lib/chatbot_hub_ve/tenants.ex`
- **Description:** Add context functions for tenant lifecycle operations.
- **Dependencies:** Task 1.2.
- **Acceptance Criteria:**
  - Public functions include `list_tenants/1`, `get_tenant!/1`, `get_tenant_by_public_id/1`, `create_tenant/1`, `update_tenant/2`, `disable_tenant/1`, and `change_tenant/2`.
  - Public ID generation happens inside the context or schema, not in controllers/tests.
  - Disabling a tenant changes status rather than deleting the row.
  - Context does not expose unvalidated direct writes for sensitive/system fields.
- **Validation:**
  - `mix compile --warnings-as-errors`
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 1.4: Add Tenant Context Tests

- **Location:** `test/chatbot_hub_ve/tenants_test.exs`
- **Description:** Cover the core tenant lifecycle and constraints.
- **Dependencies:** Task 1.3.
- **Acceptance Criteria:**
  - Tests cover create, update, disable, list, fetch by ID, fetch by public ID.
  - Tests cover invalid status, invalid tier, missing required fields, and duplicate public ID constraint.
  - Tests assert raw user attrs cannot override protected generated fields in normal creation.
  - Tests use `ChatbotHubVe.DataCase`.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

## Sprint 2: Tenant Scope Pattern

**Goal:** Establish the scope object future contexts will use for tenant isolation.

**Demo/Validation:**

- Code can build a tenant scope from a tenant record or public ID.
- Disabled/suspended tenants can be rejected before later contexts use them.
- Future contexts have one obvious pattern to accept tenant identity.

### Task 2.1: Add Tenant Scope Struct

- **Location:** `lib/chatbot_hub_ve/tenants/scope.ex`
- **Description:** Add a small struct that represents trusted tenant identity inside the application.
- **Dependencies:** Sprint 1.
- **Acceptance Criteria:**
  - Struct includes `tenant_id`, `tenant_public_id`, `status`, and `tier`.
  - Scope is built from trusted tenant records, not directly from raw params.
  - Scope module exposes small helpers such as `active?/1` or equivalent predicate.
- **Validation:**
  - `mix compile --warnings-as-errors`
  - Scope tests in Task 2.3.

### Task 2.2: Add Scope Functions To Tenants Context

- **Location:** `lib/chatbot_hub_ve/tenants.ex`
- **Description:** Add APIs for creating and validating scopes.
- **Dependencies:** Task 2.1.
- **Acceptance Criteria:**
  - Functions include `scope_for_tenant/1`, `fetch_scope_by_public_id/1`, and `ensure_active_scope/1` or equivalent.
  - Fetching a scope by unknown public ID returns a controlled error tuple.
  - Disabled/suspended tenants are not treated as active scopes.
  - Function names make it clear that scopes are trusted application objects.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 2.3: Add Scope Tests

- **Location:** `test/chatbot_hub_ve/tenants_test.exs`
- **Description:** Prove scope creation and active/disabled handling.
- **Dependencies:** Task 2.2.
- **Acceptance Criteria:**
  - Active tenant creates an active scope.
  - Disabled/suspended tenant scope is rejected by active-scope validation.
  - Unknown public ID returns a controlled not-found result.
  - Tests do not depend on controllers or LiveViews.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

## Sprint 3: Tenant Origins

**Goal:** Add tenant-owned origin records for future widget origin validation.

**Demo/Validation:**

- Each tenant can have allowed browser origins.
- Origin queries are scoped through `Tenants.Scope`.
- Malicious attrs cannot assign an origin to a different tenant.

### Task 3.1: Generate Tenant Origins Migration

- **Location:** `priv/repo/migrations/*_create_tenant_origins.exs`
- **Description:** Generate a migration for tenant-owned browser origins.
- **Dependencies:** Sprint 1.
- **Acceptance Criteria:**
  - Table includes `tenant_id`, `origin`, `status`, timestamps.
  - `tenant_id` has a foreign key to `tenants`.
  - Unique index exists on `[:tenant_id, :origin]`.
  - Query index exists on `tenant_id`.
  - `status` defaults to `active`.
- **Validation:**
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`

### Task 3.2: Add Tenant Origin Schema

- **Location:** `lib/chatbot_hub_ve/tenants/tenant_origin.ex`
- **Description:** Add schema and changeset for allowed origins.
- **Dependencies:** Task 3.1.
- **Acceptance Criteria:**
  - Schema belongs to `ChatbotHubVe.Tenants.Tenant`.
  - Changeset casts `origin` and `status`, but not `tenant_id`.
  - Origin validation accepts expected browser origins such as `https://store.example.com` and rejects values with paths or missing scheme.
  - Changeset includes unique and foreign-key constraints.
- **Validation:**
  - `mix compile --warnings-as-errors`
  - Origin tests in Task 3.4.

### Task 3.3: Add Tenant Origin Context APIs

- **Location:** `lib/chatbot_hub_ve/tenants.ex`
- **Description:** Add scoped origin management functions.
- **Dependencies:** Task 3.2.
- **Acceptance Criteria:**
  - Functions include `list_origins/1`, `add_origin/2`, `disable_origin/2`, and `origin_allowed?/2` or equivalent.
  - Functions accept `%ChatbotHubVe.Tenants.Scope{}` rather than raw tenant IDs.
  - `tenant_id` is set from the trusted scope and is never cast from user attrs.
  - Listing origins for one tenant never returns another tenant's origins.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 3.4: Add Tenant Origin Isolation Tests

- **Location:** `test/chatbot_hub_ve/tenants_test.exs`
- **Description:** Prove tenant-owned origin data is isolated by context APIs.
- **Dependencies:** Task 3.3.
- **Acceptance Criteria:**
  - Tests create two tenants and origins for both.
  - `list_origins(scope_a)` returns only tenant A origins.
  - `origin_allowed?(scope_a, tenant_b_origin)` returns false.
  - Passing a malicious `tenant_id` in attrs does not attach the origin to another tenant.
  - Duplicate origin for the same tenant returns a changeset error.
  - Same origin for different tenants is allowed unless product rules later forbid it.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

## Sprint 4: Fixtures, Documentation, And Full Verification

**Goal:** Make the tenant foundation easy to reuse in future phases.

**Demo/Validation:**

- Future tests can create tenants and scopes through fixture helpers.
- Docs explain the tenant scoping pattern.
- `mix precommit` passes.

### Task 4.1: Add Tenant Fixtures

- **Location:** `test/support/fixtures/tenants_fixtures.ex`
- **Description:** Add small helpers for valid tenant, scope, and origin setup in tests.
- **Dependencies:** Sprints 1-3.
- **Acceptance Criteria:**
  - Helpers create valid tenants through `ChatbotHubVe.Tenants`.
  - Helpers do not bypass public context APIs unless a test specifically needs to assert constraints.
  - Helpers support overriding safe attrs without exposing protected fields by default.
  - `test/support` compiles in test because it is already included by `mix.exs`.
- **Validation:**
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 4.2: Document Tenant Scope Convention

- **Location:** `docs/security.md` and/or `docs/architecture.md`
- **Description:** Add a short note that future private contexts must accept trusted tenant scopes and must not trust raw tenant IDs from params.
- **Dependencies:** Sprints 1-3.
- **Acceptance Criteria:**
  - Docs name the scope module and expected usage.
  - Docs explain that browser/API tenant identity must be resolved before calling private context functions.
  - Docs remain concise and do not duplicate full implementation details.
- **Validation:**
  - Documentation review.

### Task 4.3: Run Final Verification

- **Location:** Project root.
- **Description:** Run the full validation ladder.
- **Dependencies:** All previous tasks.
- **Acceptance Criteria:**
  - Focused tenant tests pass.
  - Formatting passes.
  - Compilation with warnings as errors passes.
  - Full test suite passes.
  - `mix precommit` passes through `direnv exec .` if local env is active.
- **Validation:**
  - `direnv exec . mix test test/chatbot_hub_ve/tenants_test.exs`
  - `direnv exec . mix compile --warnings-as-errors`
  - `direnv exec . mix format --check-formatted`
  - `direnv exec . mix precommit`

## Testing Strategy

- Use context/data tests for this phase; no controller or LiveView tests are needed yet.
- Use `ChatbotHubVe.DataCase` and SQL sandbox.
- Keep tests behavior-focused:
  - tenant lifecycle
  - public ID lookup
  - status/tier validation
  - protected field handling
  - tenant scope construction
  - scoped origin listing
  - cross-tenant origin isolation
  - unique and foreign key constraints
- Prefer focused test runs while implementing, then run `mix precommit`.

## Potential Risks And Gotchas

- **Public ID format drift:** Later APIs will expose `tenant_public_id`; use the confirmed `ten_...` format now and avoid changing it after external clients exist.
- **Over-trusting params:** Do not accept `tenant_id` or `public_id` from normal user attrs when creating tenant-owned records.
- **Status semantics:** `suspended` and `disabled` may diverge later for billing/support reasons; for now both should fail active-scope validation.
- **Origin normalization:** Browser `Origin` headers are exact scheme/host/port values. Store canonical origins without paths to avoid permissive matching later.
- **Settings secrecy:** Tenant `settings` must not become a place for provider credentials or tokens. Those belong in later secure/digested/encrypted contexts.
- **Migration rollback:** Split tenants and origins into separate migrations so rollback and review stay simple.

## Open Questions Before Implementation

No blocking questions remain for Phase 1. Revisit only if the public ID format, tier names, or browser-origin model changes before coding starts.

## Rollback Plan

- Roll back `tenant_origins` migration first if Sprint 3 needs to be reverted.
- Roll back `tenants` migration only if no later tables depend on it.
- Remove `ChatbotHubVe.Tenants`, tenant schemas, fixtures, and tests in the same rollback branch.
- If public ID format changes before production, migrate test/dev data by regenerating IDs; after production exposure, treat it as an API compatibility change.
