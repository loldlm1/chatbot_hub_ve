# Plan: Phase 10 Chunked RAG And Local Semantic Embeddings

**Generated**: 2026-05-09
**Estimated Complexity**: High
**Status**: Implemented

## Overview

Phase 10 upgrades product retrieval from product-level search to chunk-level RAG while keeping the retrieval layer inside Phoenix, Elixir, and PostgreSQL.

The goal is to reduce OpenRouter prompt tokens, latency, hallucinations, repeated tool calls, and cost per conversation by retrieving only the most relevant product chunks before final answer generation. OpenRouter remains the final reasoning/generation step. Phoenix/Postgres handle normalization, chunking, embeddings, indexing, sparse search, caching, scoring, and prompt context construction.

This phase focuses on product chunks only. The schema should be ready for future `faq`, `policy`, and `document` sources, but Phase 10 should only populate `source_type = "catalog_product"`.

## Implementation Notes

- Added `rag_chunks` with tenant/source uniqueness, content hashes, 384-dimensional vectors, generated full-text search vectors, GIN search index, and HNSW cosine index.
- Added product chunking for identity, description, and commerce chunks.
- Added chunk indexing through `ChatbotHubVe.RAG.Chunks` and `ProductChunkIndexWorker`.
- Added Bumblebee/Nx/EXLA provider support behind the existing embedding behaviour, disabled by default.
- Kept `LocalHash` as the deterministic default for tests and local low-friction development.
- Added chunk-first dense plus sparse retrieval with weighted scoring and product-document fallback.
- Added tenant-safe ETS retrieval cache with conservative TTL and chunk-index versioning.
- Added manual benchmark and reindex tasks:
  - `mix rag.embedding_benchmark`
  - `mix rag.reindex_chunks`

## Key Explanations

### What `rag_chunks` Solves

`catalog_products` stores one row per product. That is good for sync and catalog ownership, but it is too coarse for retrieval. A user question often matches one piece of a product, such as material, size, category, description, SKU, availability, or usage context.

`rag_chunks` stores smaller searchable units derived from product data:

- Each chunk has its own content hash, embedding, full-text vector, metadata, and source link.
- Retrieval can rank exact product facts instead of whole product rows.
- The LLM receives only compact relevant chunks, not large product records.
- Reindexing can skip unchanged chunks by hash.
- Future FAQs, policies, and documents can use the same retrieval path without changing chat flow.

### Why Conservative Product Chunking First

The first version should avoid tokenizer-heavy splitting. Product records are already structured, so a conservative splitter can create one to three clean chunks per product:

- Identity chunk: name, SKU, slug, categories, tags.
- Description chunk: description and searchable text.
- Commerce chunk: options, purchasable status, stock flag, price range, URL, and metadata safe fields.

This is enough to improve retrieval quality without overbuilding a document-ingestion system. Tokenizer-based splitting and overlap windows can come later when we add long FAQs, policies, or documents.

### Local Embedding Runtime Expectation

The target runtime is local Elixir-native embedding with Nx, Bumblebee, and EXLA. A Ryzen 9950X should be strong enough for lightweight CPU embeddings, especially for background batched indexing and single-query embedding after warmup. The risks are model load time, first EXLA compilation latency, memory use, and exact model compatibility. Phase 10 should include a benchmark task and keep `LocalHash` as deterministic test fallback.

## Planning References

- Bumblebee text embeddings: `https://hexdocs.pm/bumblebee/Bumblebee.Text.html`
- Bumblebee RAG example: `https://hexdocs.pm/bumblebee/llms_rag.html`
- Current retrieval implementation:
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `lib/chatbot_hub_ve/rag/embeddings.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/providers/local_hash.ex`
  - `lib/chatbot_hub_ve/rag/workers/product_embedding_worker.ex`
- Current catalog read model:
  - `lib/chatbot_hub_ve/catalog/product_document.ex`

## Key Decisions

- Product chunks only in Phase 10.
- Generic chunk schema from day one with `source_type` and `source_id`.
- Use `tenant_id`, not `store_id`, for project-wide tenant isolation.
- Keep `catalog_products.embedding` as legacy/rebuildable compatibility during transition.
- Make `rag_chunks` the primary retrieval source after backfill.
- Use Postgres `tsvector` for sparse search.
- Use `pgvector` 384-dimensional vectors with cosine distance.
- Add HNSW vector index for chunk embeddings.
- Add GIN index for chunk full-text search.
- Add Nx, Bumblebee, EXLA, and required support dependencies.
- Prefer `sentence-transformers/all-MiniLM-L6-v2` if it works cleanly through Bumblebee.
- Use a Bumblebee-documented lightweight fallback such as `thenlper/gte-small` if MiniLM compatibility or output shape is problematic.
- Keep `LocalHash` as deterministic test fallback, not production semantic retrieval.
- Use Oban for chunk indexing and reindexing.
- Include ETS retrieval cache as a simple first cache.
- Defer Broadway/GenStage until ingestion volume proves Oban is not enough.
- Use weighted hybrid scoring:
  - `0.55` dense vector score
  - `0.30` Postgres full-text score
  - `0.10` product business score
  - `0.05` freshness/stock score

