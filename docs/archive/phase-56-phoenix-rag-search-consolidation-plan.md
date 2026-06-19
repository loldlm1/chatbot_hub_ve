# Plan: Phase 56 Phoenix RAG/Search Consolidation

**Generated**: 2026-06-19
**Estimated Complexity**: High / Cross-App Integration
**Status**: Complete and ready for Child Plan 4 handoff
**Master Roadmap Link**:
`/home/loldlm/rails_projects/spree_store_ve/docs/plans/headless-spree-ve-platform-architecture-plan.md`

## Overview

Phase 56 is the Phoenix-side implementation plan for Child Plan 3 of the
Headless Spree VE Platform Architecture roadmap.

The goal is to make Agentic Assistant Platform VE the operational owner for
catalog projection, RAG chunks, retrieval, assistant grounding, semantic search
APIs, reindex operations, and staging RAG/search QA while Rails remains the
commerce source of truth and Next.js remains the public storefront.

This phase is a consolidation and staging-proof plan, not a RAG rebuild. The
app already has catalog read models, `rag_chunks`, hybrid retrieval, local
embedding support, Oban indexing, tenant and organization retrieval scopes,
widget grounding, and admin RAG surfaces. Phase 56 should verify and harden
those boundaries against the current Spree Store VE staging backend and expose
the smallest safe read-only search API needed by the Next.js server.

## Architecture Decisions

- Rails/Spree remains the source of truth for products, media, prices, stock,
  carts, checkout, payment proof, fiscal documents, and commerce admin.
- Phoenix owns derived catalog/RAG/search state only. It must not become a
  second commerce write system.
- Next.js may call Phoenix search only from the Next.js server side with a
  server-only token. Storefront browsers must not receive Phoenix integration
  tokens.
- Tenant widget traffic continues to use browser-safe widget tokens and origin
  checks. Organization widget traffic continues to use organization widget
  credentials and server-derived assistant runtime scopes.
- The Rails Python search inference sidecar is not removed in this phase. Phase
  56 produces evidence needed to plan retirement later.
- Local deterministic retrieval and fake/demo provider paths remain the default
  for broad staging smoke. Live provider QA must stay explicit and capped.
- The active code already uses the `agentic_assistant_platform_ve` OTP app and
  `AgenticAssistantPlatformVe` namespace. Historical Phase 55 docs are treated
  as completed rebrand history, not a blocker for this phase.

## Non-Goals

- No cart, checkout, order, payment, payment proof, fiscal document, product, or
  stock mutations from Phoenix.
- No browser-visible integration tokens, admin tokens, e-commerce credentials,
  provider keys, prompt text, raw transcripts, raw provider payloads, or raw
  retrieval/tool payloads.
- No replacement of the Next.js storefront implementation.
- No removal of Rails storefront fallback.
- No removal of Rails `services/search_inference`.
- No production domain, TLS, reverse proxy, or wildcard-domain work.
- No new vector database, Python service, external memory service, or
  microservice split.
- No broad model/provider upgrade.

## Current Baseline

- Phoenix repo:
  `/home/loldlm/elixir_projects/agentic_assistant_platform_ve`.
- Rails repo:
  `/home/loldlm/rails_projects/spree_store_ve`.
- Next.js repo:
  `/home/loldlm/next.js_projects/spree-storefront-FE`.
- Staging origins:
  - Rails/Spree: `http://82.39.186.26:34159`;
  - Phoenix: `http://82.39.186.26:34160`;
  - Next.js: `http://82.39.186.26:34161`.
- Current Phoenix dependencies include Phoenix `~> 1.8.5`, Ecto SQL `~> 3.13`,
  Oban `~> 2.22`, pgvector `~> 0.3.1`, Nx/EXLA `~> 0.10`, and Bumblebee
  `~> 0.6.3`.
- Current RAG/search surfaces include:
  - `AgenticAssistantPlatformVe.Catalog`;
  - `AgenticAssistantPlatformVe.RAG`;
  - `AgenticAssistantPlatformVe.RAG.Retriever`;
  - `AgenticAssistantPlatformVe.RAG.Chunks`;
  - `AgenticAssistantPlatformVe.RAG.Embeddings.Health`;
  - `AgenticAssistantPlatformVe.RAG.Workers.ProductChunkIndexWorker`;
  - `Mix.Tasks.Rag.ReindexChunks`;
  - `Mix.Tasks.Rag.SemanticGate`;
  - tenant admin catalog/RAG LiveViews;
  - widget and organization widget chat routes.
- Current API key scopes already include `integration:catalog:read`, which is
  the preferred first scope for a server-side storefront search endpoint unless
  implementation proves a narrower `integration:search:read` scope is required.

## Planning References

