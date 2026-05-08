# Plan: Phase 3 Read-Only E-Commerce Contract

**Generated**: 2026-05-08
**Estimated Complexity**: Medium

## Overview

Phase 3 adds the outbound provider boundary the hub will use to call custom e-commerce stores. The goal is not to store catalog data yet and not to expose new inbound hub callbacks. The goal is a framework-neutral, read-only contract with internal structs, typed errors, a `Req` HTTP client, and focused tests.

This phase keeps the implementation generic under `ChatbotHubVe.Ecommerce`. Later provider-specific modules can live under `ChatbotHubVe.EcommerceIntegrations`, such as a Spree Store VE adapter, without changing the hub-facing contract.

`live_facts` means volatile commerce facts that should be queried close to answer time instead of copied permanently into the hub read model. Examples are current stock, available quantity, current price, currency, purchasability, and availability. The endpoint uses `POST` only because the request can contain a structured product/SKU list; it remains read/query-only and must not mutate the commerce system.

## Decisions

- Implement only the hub outbound client for Phase 3.
- Keep server-to-server auth as `Authorization: Bearer <integration token>`.
- Include `POST /chatbot-hub/v1/live-facts` as a read-only query endpoint.
- Use generic `ChatbotHubVe.Ecommerce` modules first.
- Normalize provider payloads into internal structs in this phase.
- Do not persist tenant e-commerce connection settings yet.
- Use a runtime connection/config struct for base URL, token, and timeout inputs.
- Return typed errors from the client and adapter boundary.
- Update `docs/ecommerce-integration-contract.md` with concrete request/response examples.
- Keep profile responses limited to basic store metadata plus contract version for now.
- Include full pagination context for catalog pages so later sync/RAG/chat layers can reason about whether more products exist.
- Keep policy payloads simple because products are the main Phase 3 priority.

## Prerequisites

- Phase 1 Tenant Foundation is complete.
- Phase 2 Token And Access Boundary is complete.
- `Req`, `Mox`, and `Bypass` are already available in `mix.exs`.
- `TOKEN_DIGEST_SECRET` is configured for local/test execution.
- No database migration is expected for this phase.

## Sprint 1: Domain Boundary And Data Shapes

**Goal**: Define the e-commerce contract in hub-owned modules without tying the app to any specific store framework.

**Demo/Validation**:

- The project compiles with new domain structs and behaviours.
- Unit tests prove valid and invalid provider payloads normalize into expected internal shapes.
- No HTTP calls or database persistence are required yet.

### Task 1.1: Add E-Commerce Behaviour

- **Location**: `lib/chatbot_hub_ve/ecommerce/provider.ex`
- **Description**: Define the provider behaviour used by future clients/adapters.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Behaviour includes callbacks for health, profile, list products, get product, list policies, and live facts.
  - Callback return values use `{:ok, result}` and `{:error, typed_error}` tuples.
  - Callback signatures accept a connection/config input instead of raw tenant IDs.
- **Validation**:
  - `mix compile --warnings-as-errors`

### Task 1.2: Add Runtime Connection Struct

- **Location**: `lib/chatbot_hub_ve/ecommerce/connection.ex`
- **Description**: Add a server-only struct for outbound connection inputs such as tenant scope, base URL, integration token, timeout, and optional metadata.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Connection requires a trusted tenant scope or tenant identity input.
  - Base URL and integration token are explicit fields.
  - Token value is redacted from inspect output.
  - No connection settings are persisted to the database.
- **Validation**:
  - Unit tests assert inspect output does not include the raw token.

### Task 1.3: Add Typed Error Module

- **Location**: `lib/chatbot_hub_ve/ecommerce/error.ex`
- **Description**: Define typed client errors used by behaviours and HTTP client code.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Errors cover unauthorized, forbidden, not found, timeout, transport failure, bad status, invalid response, malformed payload, and unsupported contract version.
  - Errors are safe to log because they do not contain raw tokens or sensitive request payloads.
  - Error formatting is stable enough for tests.
- **Validation**:
  - Unit tests for representative error construction and redaction.

### Task 1.4: Add Contract Structs

- **Location**:
  - `lib/chatbot_hub_ve/ecommerce/health.ex`
  - `lib/chatbot_hub_ve/ecommerce/profile.ex`
  - `lib/chatbot_hub_ve/ecommerce/product.ex`
  - `lib/chatbot_hub_ve/ecommerce/product_page.ex`
  - `lib/chatbot_hub_ve/ecommerce/policy.ex`
  - `lib/chatbot_hub_ve/ecommerce/live_fact.ex`