## Non-Goals

- No Python embedding service.
- No external ML microservice.
- No custom vector database.
- No reranker model.
- No FAQ/policy/document ingestion beyond schema readiness.
- No Broadway/GenStage pipeline in this phase.
- No admin UI for reindexing in this phase.
- No OpenRouter embedding calls.

## Prerequisites

- Phase 7 RAG foundation is complete.
- Phase 8 OpenRouter final generation is complete.
- Phase 9 context compaction is complete.
- PostgreSQL extensions include `pgvector`, `pg_trgm`, and support for full-text search.
- Product catalog sync is already available.

## Sprint 1: Dependencies And Local Embedding Serving

**Goal**: Add a real local semantic embedding provider behind the existing embedding behaviour.

**Demo/Validation**:

- The app can boot with Bumblebee embedding disabled by default in tests.
- A configured local embedding serving can embed a small batch.
- `LocalHash` remains available for deterministic tests.

### Task 1.1: Add ML Dependencies

- **Location**:
  - `mix.exs`
  - `mix.lock`
- **Description**: Add Nx, Bumblebee, EXLA, and any required support dependency after verifying compatible Hex versions.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Dependencies compile in dev/test.
  - Existing tests can still use `LocalHash` without downloading a model.
  - Dependency changes are documented in README/config.
- **Validation**:
  - `mix deps.get`
  - `mix compile --warnings-as-errors`

### Task 1.2: Add Bumblebee Embedding Provider

- **Location**:
  - `lib/chatbot_hub_ve/rag/embeddings/providers/bumblebee.ex`
  - `test/chatbot_hub_ve/rag/embeddings/providers/bumblebee_test.exs`
- **Description**: Implement the existing embedding provider behaviour using `Nx.Serving` and Bumblebee text embeddings.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Supports configured model repository, dimensions, sequence length, batch size, and EXLA compiler options.
  - Returns normalized Elixir float lists with exactly configured dimensions.
  - Maps load, serving, shape, timeout, and inference errors into existing embedding error structs.
  - Does not call external APIs at request time except allowed model download/setup behavior.
  - Tests use a fake serving or provider seam, not a real model download.
- **Validation**:
  - Unit tests for success, dimension mismatch, timeout, and invalid output.

### Task 1.3: Add Serving Supervision And Warmup

- **Location**:
  - `lib/chatbot_hub_ve/application.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/serving.ex`
  - `config/config.exs`
  - `config/runtime.exs`
- **Description**: Add optional supervised embedding serving with safe config defaults.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Serving starts only when provider is configured as `:bumblebee`.
  - Test environment keeps `LocalHash`.
  - Warmup is explicit and does not block normal test boot.
  - Config supports model ID, dimensions, backend/compiler, batch size, sequence length, and timeout.
  - First-run model download and compile behavior is documented.
- **Validation**:
  - Config tests or boot tests.
  - Manual smoke command with model enabled.

### Task 1.4: Add Embedding Benchmark Task

- **Location**:
  - `lib/mix/tasks/rag.embedding_benchmark.ex`
  - `README.md`
- **Description**: Add a manual benchmark for local embedding latency and throughput.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Reports cold/warm timing, batch size, dimensions, model, input count, and CPU backend.
  - Runs with `LocalHash` without model downloads.
  - Runs with Bumblebee only when explicitly configured.
- **Validation**:
  - `mix rag.embedding_benchmark --provider local`
  - Optional manual Bumblebee run on the Ryzen host.

## Sprint 2: RAG Chunk Data Model

**Goal**: Add a generic chunk read model for products now and future sources later.

**Demo/Validation**:

- Product chunks can be inserted, updated, skipped by hash, queried by tenant, and deleted/rebuilt.
- Indexes exist for tenant lookup, content hash, vector search, and full-text search.

### Task 2.1: Add `rag_chunks` Migration

- **Location**:
  - `priv/repo/migrations/*_create_rag_chunks.exs`
