# Plan: Phase 4 Catalog Read Model And Sync

**Generated**: 2026-05-08
**Estimated Complexity**: High

## Overview

Phase 4 creates the tenant-scoped catalog read model that the hub will own and rebuild from the read-only e-commerce provider contract. Phase 3 proved the hub can call an external store. Phase 4 decides what product data is stored locally, how product sync is made idempotent, and how the data is prepared for future retrieval, RAG, and embeddings.

This phase syncs products only. Store policy documents are intentionally deferred to a future task.

The hub should not depend on Spree Store VE's existing vector/searcher as the generic path. Spree may later expose provider-specific optimizations, but every e-commerce project should only need the Phase 3 read-only product contract. If a future store has no vectors or searcher, the hub still syncs products and builds its own searchable catalog representation.

## Decisions

- Sync products only in Phase 4.
- Defer store policy sync.
- Add minimal persisted tenant e-commerce connection settings.
- Do not persist raw outbound provider tokens in this phase.
- Use the persisted connection settings plus a runtime token input to build `ChatbotHubVe.Ecommerce.Connection` for internal sync calls.
- Add a tenant-scoped `Catalog` context and product read model.
- Store searchable text and metadata now.
- Defer embedding/vector storage decisions to Phase 7.
- Do not add vector search or RAG retrieval in this phase.
- Use soft states for unavailable/deleted products instead of hard deletion.
- Keep product image URLs as an array/metadata field for now instead of normalizing images into a separate table.
- Add a context-level sync function only; no Oban workers yet.
- Do not expose admin/API sync endpoints yet.

## Clarifications

Store policies mean e-commerce-facing policy documents such as shipping, delivery, returns, refunds, privacy, terms, warranty, payment rules, and similar customer-facing operational rules. They are different from app authorization policies. They matter later because chat/RAG can answer questions like "do you deliver to this city?" or "can I return this product?".

Soft deletion is safe for this stage. It prevents data loss when a product disappears temporarily, is hidden, or later returns to stock. Disk usage should be manageable for the expected tenant scale; a later retention/pruning phase can compact products that remain deleted for a long period.

## Prerequisites

- Phase 1 Tenant Foundation is complete.
- Phase 2 Token And Access Boundary is complete.
- Phase 3 Read-Only E-Commerce Contract is complete.
- PostgreSQL extensions already include `pg_trgm` for searchable text.
- `pgvector` exists in the project but is intentionally not used in this phase.
- No browser/admin/API surface is required for this phase.

## Deferred Embedding Decision

Embedding/vector storage is an important RAG decision and is intentionally deferred to Phase 7. Phase 4 should not choose an embedding dimension or add a vector column.

Recommended Phase 4 shape:

- Store searchable text now.
- Optionally store non-vector placeholders such as `embedding_status` or `embedding_required` if useful for future work.
- Do not store embedding vectors yet.
- Do not add vector indexes yet.

Phase 7 should choose the embedding provider/model, vector dimension, re-embedding strategy, and vector indexes as one coherent RAG plan.

## Sprint 1: Persisted Connection Settings

**Goal**: Store enough tenant-specific e-commerce connection metadata for sync without storing raw outbound credentials.

**Demo/Validation**:

- Tenant-scoped connection settings can be created, listed, fetched, updated, disabled, and used to build a runtime connection when a token is supplied.
- Tests prove one tenant cannot access another tenant's connection settings.
- No raw provider token is persisted.

### Task 1.1: Generate Connection Settings Migration

- **Location**: `priv/repo/migrations/*_create_ecommerce_connection_settings.exs`
- **Description**: Add a tenant-scoped table for e-commerce connection settings.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `name`, `provider`, `base_url`, `status`, `auth_strategy`, `credential_hint`, `settings`, `metadata`, `last_checked_at`, and timestamps.
  - `tenant_id` references `tenants`.
  - `status` is constrained to values such as `active`, `disabled`, and `error`.
  - Unique index prevents duplicate active connection names per tenant where practical.
  - Indexes exist for tenant lookup and status filtering.
  - No raw token/API key field exists.