- **Description**: Add internal structs for read-only contract responses.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Product struct covers the canonical fields already documented in `docs/ecommerce-integration-contract.md`.
  - Profile struct includes basic store metadata and contract version only.
  - Product page struct includes products plus pagination context such as `next_cursor`, `previous_cursor`, `has_more`, `page_size`, and optional `total_count` when available.
  - Policy struct starts simple with fields such as `type`, `title`, `body`, `url`, and `updated_at`.
  - Live fact struct represents volatile values such as price, stock, quantity, and updated timestamp.
  - Structs do not contain credentials or tenant secrets.
- **Validation**:
  - Unit tests build each struct from representative data.

### Task 1.5: Add Payload Normalizers

- **Location**: `lib/chatbot_hub_ve/ecommerce/normalizer.ex`
- **Description**: Convert decoded JSON maps into internal structs with predictable validation errors.
- **Dependencies**: Task 1.4.
- **Acceptance Criteria**:
  - Normalizers accept string-keyed JSON maps.
  - Required fields are validated for each response type.
  - Decimal-like values remain strings or are converted using a deliberate lossless strategy; no floats are introduced for money.
  - Malformed payloads return typed invalid response errors.
- **Validation**:
  - Tests cover valid examples from `priv/examples/ecommerce_contract/`.
  - Tests cover missing fields, malformed timestamps, bad product lists, and malformed live facts.

## Sprint 2: Req-Based HTTP Client

**Goal**: Implement the outbound read-only HTTP client that satisfies the generic provider behaviour.

**Demo/Validation**:

- Bypass-backed tests prove the client calls expected endpoints with safe headers.
- Client handles success, auth failure, timeout, bad status, malformed JSON, pagination, product detail, policies, and live facts.

### Task 2.1: Add HTTP Client Module

- **Location**: `lib/chatbot_hub_ve/ecommerce/http_client.ex`
- **Description**: Implement the behaviour using `Req` and the runtime connection struct.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Uses `Req` for all outbound HTTP.
  - Sends `accept: application/json`.
  - Sends `authorization: Bearer <integration token>`.
  - Applies explicit timeout options.
  - Does not log raw tokens or payloads.
  - Does not retry mutation-like endpoints; this phase has only read/query endpoints.
- **Validation**:
  - `mix test test/chatbot_hub_ve/ecommerce/http_client_test.exs`

### Task 2.2: Implement Health And Profile Calls

- **Location**: `lib/chatbot_hub_ve/ecommerce/http_client.ex`
- **Description**: Add `health/2` and `profile/2` requests.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Calls `GET /chatbot-hub/v1/health`.
  - Calls `GET /chatbot-hub/v1/profile`.
  - Normalizes success payloads into internal structs.
  - Converts `401` and `403` into typed auth errors.
- **Validation**:
  - Bypass tests for success, unauthorized, forbidden, and malformed response.

### Task 2.3: Implement Catalog Product Calls

- **Location**: `lib/chatbot_hub_ve/ecommerce/http_client.ex`
- **Description**: Add paginated product listing and product detail requests.
- **Dependencies**: Task 2.1 and Task 1.5.
- **Acceptance Criteria**:
  - Calls `GET /chatbot-hub/v1/catalog/products`.
  - Supports `cursor` and `updated_after` query params.
  - Calls `GET /chatbot-hub/v1/catalog/products/:id`.
  - Normalizes product responses into internal structs.
  - Preserves pagination context instead of only keeping the next cursor.
  - Preserves external IDs as provider-owned identifiers.
- **Validation**:
  - Bypass tests for first page, next page, empty page, product detail, not found, and malformed product payload.

### Task 2.4: Implement Policies Call

- **Location**: `lib/chatbot_hub_ve/ecommerce/http_client.ex`
- **Description**: Add policy retrieval for store policies needed by future RAG/chat answers.
- **Dependencies**: Task 2.1 and Task 1.5.
- **Acceptance Criteria**:
  - Calls `GET /chatbot-hub/v1/policies`.
  - Normalizes policy payloads into internal structs.
  - Handles empty policy lists.
  - Keeps policy fields simple because product data is the main MVP input.
- **Validation**:
  - Bypass tests for success, empty list, auth failure, and malformed payload.

### Task 2.5: Implement Live Facts Call