- **Description**: Create chunk storage for dense and sparse retrieval.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Fields include:
    - `tenant_id`
    - `catalog_product_id`
    - `source_type`
    - `source_id`
    - `chunk_key`
    - `chunk_kind`
    - `content`
    - `content_hash`
    - `metadata`
    - `embedding`
    - `embedding_status`
    - `embedding_model`
    - `embedding_dimensions`
    - `embedded_at`
    - `embedding_error`
    - `search_vector`
    - timestamps
  - `source_type` supports at least `catalog_product`.
  - `content_hash` is SHA-256 binary.
  - `embedding` uses vector size `384` for Phase 10.
  - Adds tenant/source uniqueness for idempotent upserts.
  - Adds HNSW cosine vector index.
  - Adds GIN full-text index.
  - Adds safe status constraints.
- **Validation**:
  - Migration review for locks, index creation, rollback, and extension assumptions.
  - `mix ecto.migrate`

### Task 2.2: Add `RAG.Chunk` Schema

- **Location**:
  - `lib/chatbot_hub_ve/rag/chunk.ex`
  - `test/chatbot_hub_ve/rag/chunk_test.exs`
- **Description**: Add schema and changesets for chunk records.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Validates tenant, source, chunk key, content, hash, status, dimensions, and metadata.
  - Enforces tenant ownership through context functions.
  - Rejects oversized content and unsafe source types.
- **Validation**:
  - Changeset tests.

### Task 2.3: Add Chunk Normalization And Hashing

- **Location**:
  - `lib/chatbot_hub_ve/rag/chunk_text.ex`
  - `test/chatbot_hub_ve/rag/chunk_text_test.exs`
- **Description**: Normalize chunk text and compute stable content hashes.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Normalizes whitespace and trims empty fields.
  - Produces stable SHA-256 hashes.
  - Excludes secrets/raw credentials from metadata/content.
  - Handles Spanish accents without destructive simplification.
- **Validation**:
  - Unit tests for stable hash, whitespace normalization, empty content, and secret exclusion.

## Sprint 3: Product Chunk Indexing

**Goal**: Build product chunks from catalog products and index them with Oban.

**Demo/Validation**:

- A product sync can produce chunk records.
- Unchanged product chunks are skipped by content hash.
- Changed products reindex only affected chunks.

### Task 3.1: Add Product Chunker

- **Location**:
  - `lib/chatbot_hub_ve/rag/chunkers/catalog_product.ex`
  - `test/chatbot_hub_ve/rag/chunkers/catalog_product_test.exs`
- **Description**: Convert a `Catalog.ProductDocument` into one to three product chunks.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Emits identity, description, and commerce chunks when content exists.
  - Each chunk has stable `chunk_key`, `chunk_kind`, content, hash, source IDs, and safe metadata.
  - Does not include raw integration credentials or unsafe metadata.
  - Keeps chunk content compact enough for prompt context.
- **Validation**:
  - Unit tests for full product, minimal product, unavailable product, and stable keys.

### Task 3.2: Add Chunk Upsert Context

- **Location**:
  - `lib/chatbot_hub_ve/rag/chunks.ex`
  - `test/chatbot_hub_ve/rag/chunks_test.exs`
- **Description**: Add tenant-scoped chunk upsert/list/delete functions.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Upserts chunks idempotently by tenant/source/chunk key.
  - Skips embedding regeneration when content hash, model, and dimensions are unchanged.
  - Marks changed/new chunks as pending.
  - Soft deletes or removes chunks for deleted/unavailable products according to catalog status.
  - Cross-tenant access fails at context level.
- **Validation**:
  - Context tests for insert, update, skip, delete, and tenant isolation.

### Task 3.3: Add Product Chunk Index Worker

- **Location**:
  - `lib/chatbot_hub_ve/rag/workers/product_chunk_index_worker.ex`
  - `test/chatbot_hub_ve/rag/workers/product_chunk_index_worker_test.exs`
- **Description**: Add an Oban worker to chunk and embed products.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Worker accepts `tenant_id` and `catalog_product_id`.
  - Uses Oban uniqueness to avoid duplicate jobs.
  - Uses configured embedding provider.
  - Retries transient embedding failures.
  - Cancels missing product jobs safely.
  - Stores embedding error metadata safely.
- **Validation**:
  - Worker tests with `LocalHash` and simulated errors.

### Task 3.4: Hook Chunk Indexing Into Product Sync

