# Plan: Phase 16 Inbound E-Commerce Webhooks And Incremental Sync

**Generated**: 2026-05-11
**Estimated Complexity**: High
**Status**: Complete - Archived

## Implementation Summary

- Added `integration:catalog:events` scope for store-to-hub catalog callbacks.
- Added non-secret `source_store_id` on e-commerce connection settings.
- Added durable `integration_events` persistence with tenant-scoped idempotency.
- Added integration auth and timestamp replay-guard plugs.
- Added `/api/v1/integrations/catalog/*` webhook endpoints that return `202`.
- Added Oban event processing for full sync request, focused product sync, and
  soft-delete events.
- Added safe admin activity summaries for recent integration event status.
- Updated integration/security/architecture/staging docs and JSON examples.

## Overview

Phase 16 adds the inbound side of the e-commerce integration contract. After
Phase 15, the hub can securely call a source store with an encrypted connection
credential. This phase lets a source store call back into the hub with a
tenant-scoped integration API key to notify the hub about catalog changes.

The goal is not to make the store mutate hub data directly from arbitrary
payloads. The safer model is event-as-signal:

- The e-commerce system sends a small authenticated event.
- The hub infers tenant identity from the integration token digest.
- The hub validates idempotency and payload shape.
- The hub stores a sanitized event record.
- Oban performs the durable work: full sync, focused product fetch/upsert, soft
  delete, and RAG reindexing.

This keeps the integration contract framework-neutral. Spree Store VE, Rails,
Laravel, Shopify-like custom stores, or any future e-commerce app can implement
the same callback contract from `docs/ecommerce-integration-contract.md`.

## Clarified Assumptions

- Hub-side/generalized work only. Spree-specific admin UI and Rails callbacks
  will be planned in the Spree project later.
- Product/catalog callbacks only for this phase.
- Policy callbacks are documented as reserved/future and are not implemented in
  Phase 16.
- Webhooks use existing hub API key infrastructure, but Phase 16 should add more
  precise integration event scopes instead of overloading read scopes.
- Webhooks enqueue work and return `202 Accepted`; they should not perform
  external e-commerce calls in the controller request path.
- Tenant identity comes from the integration token. Request tenant IDs are
  optional metadata only and must never be trusted for scope.
- Connection selection should prefer a stable source-store reference such as
  `source_store_id` plus provider/source, not a hub database ID. Hub database IDs
  may be used internally after lookup, but should not be required in external
  e-commerce payloads.
- Timestamp validation is required from the first implementation. Use both a
  request timestamp header for replay protection and an event occurrence
  timestamp in the payload to record when the source-store change happened.
- Duplicate event delivery is normal and must be safe.

## Prerequisites

- Phase 15 is complete and archived.
- Existing `ApiKeys` context can create and verify tenant-scoped integration
  keys.
- Existing encrypted e-commerce connection credentials can resolve outbound
  source-store tokens for focused sync jobs.
- Oban is available for durable event processing.
- Catalog product sync, upsert, soft-delete, and RAG product reindex jobs exist.

## Sprint 1: Contract And Scope Design

**Goal**: Make the inbound callback contract explicit and avoid ambiguity between
connection credentials and integration API keys.

**Demo/Validation**:

- Documentation clearly explains both directions:
  - Hub to store: encrypted connection credential.
  - Store to hub: integration API key.
- API key scopes are precise for event callbacks.
- Future external e-commerce implementation plans can be generated from the
  contract without reading hub code.

### Task 1.1: Update Integration Contract With Inbound Webhooks

- **Location**:
  - `docs/ecommerce-integration-contract.md`
- **Description**: Add a generalized inbound webhook section for catalog events,
  authentication, headers, idempotency, payloads, responses, and error codes.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract states webhooks are optional but recommended once a store can call
    the hub.
  - Contract explains `Authorization: Bearer <hub_integration_token>`.
  - Contract requires `X-Idempotency-Key`.
  - Contract recommends `X-Chatbot-Hub-Timestamp`.
  - Contract explains tenant is inferred from token digest.
  - Contract includes examples for:
    - `POST /api/v1/integrations/catalog/sync-request`
    - `POST /api/v1/integrations/catalog/product-updated`
    - `POST /api/v1/integrations/catalog/product-deleted`
  - Policy callback paths are documented as reserved/future, not implemented in
    this phase.
