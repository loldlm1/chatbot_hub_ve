# Plan: Phase 7 RAG And Live Facts Foundation

**Generated**: 2026-05-08
**Estimated Complexity**: High

## Overview

Phase 7 grounds assistant responses in tenant-scoped product catalog data, safe product citations, local product embeddings, and bounded live e-commerce facts. It builds on the Phase 6 `ChatbotHubVe.LLM` boundary without replacing the fake chat provider or adding a real chat-completion provider.

This phase is RAG-focused:

- Retrieve relevant products from the hub-owned catalog read model.
- Generate and store product embeddings in the hub so retrieval is not dependent on an external store searcher.
- Store safe retrieval traces without raw prompts, raw provider payloads, or permanent full transcripts.
- Assemble grounded prompt context before the existing LLM request is made.
- Return safe product citations so a widget can point users to relevant products.
- Query live facts only through context-level functions that receive a runtime integration token explicitly.

This phase does not implement OpenRouter/Groq/OpenAI/Anthropic chat completions, streaming, cart actions, checkout actions, order mutation, admin credential screens, or durable LLM response jobs.

## Definitions

- **Grounding** means the trusted product facts inserted into the assistant prompt before generation. In this phase those facts come from `Catalog` product documents and, when explicitly available, e-commerce live facts.
- **Citation** means a browser-safe reference to the product facts used by the answer. For the widget this can include a citation key, product name, product URL, image URL, and confirmed price/availability when live facts are present. Citations are not cart actions. They can link the user to the product page, but add-to-cart or checkout behavior remains out of scope.
- **Live facts** are volatile commerce facts such as current stock, purchasability, availability, and current price. They are queried near answer time and are not treated as permanent catalog truth.

## Decisions

- Product retrieval comes first; policy retrieval stays deferred.
- Retrieve at most 5 products for prompt context and live-fact enrichment.
- Use PostgreSQL lexical/trigram retrieval immediately over `catalog_products.searchable_text`.
- Add embedding storage and embedding generation in this phase, not a separate Phase 7b.
- Use 384 embedding dimensions as the Phase 7 default because it matches the current Spree-side embedding size expectation, is disk-efficient for early tenant sizes, and is enough to prove the RAG pipeline for catalogs around several thousand products.
- Keep embedding dimensions configurable in app config, but treat the database vector column as fixed-size for this phase.
- Use a fake deterministic embedding provider by default for tests and development.
- Use a local Elixir-native embedding provider by default so Phase 7 has no embedding API token cost.
- Keep OpenRouter chat completion as Phase 8 so real assistant quality can improve after the RAG boundary is stable.
- Store only safe retrieval trace metadata: redacted or hashed query data, product references, scores, retrieval mode, live-facts status, and citation payloads.
- Do not call live facts automatically from widget traffic until server-side credential storage/admin operations are planned. Phase 7 live facts require an explicit runtime integration token passed to the context function.

## OpenRouter Note

OpenRouter is a good main-provider candidate because its chat completion endpoint uses an OpenAI-style request/response shape and bearer-token authentication. That makes it a cleaner first real chat-provider target than integrating several providers separately.

For Phase 7, OpenRouter is not required. The OpenRouter chat provider belongs in Phase 8 because it changes runtime secrets, model routing, provider error mapping, cost accounting, and production fallback rules.

## Prerequisites

- Phase 6 LLM Provider Boundary is complete.
- `pgvector`, `pg_trgm`, `pgcrypto`, and Oban migrations are already present.
- `catalog_products` already stores tenant-scoped product documents and `searchable_text`.
- `llm_attempts` already records safe LLM attempt metadata.
- `Ecommerce.live_facts/3` already exists behind the read-only e-commerce contract.
- No external embedding API key is required for Phase 7.

## Sprint 1: Catalog Grounding Data Model

**Goal**: Store the product fields and embedding fields needed for citations and vector retrieval.

**Demo/Validation**:

- A synced product stores a safe product URL.
- A product can have nullable 384-dimension embedding data.
- Existing catalog sync tests still pass.

### Task 1.1: Add Catalog Product Citation Fields

