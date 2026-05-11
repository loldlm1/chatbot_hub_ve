# Plan: Phase 15 Encrypted E-Commerce Credentials And Connection Onboarding

**Generated**: 2026-05-11
**Estimated Complexity**: High
**Status**: Completed

## Overview

Phase 15 replaces the current env-var-only e-commerce bearer credential workflow with a safer operator UX:

- The e-commerce system, starting with Spree Store VE, creates and owns the read-only integration token.
- The hub operator pastes that token once while creating or rotating an e-commerce connection.
- The hub stores the raw token encrypted at rest and never renders it again.
- Catalog sync and live-facts calls resolve the token server-side without putting it in Oban args, LiveView assigns, rendered HTML, logs, telemetry, or audit metadata.

This phase keeps the core tenant record independent from e-commerce. A tenant can exist without a store connection, but an active e-commerce connection should require either an encrypted credential or an explicitly allowed runtime env var fallback for external e-commerce integrations that cannot yet create or manage source-owned tokens through their own admin.

Tenant hard deletion is intentionally out of scope. The safe admin behavior is disable/archive tenant, revoke tokens, disable origins, and stop jobs. Hard deletion needs a separate retention/data-deletion plan because it touches audit events, chat sessions, catalog products, RAG chunks, API keys, usage records, and Oban jobs.

## Current Context

- Phase 14 is complete and the staging hub is healthy at `http://82.39.186.26:34160`.
- `docs/archive/phase-14-staging-deployment-and-cross-app-qa-plan.md` holds the archived Phase 14 plan.
- Existing connection settings live in `ecommerce_connection_settings`.
- Current connection settings store safe metadata and `settings.runtime_env_var`; raw outbound bearer tokens live in `.env.staging` or deployment secrets.
- `cloak_ecto` is already present in `mix.exs`, but no project vault is configured yet.
- `ChatbotHubVe.Ecommerce.ConnectionSetting` already redacts `settings` and `metadata` in `Inspect`.
- Admin connection UI currently asks for `Runtime token env var`.
- Product sync currently resolves the token through `System.get_env(settings["runtime_env_var"])`.

## Clarified Decisions

- Source of truth for e-commerce integration tokens: the e-commerce platform, starting with Spree Store VE.
- The updated hub contract is the initial source of truth for the onboarding process. After this phase, the Spree Rails project and other e-commerce projects can implement their matching token-admin and backend integration work from `docs/ecommerce-integration-contract.md`.
- Hub tenant creation should not require a store token.
- Active e-commerce connection creation should require an encrypted credential for providers that support source-owned admin tokens.
- Runtime env var fallback is allowed only as an explicit compatibility path for external e-commerce integrations that do not yet create/manage integration tokens through their own admin.
- Hub operators should not be able to view a stored credential after save.
- Hub operators should be able to replace/rotate a credential.
- Tenant hard-delete should not be implemented in this phase.
- Connection disable should remain the safe hub-side stop switch; Spree-side token revocation remains a source-system action.

## Prerequisites

- Staging deploy remains healthy.
- A new staging encryption key can be added to `.env.staging` and Kamal secrets.
- Future production will use a separate production encryption key; staging keys must not be promoted.
- Spree Store VE token-admin implementation is a follow-up integration task after this hub phase. Phase 15 updates the hub contract and hub storage/UX so the Spree plan can be generated from that contract.

Generate a 256-bit Base64 encryption key for Cloak-style AES-GCM configuration:

```bash
mix run -e 'IO.puts(32 |> :crypto.strong_rand_bytes() |> Base.encode64())'
```

Recommended generalized env var name for this project:

```bash
export CHATBOT_HUB_CREDENTIALS_KEY=base64-encoded-32-byte-key
```

## Sprint 1: Credential Storage Design

**Goal**: Add an encrypted credential foundation without changing sync behavior yet.

**Demo/Validation**:

- The app can boot locally/test with a deterministic test key.
- Staging config validates with `CHATBOT_HUB_CREDENTIALS_KEY`.
- Existing env-var connection settings still load.

### Task 1.1: Add Encryption Vault Modules

- **Location**:
  - `lib/chatbot_hub_ve/vault.ex`
  - `lib/chatbot_hub_ve/encrypted/binary.ex`
  - `config/runtime.exs`
  - `config/test.exs`
  - `lib/chatbot_hub_ve/application.ex`