- **Validation**:
  - Documentation review against `ApiKeys`, `Catalog`, and `RAG` context rules.

### Task 1.2: Add Integration Event Scopes

- **Location**:
  - `lib/chatbot_hub_ve/api_keys/api_key.ex`
  - `test/chatbot_hub_ve/api_keys_test.exs`
  - `docs/security.md`
- **Description**: Add specific integration scopes for inbound event callbacks.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Add `integration:catalog:events`.
  - Existing integration read scopes remain valid.
  - Scope validation rejects widget/admin scopes on integration keys.
  - Docs explain event scopes separately from read scopes.
- **Validation**:
  - `mix test test/chatbot_hub_ve/api_keys_test.exs`.

### Task 1.3: Define Safe Payload Schemas

- **Location**:
  - `docs/ecommerce-integration-contract.md`
  - `priv/examples/ecommerce_contract/`
- **Description**: Add compact JSON examples for inbound event payloads.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Payloads include `event_type`, `source_store_id`, `provider` or `source`,
    `external_id`, optional `sku`, required `occurred_at`, and safe metadata.
  - Payloads do not require hub database IDs such as `connection_setting_id`.
  - The hub maps `source_store_id` to one tenant-owned e-commerce connection
    before doing any durable work.
  - Payloads do not include raw source tokens, customer data, carts, orders, or
    full product dumps.
  - Product-updated events are signals to fetch from the source contract, not
    trusted product writes.
- **Validation**:
  - JSON examples parse successfully.

### Task 1.4: Add Source Store Reference To Connection Settings

- **Location**:
  - `priv/repo/migrations/*_add_source_reference_to_ecommerce_connection_settings.exs`
  - `lib/chatbot_hub_ve/ecommerce/connection_setting.ex`
  - `lib/chatbot_hub_ve/ecommerce.ex`
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `test/chatbot_hub_ve/ecommerce_connection_settings_test.exs`
- **Description**: Add a safe, non-secret source-store reference that inbound
  webhooks can use instead of hub database IDs.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Add nullable `source_store_id` or equivalent safe source reference to
    e-commerce connection settings.
  - Prefer a uniqueness rule for active connections such as tenant + provider +
    source store ID when the source store ID is present.
  - Admin connection UI can display/edit this safe reference.
  - Source reference is explicitly non-secret and may be included in webhook
    payload examples.
  - Context helper can resolve one active tenant-owned connection by provider or
    source plus `source_store_id`.
  - Ambiguous or missing connection resolution returns a typed safe error.
- **Validation**:
  - Context tests for lookup success, missing reference, duplicate/ambiguous
    references, disabled connection, and cross-tenant isolation.

## Sprint 2: Integration Authentication And Event Persistence

**Goal**: Add a safe API boundary for inbound e-commerce events without doing
sync work in the request path.

**Demo/Validation**:

- A request with a valid integration token and idempotency key returns `202`.
- Wrong token type, insufficient scope, missing idempotency, and disabled tenant
  return safe JSON errors.
- Duplicate idempotency keys return a stable duplicate response and do not
  enqueue duplicate work.

### Task 2.1: Add Integration Auth Plug

- **Location**:
  - `lib/chatbot_hub_ve_web/plugs/integration_auth.ex`
  - `test/chatbot_hub_ve_web/plugs/integration_auth_test.exs`
- **Description**: Add a plug that verifies bearer integration tokens and assigns
  trusted tenant scope plus API key metadata.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Reads only `Authorization: Bearer ...`.
  - Calls `ApiKeys.verify_token/3` with expected type `integration`.
  - Supports per-route required scopes.
  - Assigns `:tenant_scope` and `:integration_api_key`.
  - Returns safe errors for missing token, wrong type, revoked, expired,
    insufficient scope, disabled tenant, and invalid token.
  - Does not log raw tokens or token digests.
- **Validation**:
  - Plug tests for every auth failure and success path.

### Task 2.2: Create Integration Events Table

- **Location**:
  - `priv/repo/migrations/*_create_integration_events.exs`
  - `lib/chatbot_hub_ve/integrations/event.ex`
- **Description**: Persist sanitized inbound events for idempotency, processing
  status, and operational traceability.