- **Location**:
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/catalog/sync.ex`
  - `test/chatbot_hub_ve/catalog_test.exs`
- **Description**: Enqueue chunk indexing after product insert/update when source content changes.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Product sync enqueues chunk indexing when product source checksum/searchable text changes.
  - Product sync does not enqueue duplicate work for unchanged products.
  - Failed chunk indexing does not fail the catalog sync transaction.
- **Validation**:
  - Catalog sync tests for enqueue/skip behavior.

## Sprint 4: Chunk Retrieval And Weighted Hybrid Scoring

**Goal**: Replace product-level retrieval with chunk-level dense plus sparse retrieval.

**Demo/Validation**:

- User query embedding retrieves semantically relevant chunks.
- Full-text search retrieves keyword/SKU/exact matches.
- Weighted merge returns product-backed citations and compact prompt text.

### Task 4.1: Add Full-Text Search Support

- **Location**:
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
- **Description**: Query `rag_chunks.search_vector` with Postgres full-text search.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Uses tenant-scoped full-text search.
  - Supports Spanish-friendly configuration or documented default.
  - Returns normalized sparse scores.
  - Falls back safely when query is not searchable.
- **Validation**:
  - Tests for SKU/name/category keyword matches and empty queries.

### Task 4.2: Add Dense Chunk Vector Search

- **Location**:
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
- **Description**: Query chunk embeddings using cosine distance.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Embeds user query once.
  - Searches only ready chunks for the current tenant.
  - Uses pgvector cosine distance and HNSW index.
  - Normalizes dense scores to `0.0..1.0`.
  - Handles embedding failure by using sparse-only retrieval.
- **Validation**:
  - Tests for vector results, embedding failure, and tenant isolation.

### Task 4.3: Add Weighted Hybrid Scorer

- **Location**:
  - `lib/chatbot_hub_ve/rag/scorer.ex`
  - `test/chatbot_hub_ve/rag/scorer_test.exs`
- **Description**: Merge dense, sparse, product business, and freshness/stock signals.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Uses initial weights:
    - `0.55` dense vector score
    - `0.30` full-text score
    - `0.10` product business score
    - `0.05` freshness/stock score
  - Deduplicates chunks by product when needed.
  - Keeps top chunks bounded by `top_k`.
  - Scores in-stock, purchasable, popular, and fresh products slightly higher without overriding relevance.
- **Validation**:
  - Unit tests for score math, deduplication, stock/freshness boosts, and deterministic ordering.

### Task 4.4: Update RAG Context And Citations For Chunks

- **Location**:
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/rag/citation.ex`
  - `lib/chatbot_hub_ve/rag/citations.ex`
  - `lib/chatbot_hub_ve/rag/product_result.ex`
  - `test/chatbot_hub_ve/rag/grounding_test.exs`
- **Description**: Build prompt context from chunks while keeping product citations browser-safe.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Prompt includes compact chunk content and citation keys.
  - Citations still expose product title, URL, image, price/stock when safe.
  - Retrieval traces store chunk keys and safe scores, not raw prompts.
  - Existing widget response metadata remains compatible.
- **Validation**:
  - Grounding and controller tests.

## Sprint 5: ETS Retrieval Cache

**Goal**: Add a simple in-node cache for exact/repeated retrieval work.

**Demo/Validation**:

- Repeated identical tenant/query requests can reuse bounded retrieval results.
- Cache can be disabled in config.
- Cache never crosses tenants.

### Task 5.1: Add Retrieval Cache Module

- **Location**:
  - `lib/chatbot_hub_ve/rag/cache.ex`
  - `test/chatbot_hub_ve/rag/cache_test.exs`
  - `lib/chatbot_hub_ve/application.ex`
- **Description**: Add ETS-backed retrieval cache with TTL and max entry controls.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Cache key includes tenant ID, redacted query hash, embedding model, chunk index version, and top_k.
  - Cache stores only safe bounded retrieval result structs or IDs.
  - TTL defaults are conservative.
  - Cache misses and stale entries fall back to normal retrieval.
  - Config can disable cache.
- **Validation**:
  - Unit tests for hit, miss, TTL expiry, tenant isolation, and disabled cache.

### Task 5.2: Add Cache Invalidation On Reindex

- **Location**:
  - `lib/chatbot_hub_ve/rag/chunks.ex`
  - `lib/chatbot_hub_ve/rag/cache.ex`
  - `test/chatbot_hub_ve/rag/cache_test.exs`
- **Description**: Bump a tenant chunk-index version when chunks change.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Reindexing invalidates old retrieval cache entries through versioned keys.
  - Invalidation does not scan/delete large ETS tables synchronously.
  - Tests prove changed chunks do not return stale retrieval.