- **Description**: Configure a project vault backed by `cloak_ecto` and a runtime Base64 key.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Runtime key is read from `CHATBOT_HUB_CREDENTIALS_KEY`.
  - Test config has a stable test key that is not used in staging/production.
  - Missing encryption key fails clearly only in environments where encrypted credentials are enabled.
  - Vault starts before schemas with encrypted fields are used.
- **Validation**:
  - `mix compile --warnings-as-errors`
  - Focused vault/encrypted type test.

### Task 1.2: Add Encrypted Credential Columns

- **Location**:
  - `priv/repo/migrations/*_add_encrypted_credentials_to_ecommerce_connection_settings.exs`
  - `lib/chatbot_hub_ve/ecommerce/connection_setting.ex`
- **Description**: Add encrypted credential storage and safe credential metadata to connection settings.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Add nullable `encrypted_credential` binary column for encrypted bearer token.
  - Add safe metadata such as `credential_status`, `credential_last_rotated_at`, and `credential_source`.
  - Do not store raw token, raw token fragments, or decryptable values in `settings` or `metadata`.
  - Existing rows remain valid and can continue using `settings.runtime_env_var` during migration.
  - `Inspect` redacts encrypted credential fields.
- **Validation**:
  - Migration review for locks/defaults.
  - `mix test test/chatbot_hub_ve/ecommerce_connection_settings_test.exs`.

### Task 1.3: Add Credential Changesets

- **Location**:
  - `lib/chatbot_hub_ve/ecommerce/connection_setting.ex`
  - `test/chatbot_hub_ve/ecommerce_connection_settings_test.exs`
- **Description**: Add create/update/rotate changesets that accept a virtual raw bearer token and persist only encrypted data.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Virtual field accepts `raw_credential` or `bearer_token`.
  - Active connection creation requires either encrypted credential or explicit external-provider env fallback.
  - Updating connection metadata does not erase existing encrypted credential.
  - Credential replacement updates `credential_last_rotated_at`.
  - Raw credential is never returned in schema structs after reload.
- **Validation**:
  - Unit tests for create, update without token, rotate token, missing token, invalid token length, and inspect redaction.

## Sprint 2: Credential Resolver And Sync Integration

**Goal**: Route all server-to-server e-commerce calls through a single safe credential resolver.

**Demo/Validation**:

- Catalog sync can use an encrypted credential.
- Explicit external-provider env fallback still works for integrations that cannot yet manage source-owned tokens through admin.
- Oban jobs contain only tenant and connection IDs.

### Task 2.1: Add Credential Resolver

- **Location**:
  - `lib/chatbot_hub_ve/ecommerce/credentials.ex`
  - `test/chatbot_hub_ve/ecommerce/credentials_test.exs`
- **Description**: Centralize token resolution for e-commerce connection settings.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `resolve(scope, setting)` checks tenant ownership.
  - Encrypted credential is preferred when present.
  - `settings.runtime_env_var` is supported as an explicit external-provider fallback.
  - Disabled/error connections do not resolve credentials.
  - Returned errors are typed and safe, for example `:missing_credential`, `:connection_inactive`, `:not_found`.
  - No logs or inspect output contain raw credentials.
- **Validation**:
  - Resolver tests for encrypted, external env fallback, missing, disabled, and cross-tenant cases.

### Task 2.2: Update Catalog Sync Worker

- **Location**:
  - `lib/chatbot_hub_ve/catalog/workers/product_sync_worker.ex`
  - `test/chatbot_hub_ve/catalog/workers/product_sync_worker_test.exs`
- **Description**: Replace direct `System.get_env/1` lookup with the credential resolver.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Oban args remain `tenant_id` and `connection_setting_id` only.
  - Encrypted credentials work for sync.
  - External-provider env fallback still works with a safe path.
  - Missing credentials cancel with a safe error.
- **Validation**:
  - Worker tests.
  - No raw token in failed job args or errors.

### Task 2.3: Update Live Facts And Tool Paths

- **Location**:
  - `lib/chatbot_hub_ve/rag/live_facts.ex`
  - `lib/chatbot_hub_ve/llm/tool_executor.ex`
  - relevant tests under `test/chatbot_hub_ve/rag/` and `test/chatbot_hub_ve/llm/`
- **Description**: Make read-only live facts use the same credential resolver when a connection setting is available.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Live facts never require browser-provided credentials.
  - Tool execution cannot access another tenant's credential.
  - Missing credential produces a safe degraded result.
- **Validation**:
  - Focused RAG/tool tests.