- **Dependencies**: Tasks 1.4 and 2.1.
- **Acceptance Criteria**:
  - Table includes `tenant_id`, `api_key_id`, `event_type`, `idempotency_key`,
    `source`, `source_store_id`, `external_id`, `connection_setting_id`,
    `status`, `occurred_at`, `received_at`, `processed_at`, `metadata`, and
    timestamps.
  - Unique index on `tenant_id` + `idempotency_key`.
  - Status values include `accepted`, `duplicate`, `processing`, `processed`,
    `failed`, and `ignored`.
  - Metadata rejects sensitive keys and large payloads.
  - Tenant and API key ownership constraints are enforced.
- **Validation**:
  - Migration review for indexes/constraints.
  - Context tests for uniqueness and sensitive metadata rejection.

### Task 2.3: Add Integration Events Context

- **Location**:
  - `lib/chatbot_hub_ve/integrations.ex`
  - `lib/chatbot_hub_ve/integrations/event.ex`
  - `test/chatbot_hub_ve/integrations_test.exs`
- **Description**: Centralize validation, idempotency, event creation, and safe
  state transitions.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - `accept_event(scope, api_key, attrs)` validates tenant ownership.
  - Duplicate idempotency returns existing event with `duplicate?: true`.
  - Event type validation allows product/catalog events only for this phase.
  - Safe typed errors are returned for invalid event, missing external ID, and
    unknown connection.
  - Raw authorization headers are never accepted in attrs or metadata.
- **Validation**:
  - Context tests for tenant scoping, duplicates, invalid types, metadata
    redaction, and status transitions.

## Sprint 3: Callback Controllers

**Goal**: Expose the first generalized inbound webhook endpoints under
`/api/v1/integrations`.

**Demo/Validation**:

- External e-commerce apps can call the hub with an integration token.
- Controllers return stable, safe JSON.
- Controllers enqueue Oban work and do not call the source store synchronously.

### Task 3.1: Add Integration API Routes

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/integrations/catalog_controller.ex`
- **Description**: Add product/catalog integration routes with integration auth.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Add scope `/api/v1/integrations/catalog`.
  - Add:
    - `POST /sync-request`
    - `POST /product-updated`
    - `POST /product-deleted`
  - Routes require `integration:catalog:events`.
  - No browser CORS pipeline is used.
  - Responses use JSON only.
- **Validation**:
  - Router/controller tests verify routes and auth plug execution.

### Task 3.2: Implement Safe Controller Responses

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/integrations/catalog_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/integrations/error_helpers.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/integrations/catalog_controller_test.exs`
- **Description**: Accept events, handle idempotency, and enqueue processing jobs.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Successful first event returns `202` with safe event public ID/status.
  - Duplicate event returns `202` with `duplicate: true` and does not enqueue
    another job.
  - Validation failures use stable error codes such as `missing_idempotency_key`,
    `invalid_event`, `missing_external_id`, and `connection_not_found`.
  - Auth failures do not reveal whether a tenant or key exists.
  - Raw bearer token is not present in response, logs, event metadata, or Oban
    args.
- **Validation**:
  - Controller tests for success, duplicate, invalid payload, missing idempotency,
    wrong token type, insufficient scope, revoked token, and cross-tenant
    connection ID.

### Task 3.3: Add Timestamp Validation And Event Time Handling

- **Location**:
  - `lib/chatbot_hub_ve_web/plugs/integration_timestamp.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve_web/plugs/integration_timestamp_test.exs`
- **Description**: Add a lightweight replay guard using
  `X-Chatbot-Hub-Timestamp` and require payload `occurred_at` so the hub stores
  when the source-store change happened.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `X-Chatbot-Hub-Timestamp` header is required for event endpoints.
  - Header timestamps outside a configurable window are rejected.
  - Clock skew window defaults to a practical value such as 5 minutes.
  - Payload `occurred_at` is required and stored on the integration event.
  - Header timestamp is used for request freshness; `occurred_at` is used for
    event audit/order/debug context.
  - Error response is safe and does not echo raw headers.
- **Validation**:
  - Plug tests for missing, malformed, stale, future, and valid request
    timestamps.
  - Controller/context tests for missing, malformed, old, and valid `occurred_at`
    payload values.

## Sprint 4: Durable Event Processing