- **Validation**:
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix ecto.rollback --step 1`
  - `direnv exec . mix ecto.migrate`

### Task 1.2: Add Connection Setting Schema

- **Location**: `lib/chatbot_hub_ve/ecommerce/connection_setting.ex`
- **Description**: Add the persisted schema and changesets for tenant e-commerce connection settings.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Changeset validates base URL, name, provider, status, and auth strategy.
  - Base URL is normalized without trailing slash.
  - `credential_hint` is safe metadata only, such as token prefix/label, not a raw token.
  - Inspect output does not expose sensitive credential fields.
- **Validation**:
  - Schema tests cover valid settings, invalid URL, status constraints, and no raw token fields.

### Task 1.3: Extend Ecommerce Context For Settings

- **Location**: `lib/chatbot_hub_ve/ecommerce.ex`
- **Description**: Add tenant-scoped CRUD functions for connection settings.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Functions accept `ChatbotHubVe.Tenants.Scope`.
  - Tenant ownership is enforced inside the context.
  - Supports list, get, create, update, disable.
  - Provides a helper to build a runtime `ChatbotHubVe.Ecommerce.Connection` from a setting plus explicit runtime token.
- **Validation**:
  - `test/chatbot_hub_ve/ecommerce_connection_settings_test.exs`

## Sprint 2: Catalog Product Read Model

**Goal**: Add the product storage layer that the hub can rebuild from provider data.

**Demo/Validation**:

- Catalog products can be upserted by tenant, connection, and external product ID.
- Product records include searchable text and future embedding placeholders.
- Cross-tenant access is impossible through context functions.

### Task 2.1: Generate Catalog Product Migration

- **Location**: `priv/repo/migrations/*_create_catalog_products.exs`
- **Description**: Add the tenant-scoped product read-model table.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `ecommerce_connection_setting_id`, `external_id`, `sku`, `locale`, `slug`, `name`, `description`, `categories`, `tags`, `options`, `source_status`, `catalog_status`, `purchasable`, `in_stock`, `currency`, `price_min`, `price_max`, `popularity_score`, `provider_updated_at`, `source_checksum`, `searchable_text`, `image_urls`, `metadata`, `last_seen_at`, `synced_at`, optional `embedding_status`, and timestamps.
  - `price_min`, `price_max`, and `popularity_score` use decimal/numeric types, not floats.
  - Unique index exists on `tenant_id`, `ecommerce_connection_setting_id`, and `external_id`.
  - Indexes exist for tenant/status, tenant/SKU, provider updated timestamp, checksum, and searchable text.
  - Searchable text index uses available PostgreSQL text tooling, such as `pg_trgm` GIN.
  - No vector column or vector ANN index is added in this phase.
- **Validation**:
  - Migration up/rollback/up sequence.
  - Migration review for locks, defaults, extension usage, and rollback behavior.

### Task 2.2: Add Catalog Product Schema

- **Location**: `lib/chatbot_hub_ve/catalog/product_document.ex`
- **Description**: Add the Ecto schema and changesets for product documents.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Schema belongs to tenant and connection setting.
  - Validates required product identity fields.
  - Validates status values.
  - Uses decimal fields for money-like values.
  - Keeps image URLs as an array and flexible provider details in metadata.
  - Does not use `Pgvector.Ecto.Vector` in this phase.
- **Validation**:
  - Schema tests cover valid documents, invalid status, required fields, and constraints.

### Task 2.3: Add Searchable Text Builder

- **Location**: `lib/chatbot_hub_ve/catalog/search_text.ex`
- **Description**: Build stable searchable text from provider product data.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Combines safe product fields such as name, description, SKU, categories, tags, options, slug, and locale.
  - Produces deterministic output for the same product.
  - Avoids raw customer messages or private tenant credentials.
  - Handles missing fields gracefully.
- **Validation**:
  - Unit tests for full product, sparse product, and repeated deterministic output.

### Task 2.4: Add Catalog Context

- **Location**: `lib/chatbot_hub_ve/catalog.ex`
- **Description**: Add tenant-scoped product read/query/upsert functions.
- **Dependencies**: Task 2.2 and Task 2.3.
- **Acceptance Criteria**:
  - Supports list, get by ID, get by external ID, and tenant-scoped search/list filters.
  - Supports upsert from `ChatbotHubVe.Ecommerce.Product`.
  - Enforces tenant ownership in every public function.
  - Does not expose products across tenants even when IDs are guessed.
- **Validation**:
  - `test/chatbot_hub_ve/catalog_test.exs`

## Sprint 3: Context-Level Product Sync

**Goal**: Sync products from the Phase 3 provider contract into the catalog read model without adding background workers yet.

**Demo/Validation**:

- A test tenant can sync provider products through a fake/Mox provider.
- Re-running sync is idempotent.
- Missing products are soft-marked only after a complete successful full sync.

### Task 3.1: Add Sync Run Migration

- **Location**: `priv/repo/migrations/*_create_catalog_sync_runs.exs`
- **Description**: Add a lightweight sync-run table for observability and testability.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `ecommerce_connection_setting_id`, `status`, `started_at`, `finished_at`, `sync_mode`, `last_cursor`, `products_seen`, `products_inserted`, `products_updated`, `products_soft_deleted`, `error_type`, `error_message`, and metadata.
  - Error fields are redacted and never store raw tokens or raw provider payloads.
  - Indexes exist for tenant/connection/status and recent runs.
- **Validation**:
  - Migration up/rollback/up sequence.

### Task 3.2: Add Sync Run Schema

- **Location**: `lib/chatbot_hub_ve/catalog/sync_run.ex`
- **Description**: Add schema and changesets for sync run records.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Statuses include `running`, `succeeded`, and `failed`.
  - Sync modes include at least `full`.
  - Error fields are bounded/redacted.
- **Validation**:
  - Schema tests cover status constraints and error redaction.

### Task 3.3: Add Product Sync Function

- **Location**: `lib/chatbot_hub_ve/catalog/sync.ex` and `lib/chatbot_hub_ve/catalog.ex`
- **Description**: Add `Catalog.sync_products/3` or equivalent context entry point.
- **Dependencies**: Sprint 1 and Sprint 2.
- **Acceptance Criteria**:
  - Accepts trusted tenant scope, connection setting, and explicit runtime token/options.
  - Builds a runtime `Ecommerce.Connection` without persisting the token.
  - Calls `Ecommerce.list_products/2` through the configured provider boundary.
  - Follows pagination until `has_more` is false or `next_cursor` is nil.
  - Upserts products by tenant/connection/external ID.
  - Uses checksum comparison to avoid unnecessary updates.
  - Marks records not seen in a successful full sync as soft-deleted/unavailable.
  - Reactivates a product if it appears again in a later sync.
  - Never performs cart, checkout, order, product mutation, or support handoff calls.
- **Validation**:
  - Sync tests with Mox/fake provider for first sync, repeat sync, updated product, missing product soft delete, and product reappearance.

### Task 3.4: Add Failure Handling

- **Location**: `lib/chatbot_hub_ve/catalog/sync.ex`
- **Description**: Map provider failures into failed sync runs without partial soft-deletion.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Unauthorized, timeout, malformed payload, bad pagination, and provider errors produce failed sync runs.
  - Partial failed syncs do not mark unseen products as deleted.
  - Error details are safe and bounded.
  - Sync function returns typed/domain errors appropriate for callers.
- **Validation**:
  - Tests for provider unauthorized, timeout, malformed payload, and pagination loop protection.

## Sprint 4: Documentation And Roadmap State

**Goal**: Keep architecture, security, and roadmap docs aligned with the implemented catalog foundation.

**Demo/Validation**:

- Docs explain the hub-owned catalog read model and why Spree vectors are optional, not required.
- Roadmap points to Phase 5 after Phase 4 is complete.
- Full precommit passes.

### Task 4.1: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/ecommerce-integration-contract.md`
- **Description**: Document product-only sync, searchable text, deferred embeddings, and credential safety.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Docs state that external store vectors/searchers are optional provider-specific enhancements.
  - Docs state that the hub owns the generic catalog read model.
  - Docs clarify that raw outbound tokens are not persisted in Phase 4.
  - Docs explain soft deletion/reactivation.
- **Validation**:
  - Manual diff review.

### Task 4.2: Update Roadmap And Archive Plan

- **Location**:
  - `docs/next-integration-roadmap.md`
  - `docs/archive/phase-4-catalog-read-model-and-sync-plan.md`
- **Description**: Mark Phase 4 complete after implementation and archive this detailed plan.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Phase 4 is marked complete after the code is done.
  - Phase 5 Chat Session And Widget API becomes next.
  - Plan is moved into `docs/archive/`.
- **Validation**:
  - Manual roadmap review.

### Task 4.3: Final Verification

- **Location**: Whole project.
- **Description**: Run focused and full checks.
- **Dependencies**: All implementation tasks.
- **Acceptance Criteria**:
  - Catalog tests pass.
  - Ecommerce, tenant, and API key tests still pass.
  - Migrations can run and rollback.
  - Full precommit passes.
- **Validation**:
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix ecto.rollback --step 1`
  - `direnv exec . mix ecto.migrate`
  - `direnv exec . mix test test/chatbot_hub_ve/catalog_test.exs`
  - `direnv exec . mix test test/chatbot_hub_ve/ecommerce test/chatbot_hub_ve/ecommerce_test.exs`
  - `direnv exec . mix test test/chatbot_hub_ve/tenants_test.exs test/chatbot_hub_ve/api_keys_test.exs`
  - `direnv exec . mix precommit`

## Testing Strategy

- Use schema/context tests for tenant scoping and constraints.
- Use Mox/fake provider responses for product sync tests.
- Use migration up/rollback/up verification because this phase adds database tables.
- Test idempotency by syncing the same product page twice.
- Test checksum-based no-op behavior.
- Test full-sync soft deletion only after successful complete pagination.
- Test product reactivation when a soft-deleted product appears again.
- Test provider failures do not leak tokens or raw payloads in sync errors.
- Test malformed provider product data creates a failed sync run without corrupting existing products.
- Keep browser/API tests out of scope because there is no public/admin surface in this phase.

## Potential Risks And Gotchas

- Persisted outbound credentials are intentionally not solved in Phase 4. A digest cannot be used as an outbound bearer token, so production-grade stored credentials need a later explicit encrypted credential/vault decision.
- Embedding/vector schema decisions are intentionally deferred. Adding them too early can create a migration mismatch if the future embedding model uses a different dimension.
- Full sync and incremental sync have different deletion semantics. Only a successful full sync should soft-delete unseen products.
- Provider pagination bugs can create infinite loops. Sync must cap pages or detect repeated cursors.
- Searchable text should avoid private/customer data; product catalog data is fine.
- Large catalogs can make one synchronous sync slow. This is acceptable for Phase 4 because the entry point is internal/testable, but Oban should take over when scheduling/retries are required.
- Keeping image URLs as arrays is simpler now, but a later media workflow may need a normalized image table.

## Rollback Plan

- Drop the `catalog_sync_runs`, `catalog_products`, and `ecommerce_connection_settings` tables through migration rollback.
- Remove `Catalog` context modules and tests.
- Remove connection setting schema/context changes from `Ecommerce`.
- Revert documentation updates.
- No external e-commerce system mutation exists, so rollback only affects hub-owned derived data.