## Sprint 3: Admin Connection Onboarding UX

**Goal**: Let operators create and rotate e-commerce credentials in the hub without exposing them afterward.

**Demo/Validation**:

- Operator can paste a Spree-created token while creating a connection.
- UI shows stored/needs credential state.
- Operator can rotate token.
- Viewer cannot mutate.

### Task 3.1: Update Connection Create Form

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/connections_sync_live_test.exs`
  - new or existing LiveView tests for connections
- **Description**: Replace the primary `Runtime token env var` UX with a `Bearer token` secret input and clear copy explaining the token comes from Spree/e-commerce admin.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Create form accepts raw bearer token through a password input.
  - Raw token is not assigned back into the socket after submit.
  - Successful create shows generic "Credential stored" state, not the token.
  - Active connection creation without encrypted credential is rejected unless external-provider env fallback is explicitly chosen.
  - Viewer role cannot create.
- **Validation**:
  - LiveView tests for create success, missing credential, viewer denial, and no raw token in rendered HTML.

### Task 3.2: Add Credential Rotation Action

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `lib/chatbot_hub_ve/ecommerce.ex`
  - LiveView/context tests
- **Description**: Add a safe rotate/replace credential flow for existing connections.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Existing credential cannot be viewed.
  - Operator can replace credential with a new pasted token.
  - Rotation records `credential_last_rotated_at`.
  - Rotation creates non-sensitive audit metadata.
  - Connection update without a new token preserves current credential.
- **Validation**:
  - Context tests.
  - LiveView tests for rotation and redaction.

### Task 3.3: Support External Env Fallback Intentionally

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `docs/deployment/staging-runbook.md`
  - `.env.staging.example`
- **Description**: Keep env fallback as an advanced compatibility option for external e-commerce systems that cannot yet create or manage integration tokens through their own admin.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - New normal path is encrypted credential storage.
  - Existing `SPREE_STORE_TOKEN` connections keep working until replaced.
  - Docs say env fallback is for external/provider compatibility and not the preferred long-term UX for Spree Store VE.
  - No duplicate/confusing required fields in the form.
- **Validation**:
  - Manual admin review.
  - Tests for existing env fallback path.

## Sprint 4: Audit, Docs, And Contract Alignment

**Goal**: Make the new credential workflow clear for hub operators, Spree developers, and future agents.

**Demo/Validation**:

- The contract explains the source-owned token model.
- Staging runbook explains the new encrypted key and rotation path.
- Audit events contain no secrets.

### Task 4.1: Update E-Commerce Integration Contract

- **Location**:
  - `docs/ecommerce-integration-contract.md`
- **Description**: Rewrite onboarding credential sections around source-owned tokens and hub encrypted storage.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Spree/e-commerce admin creates read-only token and shows it once.
  - Hub operator pastes token once into connection form.
  - Hub stores encrypted credential and never exposes it again.
  - Browser widget token remains separate and browser-safe.
  - Env fallback is documented as an explicit compatibility path for e-commerce systems that cannot yet create/manage source-owned tokens through admin.
  - Rotation/revocation responsibilities are clear: rotate in hub, revoke in source system.
  - The contract is clear enough to generate the follow-up Spree Rails implementation plan from it.
- **Validation**:
  - Documentation review against implemented UI and context behavior.

### Task 4.2: Update Deployment Env Examples

- **Location**:
  - `.env.staging.example`
  - `.env.production.example`
  - `.kamal/secrets.staging.example`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add encryption key env examples and reduce reliance on `SPREE_STORE_TOKEN`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `CHATBOT_HUB_CREDENTIALS_KEY` is documented for staging and production.
  - Key generation command is documented.
  - Staging and production use separate keys.
  - Existing `SPREE_STORE_TOKEN` is marked as optional external-provider compatibility fallback.
- **Validation**:
  - Secret-pattern scan over tracked examples.
  - `kamal config -d staging` with placeholder envs.

### Task 4.3: Add Audit Safety Coverage

- **Location**:
  - `lib/chatbot_hub_ve_web/admin_audit.ex` or existing audit call sites
  - `test/chatbot_hub_ve/admin_operations_test.exs`
  - LiveView tests
- **Description**: Ensure create/rotate/disable connection events record useful metadata without secrets.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Audit metadata may include provider, base URL, connection ID, credential status, and rotation timestamp.
  - Audit metadata must not include raw token, encrypted ciphertext, env var values, or secret fragments.
- **Validation**:
  - Audit tests.
  - Render/log redaction review.

## Sprint 5: Staging Verification And Migration Path

**Goal**: Prove encrypted credentials work on staging without breaking existing sync paths.

**Demo/Validation**:

- Staging admin can create/rotate a connection with an encrypted bearer token.
- Catalog sync succeeds using the encrypted credential.
- Existing staging env fallback can remain as an explicit external-provider compatibility path or be kept dormant for Spree once encrypted credentials are verified.

### Task 5.1: Deploy Encrypted Credential Support To Staging

- **Location**:
  - staging Kamal deployment
  - `docs/deployment/staging-runbook.md`
- **Description**: Add `CHATBOT_HUB_CREDENTIALS_KEY` to staging secrets and deploy.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Release boots with the vault configured.
  - Migrations run.
  - Existing connections remain readable.
  - Health check passes.
- **Validation**:
  - `kamal config -d staging`
  - `kamal deploy -d staging`
  - `kamal app exec -d staging -p --reuse "bin/migrate"`
  - `curl http://82.39.186.26:34160/up`