**Goal**: Convert accepted events into tenant-scoped catalog sync/reindex work.

**Demo/Validation**:

- `sync-request` enqueues a full catalog sync.
- `product-updated` fetches a single product from the source store and upserts it.
- `product-deleted` soft-deletes the local product and updates RAG/index state.

### Task 4.1: Add Integration Event Worker

- **Location**:
  - `lib/chatbot_hub_ve/integrations/workers/event_worker.ex`
  - `test/chatbot_hub_ve/integrations/workers/event_worker_test.exs`
- **Description**: Process accepted integration events from Oban.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Oban args contain only `tenant_id` and `integration_event_id`.
  - Worker reloads tenant/event/connection by tenant scope.
  - Worker marks event `processing`, `processed`, `failed`, or `ignored`.
  - Safe error messages are persisted without raw tokens or provider payloads.
  - Retry behavior is bounded and idempotent.
- **Validation**:
  - Worker tests for success, missing event, wrong tenant, provider failure,
    duplicate retry, and safe Oban args.

### Task 4.2: Add Focused Product Sync Function

- **Location**:
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/catalog/sync.ex`
  - `test/chatbot_hub_ve/catalog_test.exs`
- **Description**: Add a context-level function to fetch and upsert one product
  using a resolved tenant-owned connection setting and external product ID.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Uses `Ecommerce.get_product/3`.
  - Resolves the source-store credential server-side through Phase 15 resolver.
  - Enforces tenant ownership of the connection setting.
  - Upserts product through existing catalog logic and enqueues/reuses RAG chunk
    indexing.
  - Handles source `not_found` as safe local soft delete or ignored event,
    depending on the event type.
- **Validation**:
  - Catalog tests with Mox provider for success, provider not found, timeout, and
    cross-tenant connection.

### Task 4.3: Add Product Deleted Handling

- **Location**:
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/rag.ex`
  - relevant worker tests
- **Description**: Soft-delete a local product based on a trusted tenant scope,
  resolved connection setting, and external ID.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Does not hard-delete product rows.
  - Marks catalog product as deleted/inactive through existing status fields.
  - Marks related chunks stale/deleted or enqueues reindex cleanup according to
    existing RAG chunk lifecycle.
  - Missing local product is an idempotent success/ignored event.
- **Validation**:
  - Catalog/RAG tests for soft deletion and idempotency.

### Task 4.4: Wire Sync Request Handling

- **Location**:
  - `lib/chatbot_hub_ve/integrations/workers/event_worker.ex`
  - `lib/chatbot_hub_ve/catalog/workers/product_sync_worker.ex`
- **Description**: Process `catalog.sync_request` events by enqueueing the
  existing full product sync worker.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Event worker enqueues `ProductSyncWorker` with tenant and connection IDs.
  - Existing uniqueness settings avoid sync stampedes.
  - Event status reflects the enqueue result, not the final full sync result.
- **Validation**:
  - Oban testing assertions for one job per idempotency key.

## Sprint 5: Admin Visibility, Docs, And Staging QA

**Goal**: Make inbound events operable without adding a heavy observability
surface before the Usage/Retention phase.

**Demo/Validation**:

- Operators can see recent safe inbound event status.
- Contract examples match controller behavior.
- Staging can receive a simulated product-updated event.

### Task 5.1: Add Minimal Admin Event Summary

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/activity_live_test.exs`
- **Description**: Add safe event counts/recent statuses to tenant activity or
  jobs summary.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Shows counts by status and recent event types.
  - Does not show raw payloads, auth headers, tokens, or unsafe metadata.
  - Tenant scoping is enforced in queries.
  - Viewer role remains read-only.
- **Validation**:
  - LiveView/admin tests for tenant scoping and no secret rendering.

### Task 5.2: Update Security And Integration Docs

- **Location**:
  - `docs/security.md`
  - `docs/architecture.md`
  - `docs/ecommerce-integration-contract.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document inbound event auth, idempotency, event processing,
  staging testing, and the difference from connection credentials.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Docs include request examples and response examples.
  - Docs explain webhook event payloads are signals, not trusted full catalog
    writes.
  - Docs explain how to generate a hub integration key and install it in any
    e-commerce backend.
  - Docs explain rollback/fallback to manual sync.
- **Validation**:
  - Documentation review against implemented controllers and tests.