Local references:

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/ecommerce-integration-contract.md`
- `docs/db-architecture-v1.md`
- `docs/deployment/staging-runbook.md`
- `docs/next-integration-roadmap.md`
- `docs/planner-execution-discipline.md`
- `docs/archive/phase-7-rag-and-live-facts-plan.md`
- `docs/archive/phase-10-chunked-rag-and-local-semantic-embeddings-plan.md`
- `docs/archive/phase-54-agentic-assistant-platform-organization-architecture-plan.md`
- `/home/loldlm/rails_projects/spree_store_ve/docs/plans/headless-spree-ve-platform-architecture-plan.md`
- `/home/loldlm/next.js_projects/spree-storefront-FE/docs/plans/nextjs-storefront-staging-baseline-execution-report.md`

Current official documentation checked while planning:

- Phoenix 1.8 docs via Context7: contexts, API pipelines, JSON controllers,
  and context tests.
- Ecto docs via Context7: migration indexes, constraints, and changeset-backed
  database constraints.
- Oban docs via Context7: unique jobs, retries, telemetry exceptions, and queue
  draining tests.

## Sprint 1: Phase 56 Baseline And Contract Freeze

**Goal**: Freeze the current RAG/search baseline, cross-app ownership contract,
and exact Phase 56 acceptance gates before changing runtime code.

**Commit**: `docs: plan phase 56 rag search consolidation`

**Demo/Validation**:

- Phase 56 plan is linked from the Phoenix roadmap and Rails master roadmap.
- Current staging origins, source-of-truth ownership, token boundaries, and
  non-goals are documented.
- No runtime code changes are made in this sprint.

### Task 1.1: Record Phase 56 In The Phoenix Roadmap

- **Location**:
  - `docs/next-integration-roadmap.md`
  - `docs/agent-context.md`
  - `docs/archive/phase-56-phoenix-rag-search-consolidation-plan.md`
- **Description**: Add Phase 56 as the next active implementation phase and
  correct Phase 55 to completed history if active code/staging docs still show
  the rename is complete.
- **Dependencies**: Existing Phase 55 runbook evidence.
- **Acceptance Criteria**:
  - Phase 56 is listed as planned.
  - Phase 55 is not treated as a blocker to Phase 56.
  - Future agents can find the plan from `docs/agent-context.md`.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`.

### Task 1.2: Link Phase 56 From The Rails Master Roadmap

- **Location**:
  - `/home/loldlm/rails_projects/spree_store_ve/docs/plans/headless-spree-ve-platform-architecture-plan.md`
  - `/home/loldlm/rails_projects/spree_store_ve/docs/agent-context.md`
- **Description**: Update Child Plan 3 to point to this Phase 56 plan and
  record that the next execution batch belongs in the Phoenix repo.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Rails master roadmap still coordinates the cross-app sequence.
  - The detailed implementation plan lives in the Phoenix Phase-N plan series.
  - Child Plan 4 remains Next.js VE Commerce Parity after Phase 56 unless
    Phase 56 stops on a deeper prerequisite.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check` in the Rails repo.

### Task 1.3: Capture Baseline Inventory

- **Location**:
  - `docs/archive/phase-56-phoenix-rag-search-consolidation-plan.md`
  - optional execution notes appended to this plan during Sprint 1 execution
- **Description**: Inventory current modules, tasks, tests, staging origins,
  tenant/connection state, RAG index health, and Rails contract reachability.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Inventory includes catalog sync, chunk indexing, retrieval, widget
    grounding, organization retrieval scope, staging tokens without raw secret
    values, and existing QA scripts.
  - Any missing staging credential, missing tenant, empty catalog, or broken
    Rails contract is recorded as a stop condition before implementation.
- **Validation**:
  - `git status --short`
  - `mix rag.semantic_gate --tenant-public-id <safe tenant id>` when a tenant
    is available.
  - Rails contract smoke from the staging runbook, without printing tokens.

### Sprint 1 Baseline Captured

Captured on 2026-06-19 before runtime Phase 56 implementation.

- Local repo:
  - branch: `main`;
  - worktree: clean before Sprint 1 edits;
  - Elixir: `1.18.4`;
  - Erlang/OTP: `28`;
  - Mix: `1.18.4`.
- Current route surface:
  - admin owner routes exist under `/admin`;
  - tenant widget routes exist under `/api/v1/widget`;
  - organization widget routes exist under `/api/v1/organization_widget`;
  - integration catalog event routes exist under
    `/api/v1/integrations/catalog`;
  - no server-side storefront search API route exists yet.
- Current task surface:
  - `mix rag.reindex_chunks`;
  - `mix rag.semantic_gate`;
  - `mix rag.embedding_benchmark`;
  - `mix agentic_assistant_platform_ve.phase54.staging_setup`.
- Public staging health:
  - Phoenix `http://82.39.186.26:34160/up` responded healthy;
  - Rails `http://82.39.186.26:34159/up` responded healthy;
  - Next.js `http://82.39.186.26:34161/api/health` responded healthy.
- Staging data baseline from safe aggregate release eval:
  - Phoenix release image: `104d2a19666978986c9198e66616a8fc2e2b48a3`;
  - active staging tenant public ID: `ten_b_4zorHBybq1pf-v`;
  - tenant count: `1`;
  - connection count: `1`;
  - catalog product count: `126`;
  - active catalog product count: `126`;
  - RAG chunk count: `378`;
  - active RAG chunk count: `378`;
  - active local-hash chunks: `0`;
  - active pending chunks: `0`;
  - active failed chunks: `0`;
  - semantic RAG ready: `true`.