### Task 5.2: Run Staging Credential Smoke

- **Location**:
  - staging admin UI
  - staging e-commerce app
- **Description**: Use a Spree-created staging read-only token to create or rotate a connection and run sync.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Raw token is pasted once.
  - Admin page never renders it afterward.
  - Catalog sync succeeds.
  - Logs and Oban jobs do not expose it.
  - Widget/RAG still works after sync.
- **Validation**:
  - Staging browser smoke.
  - Server log review.
  - Oban job arg review.

## Testing Strategy

- `mix test test/chatbot_hub_ve/ecommerce_connection_settings_test.exs`
- `mix test test/chatbot_hub_ve/ecommerce/credentials_test.exs`
- `mix test test/chatbot_hub_ve/catalog/workers/product_sync_worker_test.exs`
- Focused LiveView tests for admin connection create/rotate/disable behavior.
- Focused RAG/live-facts/tool tests for credential resolver integration.
- `mix compile --warnings-as-errors`
- `mix precommit` before final handoff unless the environment cannot support it.
- Staging health and admin smoke after deploy.
- Secret-pattern scan over changed tracked files.

## Potential Risks And Gotchas

- **Encryption key loss**: encrypted e-commerce credentials become unreadable. Mitigation: document backup/secret-manager handling before production.
- **Key reuse across environments**: staging credentials should not decrypt production credentials. Mitigation: separate `.env.staging`, `.env.production`, Kamal secrets, and deployment docs.
- **Key rotation complexity**: Cloak supports retired ciphers, but rotating stored ciphertext requires an explicit process. Mitigation: document a future key-rotation procedure and keep Phase 15 token rotation separate from encryption-key rotation.
- **Raw token leakage through LiveView assigns**: password input values and changesets can accidentally re-render user input. Mitigation: clear forms after submit, never assign raw token, and test rendered HTML.
- **Oban failure leakage**: worker errors can store messages in job records. Mitigation: typed safe errors and no raw token in args/errors.
- **Tenant hard-delete pressure**: deleting tenants would require retention and cascade review. Mitigation: keep tenant disable/archive and connection disable only in this phase.
- **Staging direct-port Kamal behavior**: one-off app exec can conflict with port publishing. Mitigation: use `--reuse` for safe release commands and manual no-publish `docker run` for commands that start the endpoint.

## Rollback Plan

- Keep `settings.runtime_env_var` fallback during this phase so existing staging sync and external-provider compatibility can recover if encrypted credential rollout fails.
- If deploy fails before migration, roll back image with Kamal.
- If deploy fails after migration, keep new nullable columns and roll back code to env fallback behavior.
- If a stored credential is wrong, rotate it in hub admin and revoke the old token in Spree admin.
- If encryption key is wrong on staging, restore the previous key from the private staging secret source and restart/redeploy.
- Do not run destructive database rollback unless encrypted credential data impact is understood.

## Resolved Clarifications Before Implementation

1. Env fallback should remain available only as an explicit compatibility path for external e-commerce integrations that do not yet create/manage source-owned tokens through their own admin.
2. Use the generalized encryption key env var `CHATBOT_HUB_CREDENTIALS_KEY`.
3. Phase 15 should update the hub and `docs/ecommerce-integration-contract.md` first. Spree Store VE token creation/admin implementation will be planned afterward using the updated contract as source context.