### Task 5.3: Staging Webhook Smoke

- **Location**:
  - staging deployment
  - temporary command-line smoke, not committed harness
- **Description**: Deploy, migrate, and send simulated inbound events to staging.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - `kamal config -d staging` passes.
  - `kamal deploy -d staging` succeeds.
  - `kamal app exec -d staging -p --reuse "bin/migrate"` runs migrations.
  - `curl http://82.39.186.26:34160/up` passes.
  - Simulated `product-updated` with integration token returns `202`.
  - Duplicate idempotency request returns duplicate response and does not create
    duplicate Oban jobs.
  - Logs do not contain raw integration token.
- **Validation**:
  - Staging curl smoke.
  - Compact log grep for a known token fragment.
  - Oban job/event DB inspection through safe release eval if needed.

## Testing Strategy

- `mix test test/chatbot_hub_ve/api_keys_test.exs`
- `mix test test/chatbot_hub_ve/integrations_test.exs`
- `mix test test/chatbot_hub_ve/integrations/workers/event_worker_test.exs`
- `mix test test/chatbot_hub_ve_web/plugs/integration_auth_test.exs`
- `mix test test/chatbot_hub_ve_web/plugs/integration_timestamp_test.exs`
- `mix test test/chatbot_hub_ve_web/controllers/api/v1/integrations/catalog_controller_test.exs`
- `mix test test/chatbot_hub_ve/catalog_test.exs`
- `mix test test/chatbot_hub_ve_web/live/admin/activity_live_test.exs`
- `mix precommit`
- Staging smoke after deploy.

Security-sensitive test cases must cover:

- Tenant inferred from token, not params.
- Widget/admin tokens rejected by integration endpoints.
- Insufficient scope rejected.
- Revoked/expired token rejected.
- Missing/stale request timestamp rejected.
- Missing/malformed event `occurred_at` rejected.
- Duplicate idempotency key does not duplicate work.
- Cross-tenant connection IDs rejected.
- Raw bearer token absent from response, event metadata, Oban args, logs, and
  rendered admin pages.

## Potential Risks And Gotchas

- **Scope naming drift**: Existing integration scopes are read-oriented. Phase
  16 should add event-specific scopes so future agents do not confuse inbound
  event permission with read access.
- **Duplicate delivery**: E-commerce systems often retry webhooks. The unique
  idempotency key and event state machine must be durable before any job is
  enqueued.
- **Trusting payloads too much**: Product-updated payloads must remain signals.
  The hub should fetch current product data from the source contract using the
  encrypted connection credential.
- **Connection ambiguity**: A tenant may have multiple e-commerce connections.
  Payloads should include a safe source-store identifier such as
  `source_store_id` plus provider/source, not a hub database ID. The hub must map
  that reference to exactly one connection owned by the token tenant.
- **Delete semantics**: External platforms vary between hard delete, unpublish,
  discontinue, and out-of-stock. Phase 16 should use soft deletion/inactive
  local state only.
- **Replay windows**: Timestamp validation needs enough clock skew tolerance for
  low-maintenance staging stores, but not so much that replay risk is ignored.
- **Operational visibility**: Full observability belongs to the next phase, but
  operators still need enough event status to diagnose webhook setup.
- **Policy callbacks**: Policies are not yet as central as products. Keep policy
  callback behavior documented but avoid overbuilding until policy sync has a
  read model and retrieval use case.

## Rollback Plan

- Keep manual/admin catalog sync available.
- Disable or remove integration routes if event handling causes issues.
- Leave `integration_events` table in place during rollback because it is
  append-only operational data.
- Revoke affected integration API keys from the tenant API keys admin page.
- Existing encrypted connection credentials remain valid because Phase 16 only
  adds inbound event triggers.
- If focused product sync is unreliable, temporarily process `product-updated`
  as full `sync-request` events until the focused path is repaired.

## Resolved Clarifications

1. Phase 16 implements product/catalog events only. Policy callbacks stay
   documented as future work.
2. External payloads should prefer a safe source-store reference such as
   `source_store_id` plus provider/source instead of requiring hub database IDs.
3. Timestamp validation is required from the first implementation. The request
   timestamp protects against replay; payload `occurred_at` records when the
   source event happened so sync/debug context stays accurate.