- **Validation**:
  - Cache/version tests.

## Sprint 6: Documentation, Benchmarks, And Migration Path

**Goal**: Make the new RAG path operable and reversible.

**Demo/Validation**:

- Docs explain model setup, benchmark commands, chunk indexing, and rollback.
- Existing product retrieval can fall back if chunk retrieval is disabled.

### Task 6.1: Update RAG And LLM Docs

- **Location**:
  - `README.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/security.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document chunked RAG, local embeddings, cache policy, and security boundaries.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Docs explain `rag_chunks`.
  - Docs explain local model setup and CPU warmup.
  - Docs state OpenRouter is not used for embeddings.
  - Docs explain no raw secrets/prompts in chunks/traces/cache.
- **Validation**:
  - Documentation review.

### Task 6.2: Add Backfill/Reindex Task

- **Location**:
  - `lib/mix/tasks/rag.reindex_chunks.ex`
  - `test/mix/tasks/rag.reindex_chunks_test.exs`
- **Description**: Add a controlled way to enqueue chunk indexing for existing products.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Supports tenant ID/public ID filter.
  - Supports dry run.
  - Supports limit.
  - Enqueues Oban jobs without doing all embedding work inline.
  - Outputs safe counts only.
- **Validation**:
  - Mix task tests for dry run and enqueue mode.

### Task 6.3: Add Retrieval Quality Smoke Fixtures

- **Location**:
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
  - `test/support/fixtures/ecommerce_fixtures.ex`
- **Description**: Add small deterministic product fixtures that prove chunked retrieval improves relevant context.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Tests cover semantic-ish query, exact SKU query, category query, stock/freshness boost, and no-result query.
  - Tests keep provider deterministic by using `LocalHash` or a fake Bumblebee serving.
- **Validation**:
  - Focused RAG tests.

## Testing Strategy

- Dependency/serving:
  - `mix test test/chatbot_hub_ve/rag/embeddings/providers/bumblebee_test.exs`
- Chunk model/indexing:
  - `mix test test/chatbot_hub_ve/rag/chunk_test.exs`
  - `mix test test/chatbot_hub_ve/rag/chunkers/catalog_product_test.exs`
  - `mix test test/chatbot_hub_ve/rag/chunks_test.exs`
  - `mix test test/chatbot_hub_ve/rag/workers/product_chunk_index_worker_test.exs`
- Retrieval/scoring/cache:
  - `mix test test/chatbot_hub_ve/rag/retriever_test.exs`
  - `mix test test/chatbot_hub_ve/rag/scorer_test.exs`
  - `mix test test/chatbot_hub_ve/rag/cache_test.exs`
- Chat integration:
  - `mix test test/chatbot_hub_ve/rag/grounding_test.exs`
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- Final gate:
  - `mix precommit`

No automated test should require a real model download unless explicitly marked/manual. Real Bumblebee model checks belong to manual benchmark/smoke commands.

## Potential Risks And Gotchas

- **Model compatibility**: MiniLM may need specific pooling/output handling. Mitigate by validating with Bumblebee first and keeping a documented fallback model.
- **Cold-start latency**: EXLA compilation and model load can be slow. Mitigate with supervised serving, optional warmup, and benchmark docs.
- **CPU saturation**: Query-time embeddings can compete with Phoenix request work. Mitigate with bounded serving concurrency, small model, caching, and background batch indexing.
- **Dependency footprint**: Nx/Bumblebee/EXLA can increase compile and runtime footprint. Mitigate with explicit config and test fallback.
- **Index build locks**: HNSW/GIN indexes on large tables can be expensive. Mitigate with production-safe migration review and concurrent index strategy if needed.
- **Chunk explosion**: Too many chunks per product can increase disk and index cost. Mitigate with one to three chunks per product in Phase 10.
- **Stale cache**: Retrieval cache can serve stale chunks. Mitigate with versioned cache keys and conservative TTL.
- **Score overfitting**: Business boosts can bury relevance. Mitigate by keeping relevance weights dominant and adding deterministic scoring tests.
- **Tenant leakage**: Chunks and cache must be tenant-scoped. Mitigate with tenant ID in every query, index, cache key, context function, and test.

## Rollback Plan

- Keep `LocalHash` provider available.
- Keep old product-level retrieval path behind config until chunk retrieval is stable.
- Disable Bumblebee provider by config and use sparse/product retrieval if local serving is unstable.
- Disable ETS cache by config.
- Rebuild `rag_chunks` from catalog products because chunks are derived data.
- Keep OpenRouter prompt generation unchanged; only RAG context source changes.