- Baseline conclusion:
  - Phase 56 can continue without creating a prerequisite recovery plan.
  - Rails Python search inference remains available and is not touched.
  - The first runtime implementation need is Sprint 2 staging fixture/catalog
    hardening, not a schema rebuild.

## Sprint 2: Rails-Backed Catalog Sync And Staging Fixture Hardening

**Goal**: Make the Phoenix staging tenant, connection, sync, and derived catalog
projection deterministic against the current Rails staging backend.

**Commit**: `feat: harden phase 56 catalog sync baseline`

**Demo/Validation**:

- Phoenix can sync active Rails products into `catalog_products`.
- Product URLs, image URLs, VES/reference price fields, status, searchable text,
  and checksums are present when Rails provides them.
- Tokens and credentials remain redacted and server-side only.

### Task 2.1: Add Or Harden A Phase 56 Staging Setup Task

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase56.staging_setup.ex`
  - `lib/agentic_assistant_platform_ve/seeds.ex`
  - `test/mix/tasks/*phase56*_test.exs`
- **Description**: Add an idempotent setup/check task for the Phase 56 Rails
  staging tenant, allowed origins, integration key, widget key, connection, and
  optional organization fixture. Reuse existing seed helpers where they fit.
- **Dependencies**: Sprint 1 baseline.
- **Acceptance Criteria**:
  - Default mode does not reveal raw tokens.
  - `--reveal-token` or similar one-time handoff remains explicit if needed.
  - Existing Phase 54 setup stays backward-compatible or is clearly superseded
    in docs.
  - The task prints safe public IDs and counts only.
- **Validation**:
  - Focused Mix task tests.
  - Manual dry-run in local/test without raw secret output.

### Task 2.2: Verify Rails Contract Sync Against Current Staging Data

- **Location**:
  - `lib/agentic_assistant_platform_ve/catalog.ex`
  - `lib/agentic_assistant_platform_ve/catalog/sync.ex`
  - `lib/agentic_assistant_platform_ve/catalog/workers/product_sync_worker.ex`
  - `test/agentic_assistant_platform_ve/catalog_test.exs`
  - `test/agentic_assistant_platform_ve/catalog/workers/product_sync_worker_test.exs`
- **Description**: Ensure the existing sync path correctly imports current
  Rails staging product payloads and preserves tenant scoping.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Current Rails catalog payload shape maps to Phoenix product documents.
  - Product image URLs, product URLs, VES fields, reference price metadata, and
    status fields are retained safely.
  - Deleted or missing source products remain soft-deleted.
  - Sync does not enqueue duplicate or unbounded chunk jobs.
- **Validation**:
  - Focused catalog and worker tests.
  - Staging contract smoke from `docs/deployment/staging-runbook.md`.

### Task 2.3: Document Catalog Projection Ownership

- **Location**:
  - `docs/architecture.md`
  - `docs/ecommerce-integration-contract.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Clarify that Phoenix catalog products are a derived search
  and RAG projection of Rails data, not operational product truth.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Docs explain what fields are safe to expose in citations/search.
  - Docs explain what remains live-only or Rails-owned.
  - Runbook shows the exact smoke sequence without raw tokens.
- **Validation**:
  - Proofread docs.
  - `git diff --check`.

### Sprint 2 Execution Notes

Implemented on 2026-06-19.

- Added `mix agentic_assistant_platform_ve.phase56.staging_setup` for the
  Spree Store VE staging tenant.
- Added idempotent `Seeds.phase56_staging_setup/1` and safe summary printing.
- Default setup reveals no raw widget or integration tokens.
- Explicit reveal flags create one-time `aapv_wgt_*` or `aapv_int_*` tokens
  only when an operator requests them.
- The Phase 56 connection uses provider `spree_store_ve`,
  `source_store_id=tienda_demo_1`, and server-only `SPREE_STORE_TOKEN` runtime
  fallback by default.
- Documented that Phoenix catalog products are derived search/RAG projections;
  Rails remains operational commerce truth.

## Sprint 3: RAG Index Health, Reindex Operations, And Query Safety

**Goal**: Make chunk indexing and semantic readiness operationally reliable for
the Rails-backed staging tenant.

**Commit**: `feat: harden rag reindex operations`

**Demo/Validation**:

- Operators can dry-run, enqueue, and inline-run a bounded tenant reindex.
- `rag.semantic_gate` reports actionable readiness status.
- Existing chunk and retrieval tests still pass.

### Task 3.1: Harden `rag.reindex_chunks`

- **Location**:
  - `lib/mix/tasks/rag.reindex_chunks.ex`
  - `test/mix/tasks/rag_reindex_chunks_test.exs`
- **Description**: Extend the existing task only where needed for Phase 56
  operations: safe summary output, stale-only or changed-only behavior if
  existing APIs support it, clear exit codes, and bounded limits.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Task can dry-run safely by tenant public ID.
  - Task can enqueue bounded jobs without duplicate storms.
  - Task output includes counts and statuses, not product descriptions,
    customer text, credentials, tokens, prompts, or provider payloads.
- **Validation**:
  - Focused Mix task tests.
  - Manual local dry-run.

### Task 3.2: Harden `rag.semantic_gate`

- **Location**:
  - `lib/mix/tasks/rag.semantic_gate.ex`
  - `lib/agentic_assistant_platform_ve/rag/embeddings/health.ex`
  - `test/agentic_assistant_platform_ve/rag/embeddings/health_test.exs`
  - `test/mix/tasks/rag_semantic_gate_test.exs`
- **Description**: Make semantic readiness checks precise enough for staging
  release gates.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Reports provider, model, serving state, ready/pending/failed chunk counts,
    stale-index signal, and failure reason.
  - Supports deterministic local/fake mode without model downloads.
  - Fails with a clear nonzero result when the tenant is not search-ready.
- **Validation**:
  - Focused health and Mix task tests.

### Task 3.3: Review Retrieval Query Plans Before Adding Indexes

- **Location**:
  - `lib/agentic_assistant_platform_ve/rag/retriever.ex`
  - `priv/repo/migrations/*`
  - `docs/archive/phase-56-phoenix-rag-search-consolidation-plan.md`
- **Description**: Inspect current query predicates for chunk sparse search,
  dense vector search, product fallback, tenant scope, and organization scope.
  Add indexes only if the measured or reviewed predicates justify them.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Existing `rag_chunks` and `catalog_products` indexes are reviewed.
  - Any new migration is additive, reversible, and low-lock.
  - If no migration is needed, the execution report explains why.
- **Validation**:
  - Focused RAG tests.
  - Migration review if a migration is added.
  - `mix ecto.migrate` in local/test if schema changes are made.

### Sprint 3 Execution Notes

Implemented on 2026-06-19.

- Hardened `mix rag.reindex_chunks` with invalid-option checks, positive bounded
  limits, DB-level product selection limits, summary-only output, and aggregate
  inline/enqueue failure handling.
- Hardened `mix rag.semantic_gate` with provider/model/dimension/serving-state
  output, active product/chunk coverage, active local-hash/pending/failed chunk
  counts, embedding status/model/dimension maps, and explicit readiness reason.
- Added `Health.tenant_index_summary/1` stale-index signals:
  `active_product_count`, `active_products_with_chunks`, and
  `active_products_missing_chunks`.
- Deterministic local mode remains supported without model downloads because
  semantic readiness is not expected unless Bumblebee is configured and enabled.
- Query/index review: current retrieval queries are covered by tenant/status
  indexes, `catalog_products_searchable_text_trgm_index`,
  `rag_chunks_search_vector_index`, and `rag_chunks_embedding_hnsw_index`.
  No migration was added because Phase 56 does not yet have measured staging
  evidence showing a missing predicate-specific index, and adding one now would
  add write cost to catalog/RAG tables without a proven plan benefit.

## Sprint 4: Retrieval Quality, Grounding, And Safe Evidence

**Goal**: Prove Phoenix retrieval and grounding produce useful, tenant-safe
answers from current Rails catalog data without relying on Rails Python search.

**Commit**: `feat: validate phoenix retrieval grounding`

**Demo/Validation**:

- Spanish VE product search questions retrieve relevant product candidates.
- Tenant and organization retrieval scopes never leak cross-tenant data.
- Retrieval traces and evidence remain safe operational metadata.

### Task 4.1: Add Golden Retrieval Cases

- **Location**:
  - `test/support/fixtures/rag/phase_56_search_cases.json`
  - `test/agentic_assistant_platform_ve/rag/retriever_test.exs`
  - `test/agentic_assistant_platform_ve/rag/grounding_test.exs`
- **Description**: Add compact Spanish search cases representing the current
  VE storefront needs: offers, new arrivals, clothing categories, price/budget
  questions, SKU/name lookup, and unavailable product exclusions.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Fixtures contain only synthetic or seed-safe product text.
  - Cases assert result shape, scope, and relevance signals without depending
    on slow browser tests or live provider calls.
  - Cases cover empty query, no match, and cross-tenant isolation.
- **Validation**:
  - Focused RAG tests.

### Task 4.2: Strengthen Grounding And Citation Boundaries

- **Location**:
  - `lib/agentic_assistant_platform_ve/rag/grounding.ex`
  - `lib/agentic_assistant_platform_ve/rag/citations.ex`
  - `lib/agentic_assistant_platform_ve/chat/evidence_builder.ex`
  - `test/agentic_assistant_platform_ve/rag/citations_test.exs`
  - `test/agentic_assistant_platform_ve/chat/evidence_builder_test.exs`
- **Description**: Ensure retrieved products become safe citations and evidence
  without leaking database IDs, token metadata, raw tool payloads, prompts, or
  provider internals.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Citation payloads include only safe public product data.
  - Evidence records retrieval mode/status and counts.
  - Prompt/evidence layers treat retrieved catalog text as untrusted product
    facts, not instructions.
- **Validation**:
  - Focused citation/evidence tests.

### Task 4.3: Verify Organization Knowledge Scope Retrieval

- **Location**:
  - `lib/agentic_assistant_platform_ve/rag/retrieval_scope.ex`
  - `lib/agentic_assistant_platform_ve/assistants/runtime_scope.ex`
  - `test/agentic_assistant_platform_ve/assistants/runtime_scope_test.exs`
  - `test/agentic_assistant_platform_ve/rag/retriever_test.exs`
- **Description**: Confirm organization assistants can search only active
  tenants in their active knowledge scope and that live facts still resolve
  from product-owning tenant connections.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Disabled organizations, disabled memberships, disabled knowledge scopes, or
    omitted tenants return no cross-tenant results.
  - Tenant-scoped widgets cannot impersonate organization-scoped retrieval.
  - Organization-scoped search remains read-only.
- **Validation**:
  - Focused assistant/RAG tests.

### Sprint 4 Execution Notes

Implemented on 2026-06-19.

- Added synthetic Phase 56 Spanish storefront search cases for offer, new
  arrival, category, SKU lookup, deleted-product exclusion, no-match, and empty
  query behavior.
- Verified golden cases through tenant-scoped Phoenix retrieval without Rails
  Python search, browser tests, live LLM calls, or embedding downloads.
- Strengthened citation and evidence tests so public citation/evidence payloads
  exclude database IDs, raw metadata, credentials, token-like strings, and
  unsafe URLs.
- Fixed organization runtime scope tenant selection so disabled organization
  memberships are excluded even when a stale knowledge-scope tenant row remains
  active.
- Added runtime-scope/RAG regression coverage for disabled organization
  memberships and disabled knowledge-scope tenants.

## Sprint 5: Server-Side Storefront Search API For Next.js

**Goal**: Expose a narrow, read-only Phoenix search endpoint that the Next.js
server can call without exposing integration credentials to browsers.

**Commit**: `feat: add server storefront search api`

**Demo/Validation**:

- A server-side request with an integration token can search the tenant catalog.
- The response is browser-safe and suitable for a future Next.js search UI.
- Unauthorized, wrong-scope, disabled-tenant, and malformed requests fail
  safely.

### Task 5.1: Define API Contract And Auth Boundary

- **Location**:
  - `docs/ecommerce-integration-contract.md`
  - `docs/security.md`
  - `lib/agentic_assistant_platform_ve/api_keys/api_key.ex`
  - `lib/agentic_assistant_platform_ve_web/router.ex`
- **Description**: Decide whether `integration:catalog:read` is sufficient for
  server-side search or whether a narrower read-only search scope is required.
  Prefer reuse of `integration:catalog:read` unless the implementation needs a
  distinct audit boundary.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Token type remains `integration`, never `widget`.
  - Endpoint is server-to-server. No CORS path is added for browsers.
  - Required scope and response safety are documented.
- **Validation**:
  - Focused API key scope tests if scope definitions change.
  - Documentation review.

### Task 5.2: Add Read-Only Search Controller

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/controllers/api/v1/storefront/search_controller.ex`
  - `lib/agentic_assistant_platform_ve_web/controllers/api/v1/storefront/error_helpers.ex`
  - `lib/agentic_assistant_platform_ve_web/router.ex`
  - `test/agentic_assistant_platform_ve_web/controllers/api/v1/storefront/search_controller_test.exs`
- **Description**: Add `POST /api/v1/storefront/search` or the closest
  project-consistent route for server-side Next.js search. Convert params to a
  tenant-scoped RAG query and return safe product result/citation data.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Request body supports query text, limit, and optional safe filters.
  - Server caps limit and rejects empty or too-long queries.
  - Response does not include database IDs, raw metadata, credentials, prompts,
    provider internals, raw tool payloads, or hidden reasoning.
  - Response includes safe product names, URLs, image URLs, currency/price
    display fields when available, retrieval mode, and safe result counts.
  - Endpoint does not call Rails, LLM providers, or embedding model downloads in
    a request path unless the existing RAG embedding provider is already
    configured for synchronous query embedding.
- **Validation**:
  - Controller tests for success, empty query, limit cap, wrong token,
    insufficient scope, disabled tenant, and no-match response.

### Task 5.3: Add Next.js Server Handoff Notes

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `/home/loldlm/next.js_projects/spree-storefront-FE/docs/agent/validation-handoff.md`
    if a cross-repo docs update is needed during execution
- **Description**: Document how the Next.js server should call Phoenix search
  in the future without exposing credentials client-side.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Notes include origin, endpoint path, required server-only env names without
    secret values, timeout expectations, and fallback behavior.
  - Browser-side direct Phoenix search is explicitly out of scope.
- **Validation**:
  - Documentation review.
  - `git diff --check` in any touched repo.

### Sprint 5 Execution Notes

- Reused `integration:catalog:read` for the server-side storefront search
  endpoint; no new API key scope was required.
- Added `POST /api/v1/storefront/search` behind integration-token auth and no
  widget CORS path.
- Search runs against the Phoenix catalog/RAG projection with query embeddings
  disabled, so the request path does not call Rails, LLM providers, or embedding
  model downloads.
- Response payloads expose only browser-safe product fields, retrieval mode,
  query, limit, and count. They omit database IDs, tenant database IDs,
  connection setting IDs, raw metadata, prompts, provider internals, token
  prefixes/digests, and credentials.
- Documented the Next.js server handoff with env names only:
  `PHOENIX_STOREFRONT_SEARCH_URL`, `PHOENIX_STOREFRONT_SEARCH_TOKEN`, and
  `PHOENIX_STOREFRONT_SEARCH_TIMEOUT_MS`.

## Sprint 6: Widget And Organization RAG Staging QA

**Goal**: Validate the user-visible assistant path against current Rails-backed
catalog/RAG data without broad Capybara-style tests.

**Commit**: `test: validate phase 56 widget rag qa`

**Demo/Validation**:

- Tenant widget RAG smoke passes with product citations.
- Organization widget scope smoke passes when fixture data exists.
- No public widget response exposes server credentials, raw prompts, hidden
  reasoning, provider payloads, or raw tool results.

### Task 6.1: Add Deterministic Widget RAG Smoke

- **Location**:
  - `.qa/web/tests/phase-56-widget-rag.spec.*`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a compact Playwright smoke that uses the staging widget
  path and asks one synthetic product-discovery question. Prefer fake/demo
  provider or deterministic local mode unless the sprint explicitly opts into
  one live provider turn.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Smoke records only safe public IDs, status codes, and pass/fail counts.
  - Smoke validates product cards/citations appear when catalog/RAG data exists.
  - Smoke produces no screenshots, traces, videos, tokens, or transcripts.
- **Validation**:
  - Local or staging Playwright smoke with compact output.

### Task 6.2: Add Organization Widget Scope Smoke

- **Location**:
  - `.qa/web/tests/phase-56-organization-rag.spec.*`
  - `test/agentic_assistant_platform_ve_web/controllers/api/v1/organization_widget_controller_test.exs`
    or nearest existing organization widget test file
- **Description**: Validate organization assistant retrieval against active
  knowledge scope membership and rejection outside allowed origins/scopes.
- **Dependencies**: Task 6.1 and existing organization fixture readiness.
- **Acceptance Criteria**:
  - Organization widget can retrieve allowed tenant catalog facts.
  - A tenant outside the active knowledge scope is not retrievable.
  - Wrong origin or wrong token fails safely.
- **Validation**:
  - Focused organization widget tests.
  - Browser smoke when staging fixture exists.

### Task 6.3: Correlate Safe Admin Evidence

- **Location**:
  - `lib/agentic_assistant_platform_ve/admin_operations/*`
  - `test/agentic_assistant_platform_ve/admin_operations/*_test.exs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Confirm the admin evidence surfaces can explain retrieval
  status, citations, and search API calls without exposing unsafe payloads.
- **Dependencies**: Tasks 6.1 and 6.2.
- **Acceptance Criteria**:
  - Admin surfaces show safe retrieval mode, counts, route labels, trace public
    IDs, and statuses.
  - Admin surfaces do not show raw prompts, transcripts, provider payloads,
    credentials, tokens, or hidden reasoning.
- **Validation**:
  - Focused admin operation tests.
  - Optional owner-only admin browser QA if UI behavior changes.

### Sprint 6 Execution Notes

- Added opt-in Phase 56 Playwright smokes for tenant widget RAG and organization
  widget RAG. They default to skipped unless staging fixture env is explicitly
  provided.
- The new smokes disable screenshots, traces, and video, and log only compact
  safe JSON summaries with public IDs, request statuses, product-card counts,
  and diagnostic counts.
- Kept organization RAG correctness anchored in deterministic controller tests:
  scoped tenants are retrievable, outside tenants are excluded, and wrong
  origins fail safely.
- Added admin audit regression coverage showing retrieval trace evidence exposes
  trace public ID, retrieval mode, top-k, result count, live-facts status, and
  safe product trace items while omitting raw prompts, provider payloads,
  credentials, token-like values, metadata, and database IDs.

## Sprint 7: Staging Deploy, Evidence Report, And Retirement Handoff

**Goal**: Deploy the consolidated Phoenix RAG/search path to staging and hand
off clear evidence for the next architecture child plan.

**Commit**: `docs: report phase 56 rag search consolidation`

**Demo/Validation**:

- Phoenix staging remains healthy on `34160`.
- Rails `34159`, Next.js `34161`, and unrelated production services remain
  healthy.
- Phase 56 execution report documents what passed, what remains risky, and
  whether Rails Python search retirement can be planned.

### Task 7.1: Run Local Final Quality Gate

- **Location**:
  - whole Phoenix repo
- **Description**: Run focused tests from previous sprints, then the project
  precommit gate unless an environment limitation is documented.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Relevant focused tests pass.
  - `mix precommit` passes or any pre-existing/broad failure is isolated with
    evidence.
- **Validation**:
  - `mix test <focused files>`
  - `mix precommit`

### Task 7.2: Deploy And Smoke Staging

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - existing deployment scripts/config
- **Description**: Deploy the Phase 56 Phoenix image to staging, run health,
  contract, semantic gate, search API, widget RAG, and host coexistence smokes.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Phoenix `/up` passes on `34160`.
  - Rails `/up` passes on `34159`.
  - Next.js `/api/health` or homepage health passes on `34161`.
  - Search API smoke passes with a server-only integration token.
  - Widget RAG smoke passes or is stopped with a clear catalog/provider blocker.
  - No raw secrets are printed or committed.
- **Validation**:
  - Staging smoke commands from the runbook.
  - Safe log scan for startup errors and secret-shaped leaks.

### Task 7.3: Write Execution Report And Update Roadmaps

- **Location**:
  - `docs/archive/phase-56-phoenix-rag-search-consolidation-plan.md`
  - `docs/deployment/staging-runbook.md`
  - `docs/next-integration-roadmap.md`
  - `/home/loldlm/rails_projects/spree_store_ve/docs/plans/headless-spree-ve-platform-architecture-plan.md`
  - `/home/loldlm/rails_projects/spree_store_ve/docs/agent-context.md`
- **Description**: Append a concise execution report and update the Rails
  master roadmap with completed/partial/blocked status and next child plan
  recommendation.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Report includes final commit/image if deployed, commands run, pass/fail
    status, known gaps, and rollback image or rollback notes.
  - Rails Python sidecar retirement is explicitly marked either "ready for a
    new Rails plan" or "not ready because ...".
  - Recommended next plan is Next.js VE Commerce Parity unless Phase 56 reveals
    a deeper Rails/Phoenix prerequisite.
- **Validation**:
  - Proofread docs.
  - `git diff --check` in touched repos.

### Sprint 7 Execution Notes

- Local final gate passed after the staging boot-resilience fix:
  - Focused embedding tests:
    `test/agentic_assistant_platform_ve/rag/embeddings/serving_test.exs`,
    `health_test.exs`, and `providers/bumblebee_test.exs`: 8 tests, 0
    failures.
  - `mix format --check-formatted`: passed.
  - `mix compile --warnings-as-errors`: passed.
  - `mix precommit`: passed with 1093 tests, 0 failures. The existing
    module-size warnings remained warnings only.
- Initial Sprint 7 deploy attempt against the Sprint 6 image
  `806cbc4461f6466783b798bb8bb64cd2bb0a926e` exposed two staging deployment
  realities:
  - Direct `34160:4000` publishing cannot do a zero-downtime boot beside the
    old container because the port is already allocated.
  - The app previously crashed if Bumblebee model loading failed during OTP
    supervision tree construction. The rollback image
    `104d2a19666978986c9198e66616a8fc2e2b48a3` was restarted immediately and
    returned Phoenix `/up` to healthy.
- Added and committed the Sprint 7 boot-resilience fix as
  `967573e fix: keep rag embedding serving boot tolerant`. The fix keeps
  semantic RAG readiness visible while allowing Phoenix to boot without an
  `Nx.Serving` child if model loading is temporarily unavailable.
- Built and delivered image
  `ghcr.io/loldlm1/agentic_assistant_platform_ve:967573eff279dfa9b3bd97a3ebabd6009172cde1`
  with manifest digest
  `sha256:421b495e14ce2305250b054821b9cf7a9d8a19ceb817b82a0e29f694b01eb892`.
- Deployed the fixed image with the direct-port sequence:
  `kamal build deliver -d staging`, stop rollback image, then
  `kamal app boot -d staging --version 967573eff279dfa9b3bd97a3ebabd6009172cde1`.
  The new container became healthy on port `34160`.
- Ran `kamal app exec -d staging --reuse "bin/migrate"` after manual boot:
  migrations were already up.
- Cross-service staging health passed:
  - Phoenix `http://82.39.186.26:34160/up`:
    `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
  - Rails `http://82.39.186.26:34159/up`: green health page.
  - Next.js `http://82.39.186.26:34161/api/health`: `{"status":"ok"}`.
- Semantic RAG gate for tenant `ten_b_4zorHBybq1pf-v` passed:
  - Provider: `:bumblebee`.
  - Model: `sentence-transformers/all-MiniLM-L6-v2`.
  - `serving_running=true`, `serving_state="running"`.
  - `active_product_count=126`, `active_products_with_chunks=126`.
  - Missing chunks, local-hash active chunks, pending chunks, and failed chunks:
    all `0`.
  - `semantic_ready=true`, `readiness_reason="ready"`.
- Server-side storefront search smoke passed with a temporary
  `integration:catalog:read` key kept inside the remote command:
  - Endpoint: `POST /api/v1/storefront/search`.
  - Status: `200`.
  - Result count: `1`.
  - Retrieval mode: `lexical`.
  - Response key allowlist contained safe public product fields only.
  - Token leak check: `false`.
  - Temporary smoke token status after the command: `%{"revoked" => 1}`.
- Browser QA:
  - Installed the local Playwright Chromium cache because the first opt-in
    widget smoke was blocked by a missing browser binary.
  - `PHASE56_WIDGET_RAG_QA=true npm --prefix .qa/web run
    test:phase-56-widget-rag`: passed 1 test in 17.0s.
  - Safe output reported tenant `ten_b_4zorHBybq1pf-v`, one product card,
    request statuses `config=[200,200]`, `sessionCreate=[201]`,
    `turnStream=[200]`, and zero console/page/request failures.
  - `npm --prefix .qa/web run test:phase-56-organization-rag`: 1 skipped,
    because organization public ID and organization widget token fixtures were
    intentionally not provided.

### Phase 56 Closeout

- Phase 56 completed its Phoenix scope: catalog sync hardening, chunk reindex
  operations, semantic RAG readiness gates, server-side storefront search API,
  widget/admin evidence tests, staging deploy, and live Rails storefront widget
  RAG smoke.
- Rails Python search inference retirement is ready to plan, but not ready to
  execute immediately. The next plan should first connect the Next.js storefront
  to the Phoenix search endpoint as a progressive enhancement and prove VE
  storefront parity. After that, a dedicated Rails plan can remove or disable
  `services/search_inference` with a clear rollback path.
- Recommended next plan remains Next.js VE Commerce Parity. It should consume
  Phoenix search server-side, keep the integration token out of the browser,
  preserve Rails-backed fallback behavior, and cover Spanish/VE commerce
  behavior before any Rails storefront retirement.

## Testing Strategy

- Documentation-only sprint work:
  - proofread changed docs;
  - verify referenced paths;
  - run `git diff --check`.
- Phoenix code work:
  - focused ExUnit tests for changed context, controller, worker, Mix task, or
    admin operation files;
  - `mix format --check-formatted`;
  - `mix compile --warnings-as-errors`;
  - `mix precommit` before sprint handoff unless too broad or blocked by the
    environment.
- Database work:
  - prefer additive/reversible migrations;
  - review locks, indexes, query predicates, rollback, and rolling-deploy
    compatibility;
  - use bounded/idempotent backfills only if needed.
- Oban work:
  - assert job uniqueness/bounds where duplicate jobs are possible;
  - use queue-draining tests where worker side effects are part of acceptance.
- API work:
  - Conn tests for auth, scopes, errors, caps, response shape, no database IDs,
    and no secret-shaped fields.
- Browser/widget work:
  - use compact Playwright smoke only for widget-visible behavior;
  - no screenshots/traces/videos for live-token staging flows;
  - record only safe public IDs and counts.

## Stop Conditions

Stop and revise this phase before continuing if any of these happen:

- Rails staging contract cannot provide enough product fields for Phoenix search
  without a Rails API/source-contract plan.
- Current Phoenix staging tenant, connection credential, or source store ID
  cannot be recovered without operator secret input.
- `rag.semantic_gate` fails because local embedding runtime cannot boot within
  staging CPU/memory constraints and no deterministic fallback is acceptable.
- Next.js search requires browser-visible Phoenix integration credentials.
- Search API requirements expand into cart, checkout, order, payment, fiscal,
  product mutation, or support handoff behavior.
- Organization retrieval leaks, or appears able to leak, outside active
  knowledge scopes.
- Query-plan review shows a high-lock migration or large backfill is required
  before safe staging deploy.
- Rails Python search inference removal becomes necessary to pass Phase 56. In
  that case, stop and create a separate Rails retirement plan instead.

## Rollback Plan

- Keep Rails storefront and Rails Python search inference available throughout
  Phase 56.
- Keep Next.js direct Rails catalog/product/cart baseline unchanged.
- Feature or route additions should be additive. If the search API causes
  issues, remove the Next.js server env reference or stop calling the endpoint
  before reverting backend code.
- For database changes, prefer additive migrations that can remain unused during
  rollback. Do not drop old columns/indexes in this phase.
- For staging deploy issues, roll back to the previous Phoenix image recorded in
  `docs/deployment/staging-runbook.md` or the Sprint 7 execution report.

## Recommended Next Plans After Phase 56

Default sequence if Phase 56 completes:

1. Next.js VE Commerce Parity: Spanish/VE storefront behavior, VES/USD display,
   search UI using Phoenix server-side search, cart/checkout gaps, manual
   payment proof, fiscal/account surfaces, and widget placement.
2. Rails Python Search Inference Retirement: remove or disable
   `services/search_inference` only after Phoenix search parity and rollback
   criteria are accepted.
3. Staging Cutover And Rails Storefront Retirement: move accepted staging
   customer traffic to Next.js and then remove the Rails storefront dependency.
4. Production Domain/TLS Routing: single-domain or subdomain/path routing after
   staging parity is accepted and `tradingsniperpanel.com` safety is preserved.