- **Location**:
  - `priv/repo/migrations/*_add_rag_fields_to_catalog_products.exs`
  - `lib/chatbot_hub_ve/catalog/product_document.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
  - `test/chatbot_hub_ve/catalog_test.exs`
- **Description**: Persist product URL and citation-ready product metadata from the e-commerce contract.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `catalog_products` has a nullable `url` field.
  - Product sync maps `ChatbotHubVe.Ecommerce.Product.url` into the catalog document.
  - Changesets validate URL length and keep the field optional.
  - Widget/API responses never expose database IDs through citation payloads.
- **Validation**:
  - Focused catalog tests for product URL persistence and tenant isolation.

### Task 1.2: Add Product Embedding Columns

- **Location**:
  - `priv/repo/migrations/*_add_rag_fields_to_catalog_products.exs`
  - `lib/chatbot_hub_ve/catalog/product_document.ex`
- **Description**: Add nullable vector storage and metadata for product embeddings.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `catalog_products.embedding` is nullable `vector(384)`.
  - Metadata fields include `embedding_model`, `embedding_dimensions`, `embedding_text_hash`, `embedded_at`, and `embedding_error`.
  - Existing `embedding_status` values remain `deferred`, `pending`, `ready`, and `failed`.
  - Embedding fields are optional so existing products do not require immediate backfill.
  - Migration rollback drops the new fields cleanly.
- **Validation**:
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`

### Task 1.3: Add RAG Retrieval Trace Table

- **Location**:
  - `priv/repo/migrations/*_create_rag_retrieval_traces.exs`
  - `lib/chatbot_hub_ve/rag/retrieval_trace.ex`
  - `lib/chatbot_hub_ve/rag/traces.ex`
  - `test/chatbot_hub_ve/rag/traces_test.exs`
- **Description**: Persist safe metadata for retrieval decisions and future debugging.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Table includes `public_id`, `tenant_id`, `chat_session_id`, `user_message_id`, nullable `assistant_message_id`, nullable `llm_attempt_id`, `query_hash`, nullable bounded `query_redacted`, `retrieval_mode`, `top_k`, `result_count`, `live_facts_status`, `items`, `metadata`, and timestamps.
  - `tenant_id`, `chat_session_id`, and `user_message_id` are indexed together.
  - `public_id` is unique and opaque, for example `rag_trace_...`.
  - `items` stores safe product references, scores, citation keys, and live-fact status only.
  - No raw prompt, raw provider request, raw provider response, raw widget token, raw integration token, or unredacted user message is stored.
- **Validation**:
  - Trace tests cover tenant scoping, sanitization, and no raw secret fields.

## Sprint 2: Product Retrieval

**Goal**: Retrieve relevant tenant-scoped product candidates from the catalog read model.

**Demo/Validation**:

- A query such as `zapatos rojos talla 39` returns up to 5 active products for the correct tenant.
- Deleted or cross-tenant products are not retrieved.

### Task 2.1: Add Product Search Result Structs

- **Location**:
  - `lib/chatbot_hub_ve/rag.ex`
  - `lib/chatbot_hub_ve/rag/query.ex`
  - `lib/chatbot_hub_ve/rag/product_result.ex`
  - `lib/chatbot_hub_ve/rag/citation.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `test/chatbot_hub_ve/rag/context_test.exs`
- **Description**: Define hub-owned RAG structs so `Chat`, `Catalog`, and `LLM` do not exchange raw Ecto schemas or provider-specific data.
- **Dependencies**: Sprint 1 can run in parallel.
- **Acceptance Criteria**:
  - Query struct stores tenant scope, redacted query text, query hash, and limits.
  - Product result struct stores product document reference, score, retrieval mode, and safe display fields.
  - Citation struct stores citation key, title, URL, image URL, and safe public metadata.
  - Context struct stores selected products, citations, live facts, trace public ID, and prompt-ready text.
- **Validation**:
  - Unit tests for struct normalization, URL omission, and safe citation payloads.

### Task 2.2: Add Lexical Catalog Retrieval

- **Location**:
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
- **Description**: Add tenant-scoped product retrieval using `searchable_text`, trigram similarity, exact SKU/slug/name boosts, and stable fallback ordering.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Retrieval requires `ChatbotHubVe.Tenants.Scope`.
  - Retrieval filters to `catalog_status == "active"`.
  - Retrieval excludes deleted/unavailable products unless explicitly requested by a trusted internal option.
  - Default `top_k` is 5.
  - Ranking combines text similarity, exact field matches, and optional popularity score without using floats for stored money.
  - Empty/too-short queries return an empty safe context rather than broad catalog dumps.
- **Validation**:
  - Tests cover tenant isolation, active/deleted filtering, SKU match, name match, description match, and stable result limits.

### Task 2.3: Add Citation Payload Builder

- **Location**:
  - `lib/chatbot_hub_ve/rag/citations.ex`
  - `test/chatbot_hub_ve/rag/citations_test.exs`
- **Description**: Convert selected products into browser-safe citation payloads.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Citation keys are local to the answer, such as `P1`, `P2`, `P3`.
  - Citation payloads include `key`, `title`, `url`, `image_url`, and source status when safe.
  - Payloads do not include database IDs, raw tenant IDs, raw connection setting IDs, tokens, provider internals, or unsafe metadata.
  - Missing product URLs are allowed; citation still includes title and key.
- **Validation**:
  - Tests cover full citation, missing URL, missing image, and unsafe metadata stripping.

## Sprint 3: Product Embeddings

**Goal**: Generate, store, and query product embeddings without depending on an external e-commerce store searcher.

**Demo/Validation**:

- A product can be embedded through a fake provider and marked `ready`.
- Retrieval can use vector results when both query and product embeddings are available.
- Retrieval falls back to lexical search when embeddings are unavailable.

### Task 3.1: Add Embedding Provider Boundary

- **Location**:
  - `lib/chatbot_hub_ve/rag/embeddings.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/provider.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/request.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/response.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/error.ex`
  - `test/chatbot_hub_ve/rag/embeddings/provider_test.exs`
- **Description**: Add an internal RAG embedding behaviour with app-owned request/response/error structs.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Provider callback supports batch text embedding.
  - Requests include tenant scope, model, expected dimensions, input hashes, and bounded text.
  - Responses include vectors, model, dimensions, provider name, and safe usage metadata.
  - Errors are typed as `:timeout`, `:rate_limited`, `:temporary_unavailable`, `:configuration_error`, `:invalid_request`, and `:invalid_response`.
  - Raw provider keys and raw provider payloads are not stored.
- **Validation**:
  - Unit tests for valid requests, dimension validation, and typed errors.

### Task 3.2: Add Local Elixir-Native Embedding Provider

- **Location**:
  - `lib/chatbot_hub_ve/rag/embeddings/providers/local_hash.ex`
  - `config/config.exs`
  - `config/test.exs`
  - `test/chatbot_hub_ve/rag/embeddings/providers/local_hash_test.exs`
- **Description**: Add a deterministic local Elixir-native embedding provider for zero-network development, tests, and the first budget-safe RAG baseline.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Returns deterministic 384-dimension vectors for the same text.
  - Supports typed simulated errors for tests.
  - Never calls network APIs or spends provider tokens.
  - Keeps output bounded and normalized enough for repeatable similarity tests.
- **Validation**:
  - Tests for determinism, dimensions, simulated errors, and no network dependency.

### Task 3.3: Keep OpenRouter Out Of Phase 7

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document OpenRouter as the Phase 8 chat-provider target, not a Phase 7 dependency.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Phase 7 implementation has no OpenRouter runtime dependency.
  - The roadmap names OpenRouter real LLM provider integration as Phase 8.
  - Provider docs still require internal `ChatbotHubVe.LLM` behaviours and no provider SDK leakage.
- **Validation**:
  - Documentation review.

### Task 3.4: Add Embedding Text Builder

- **Location**:
  - `lib/chatbot_hub_ve/rag/embeddings/product_text.ex`
  - `test/chatbot_hub_ve/rag/embeddings/product_text_test.exs`
- **Description**: Build stable embedding text from product fields.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Text includes product name, description, categories, tags, SKU, options, and relevant searchable fields.
  - Text excludes raw metadata keys not explicitly allowlisted.
  - Text is bounded by config.
  - Text hash changes only when embedding-relevant fields change.
- **Validation**:
  - Tests cover stable ordering, metadata stripping, length bounds, and hash changes.

### Task 3.5: Add Embedding Write And Refresh Functions

- **Location**:
  - `lib/chatbot_hub_ve/catalog.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/product_embeddings.ex`
  - `test/chatbot_hub_ve/rag/embeddings/product_embeddings_test.exs`
- **Description**: Add context functions to mark products pending, store vectors, and mark failures.
- **Dependencies**: Task 1.2, Task 3.1, Task 3.4.
- **Acceptance Criteria**:
  - All functions require tenant scope.
  - Product ownership is checked at context level.
  - Stored vectors must match configured dimensions.
  - Successful writes set `embedding_status`, `embedding_model`, `embedding_dimensions`, `embedding_text_hash`, `embedded_at`, and clear `embedding_error`.
  - Failed writes set `embedding_status` and a sanitized bounded error.
- **Validation**:
  - Tests cover success, failure, dimension mismatch, stale text hash, and cross-tenant rejection.

### Task 3.6: Add Embedding Oban Worker

- **Location**:
  - `lib/chatbot_hub_ve/rag/workers/product_embedding_worker.ex`
  - `test/chatbot_hub_ve/rag/workers/product_embedding_worker_test.exs`
  - `test/support/data_case.ex`
- **Description**: Generate product embeddings asynchronously through the existing Oban `embeddings` queue.
- **Dependencies**: Task 3.5.
- **Acceptance Criteria**:
  - Worker args use product ID plus tenant ID or product public-safe reference, then re-check tenant ownership before work.
  - Worker rebuilds embedding text at perform time.
  - Worker skips products whose text hash is already ready.
  - Worker retries transient embedding provider errors.
  - Worker cancels safely for missing/deleted/cross-tenant products.
  - Test suite uses Oban testing helpers and does not require external network.
- **Validation**:
  - Focused worker tests using `perform_job/2` or equivalent project Oban test helpers.

### Task 3.7: Add Vector Retrieval Fallback

- **Location**:
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
- **Description**: Use vector search when query embeddings and product embeddings are available, then fall back to lexical retrieval when they are not.
- **Dependencies**: Task 3.5.
- **Acceptance Criteria**:
  - Query embedding is generated only after basic message validation and redaction.
  - Vector search filters by tenant and active catalog status.
  - Vector search only considers `embedding_status == "ready"`.
  - Hybrid mode merges vector and lexical results into a single deduplicated top-5 list.
  - Embedding provider failure does not fail the chat path; retrieval falls back to lexical and records trace metadata.
- **Validation**:
  - Tests cover ready embeddings, missing embeddings, provider failure fallback, and deduplication.

## Sprint 4: Live Facts Enrichment

**Goal**: Enrich selected products with volatile store facts without mutating e-commerce systems.

**Demo/Validation**:

- A context-level call can retrieve top products and enrich them with live facts when a runtime integration token is provided.
- Without a runtime token, retrieval still works and records that live facts were skipped.

### Task 4.1: Add Live Facts Enricher

- **Location**:
  - `lib/chatbot_hub_ve/rag/live_facts.ex`
  - `test/chatbot_hub_ve/rag/live_facts_test.exs`
- **Description**: Query `Ecommerce.live_facts/3` for selected product IDs using an explicit runtime token.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Accepts tenant scope, selected product results, connection setting, runtime integration token, and options.
  - Enriches at most 5 products.
  - Calls e-commerce through `Ecommerce.build_connection/4` and `Ecommerce.live_facts/3`.
  - Does not persist raw integration tokens.
  - Maps e-commerce errors to safe live-facts statuses in the RAG context.
  - Never mutates cart, checkout, order, product, or support state.
- **Validation**:
  - Tests cover success, no token, inactive connection, provider failure, timeout, and tenant mismatch.

### Task 4.2: Merge Live Facts Into Citations

- **Location**:
  - `lib/chatbot_hub_ve/rag/citations.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `test/chatbot_hub_ve/rag/citations_test.exs`
- **Description**: Add confirmed volatile fields to citation payloads only when live facts are present.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Citations mark `facts_source` as `catalog`, `live_facts`, or `unavailable`.
  - Live price, currency, availability, purchasability, and stock status are included only when returned by live facts.
  - Missing live facts produce explicit metadata so the prompt instructs the assistant not to claim live values.
  - No raw provider response body is stored.
- **Validation**:
  - Tests cover live fact merge, partial facts, missing facts, and safe payload shape.

## Sprint 5: Prompt Grounding And Chat Integration

**Goal**: Feed retrieved product context into the existing assistant response lifecycle.

**Demo/Validation**:

- Widget message submission retrieves product context before the LLM request.
- The prompt contains safe product context and citation instructions.
- The fake provider can produce a deterministic grounded response for tests.

### Task 5.1: Add RAG Grounding Orchestrator

- **Location**:
  - `lib/chatbot_hub_ve/rag.ex`
  - `lib/chatbot_hub_ve/rag/grounding.ex`
  - `test/chatbot_hub_ve/rag/grounding_test.exs`
- **Description**: Build the product RAG context for a chat user message.
- **Dependencies**: Sprint 2, Sprint 3, Sprint 4.
- **Acceptance Criteria**:
  - Orchestrator accepts tenant scope, session, user message, and options.
  - It redacts/hashes the query before trace storage.
  - It retrieves top products, optionally enriches live facts, builds citations, and records a retrieval trace.
  - It returns safe prompt context plus trace/citation metadata.
  - It works without embeddings, without OpenRouter config, and without live-facts token.
- **Validation**:
  - Tests cover lexical-only, vector-enabled, embedding-provider failure, live-facts skipped, and trace creation.

### Task 5.2: Update Prompt Builder For Grounded Context

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Include RAG context in the system/user prompt while preserving bounded recent redacted messages.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Prompt includes selected product facts and citation keys.
  - Prompt instructs the assistant to cite products by key when recommending or answering about them.
  - Prompt distinguishes catalog facts from live facts.
  - Prompt explicitly forbids inventing stock, price, delivery, refund, guarantee, or policy facts.
  - Prompt respects `:llm` `max_input_characters`.
  - Prompt excludes raw tokens, provider keys, database IDs, and unsafe metadata.
- **Validation**:
  - Tests prove prompt bounds, citation instructions, no token leakage, and no live-fact claims when live facts are unavailable.

### Task 5.3: Wire RAG Into Chat Response Generation

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Call the RAG grounding orchestrator after storing the user message and before building the LLM request.
- **Dependencies**: Task 5.1, Task 5.2.
- **Acceptance Criteria**:
  - User message storage remains first.
  - RAG failures degrade safely to no grounded context unless the failure is a security/tenant mismatch.
  - LLM request metadata includes `retrieval_trace_public_id`, retrieval mode, and citation count.
  - Assistant message metadata stores safe grounding/citation data.
  - Retrieval trace is linked to assistant message and LLM attempt after success where practical.
- **Validation**:
  - Tests cover successful grounded response, retrieval fallback, assistant metadata, trace linkage, and provider failure with trace retained.

### Task 5.4: Improve Fake Provider Grounded Output

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/fake.ex`
  - `test/chatbot_hub_ve/llm/providers/fake_test.exs`
- **Description**: Make the fake provider deterministically acknowledge provided product context for tests.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - If grounded product context exists, fake provider references the first safe product/citation.
  - If no context exists, fake provider keeps the current generic safe response.
  - Fake provider still does not invent stock, price, shipping, refunds, guarantees, or policies.
  - Output remains deterministic and bounded.
- **Validation**:
  - Fake provider tests for grounded and ungrounded paths.

## Sprint 6: Widget Citation Response

**Goal**: Return safe product citations to browser widget callers.

**Demo/Validation**:

- `POST /api/v1/widget/sessions/:session_id/messages` returns an assistant response and safe grounding citations.
- Citations can include product links without exposing private IDs or secrets.

### Task 6.1: Add Safe Grounding JSON

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Include safe grounding/citation payloads in the widget message response.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Response exposes citations under `assistant_response.metadata.grounding` or a clearly named top-level `grounding` object.
  - Citation payloads include only browser-safe fields: key, title, URL, image URL, and safe live-fact fields.
  - Response does not expose retrieval trace database IDs, product database IDs, tenant database IDs, connection setting IDs, tokens, prompts, provider keys, or raw provider payloads.
  - If no products are found, grounding is empty and the assistant answer remains safe.
- **Validation**:
  - Controller tests cover successful citations, no citations, no product URL, and no sensitive fields.

### Task 6.2: Preserve Current Widget Error Semantics

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Ensure retrieval or embedding fallback does not introduce unsafe public errors.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - LLM failures still return safe `assistant_unavailable` errors.
  - Embedding provider failures do not expose provider internals.
  - Live-facts provider failures do not expose e-commerce internals.
  - Security/tenant mismatch failures still fail closed.
- **Validation**:
  - Controller tests for embedding failure fallback, live-facts failure fallback, and tenant mismatch.

## Sprint 7: Documentation And Roadmap Alignment

**Goal**: Keep project docs aligned with the new RAG boundary and the OpenRouter decision path.

**Demo/Validation**:

- Docs clearly explain what Phase 7 added and what remains future work.

### Task 7.1: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/ecommerce-integration-contract.md`
- **Description**: Document product RAG, citation safety, retrieval traces, embedding storage, and live-facts rules.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Architecture docs describe `RAG` as retrieval, embeddings, traces, and prompt context assembly.
  - Security docs state retrieval traces cannot store raw prompts/tokens/provider payloads.
  - E-commerce contract docs clarify live facts remain read-only and max product enrichment is bounded.
  - Docs state widget citations are browser-safe references, not cart/checkout actions.
- **Validation**:
  - Documentation review.

### Task 7.2: Update LLM Provider Evaluation

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Reflect OpenRouter as the recommended first real chat-provider candidate if the next phase changes from admin operations to provider integration.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Docs clearly state Phase 7 has no OpenRouter dependency.
  - Roadmap names OpenRouter Provider Integration as Phase 8.
  - Provider docs still require internal `ChatbotHubVe.LLM` behaviours and no provider SDK leakage.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Run focused tests while implementing each sprint:
  - `mix test test/chatbot_hub_ve/rag`
  - `mix test test/chatbot_hub_ve/catalog_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- Run migration checks for database changes:
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`
- Run final verification:
  - `mix precommit`

## Potential Risks And Gotchas

- **Embedding dimension lock-in**: `vector(384)` is intentionally fixed for Phase 7. Larger future models require a migration and re-embedding strategy.
- **Embedding quality ceiling**: The local hash provider is cost-free and deterministic, but it is not a neural semantic embedding model. Retrieval quality should be benchmarked before replacing it with a hosted or heavier local model.
- **Hot-path latency**: Embedding generation must stay out of the widget hot path. Chat retrieval can use ready embeddings, but product embedding refresh belongs in Oban.
- **Live facts credentials**: Widget traffic cannot call live facts unless a server-side runtime token is explicitly available. Automatic persisted credential use belongs to a later admin/operations phase.
- **Citation leakage**: Citations must not include database IDs, tenant IDs, connection setting IDs, raw external payloads, or unsafe metadata.
- **Unavailable products**: Retrieval must filter deleted/unavailable products by default so assistant answers do not recommend stale items.
- **Prompt bloat**: Product context must be compact and bounded. Top 5 results is the hard default for this phase.
- **Fake chat-provider quality**: The fake LLM provider proves data flow, not real answer quality. Real provider evaluation still needs Phase 8.
- **Policy questions**: Product RAG will not answer policy questions deeply until policy retrieval/sync is planned.

## Rollback Plan

- Disable embedding generation by setting the RAG embedding provider to fake or disabled.
- Fall back to lexical retrieval if vector retrieval fails.
- Disable live facts by omitting runtime integration token options.
- Remove widget citation exposure while keeping internal traces if public payload shape needs revision.
- Roll back Phase 7 migrations in reverse order if no production data depends on the new trace or embedding fields.