- **Location**: `lib/chatbot_hub_ve/ecommerce/http_client.ex`
- **Description**: Add read-only live facts query for volatile product information.
- **Dependencies**: Task 2.1 and Task 1.5.
- **Acceptance Criteria**:
  - Calls `POST /chatbot-hub/v1/live-facts`.
  - Sends product identifiers and SKUs from the caller.
  - Normalizes current stock, quantity, price, currency, availability, and timestamp.
  - Treats the endpoint as read-only and does not introduce any cart, checkout, order, or product mutation API.
- **Validation**:
  - Bypass tests for success, partial results, empty results, timeout, auth failure, and malformed payload.

### Task 2.6: Add Mox Test Boundary

- **Location**:
  - `test/support/mocks.ex`
  - `test/test_helper.exs`
  - `config/test.exs`
- **Description**: Configure a mock provider for future context tests that depend on the e-commerce behaviour.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Mox mock is defined for the provider behaviour.
  - Test helper verifies mocks on exit.
  - Existing tests continue to pass.
- **Validation**:
  - `mix test`

## Sprint 3: Contract Documentation And Safety Review

**Goal**: Make the external contract implementable by a custom e-commerce project and verify the implementation remains read-only and secret-safe.

**Demo/Validation**:

- Contract docs show concrete request/response examples.
- The phase can be reviewed without reading every test.
- `mix precommit` passes.

### Task 3.1: Expand Contract Examples

- **Location**:
  - `docs/ecommerce-integration-contract.md`
  - `priv/examples/ecommerce_contract/`
- **Description**: Add concise examples for health, profile, product page, product detail, policies, and live facts.
- **Dependencies**: Sprint 1 and Sprint 2 decisions.
- **Acceptance Criteria**:
  - Docs explain that `live-facts` is a read-only query despite using `POST`.
  - Docs show required auth header.
  - Docs clarify that tenant identity is inferred from the integration token, not request params.
  - Docs show basic profile metadata, full pagination context, and simple policy examples.
  - Docs list excluded mutation endpoints.
- **Validation**:
  - Manual review of docs for consistency with tests.

### Task 3.2: Update Architecture And Roadmap State

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Record the Phase 3 boundary and keep the roadmap status accurate.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Architecture mentions the generic `Ecommerce` contract and future `EcommerceIntegrations` adapters.
  - Security docs restate that the first contract is read-only and server-to-server only.
  - Roadmap can be marked complete after implementation and the detailed plan can be archived.
- **Validation**:
  - Manual diff review.

### Task 3.3: Final Verification

- **Location**: Whole project.
- **Description**: Run focused and full project checks.
- **Dependencies**: All implementation tasks.
- **Acceptance Criteria**:
  - Focused e-commerce tests pass.
  - Existing tenant and API key tests still pass.
  - Full precommit passes.
- **Validation**:
  - `direnv exec . mix test test/chatbot_hub_ve/ecommerce`
  - `direnv exec . mix test test/chatbot_hub_ve/tenants_test.exs test/chatbot_hub_ve/api_keys_test.exs`
  - `direnv exec . mix precommit`

## Testing Strategy

- Use pure unit tests for normalizers, structs, redaction, and typed errors.
- Use `Bypass` for HTTP client tests against controlled responses.
- Use `Mox` for future callers that depend on the provider behaviour.
- Include negative tests for unauthorized, forbidden, not found, timeout, malformed JSON, malformed payloads, bad pagination, and unsupported contract versions.
- Include redaction assertions so integration tokens cannot leak through inspect output, errors, logs, or test failure-friendly structs.
- Keep database tests out of this phase unless a later task introduces persisted connection settings.

## Potential Risks And Gotchas

- A generic contract can become too abstract if it tries to model every e-commerce platform. Keep Phase 3 limited to the documented MVP endpoints.
- `POST /live-facts` can look like a mutation. The docs, naming, tests, and code should repeatedly treat it as a read-only query.
- Provider payloads may contain money values. Do not parse them as floats.
- Raw integration tokens can leak through connection structs, errors, or inspected request data. Redaction tests are required.
- Timeouts and transport errors should return typed errors rather than raising into callers.
- Persisting tenant connection settings too early would introduce schema and encryption decisions that are better handled after the client contract is proven.
- Optional inbound hub callbacks are intentionally excluded from Phase 3 to keep scope small.

## Rollback Plan

- Remove the new `lib/chatbot_hub_ve/ecommerce/` modules.
- Remove e-commerce-specific test files and Mox setup if no other tests depend on it yet.
- Revert documentation updates to `docs/ecommerce-integration-contract.md`, `docs/architecture.md`, `docs/security.md`, and `docs/next-integration-roadmap.md`.
- No database rollback is expected because this phase should not add migrations.
