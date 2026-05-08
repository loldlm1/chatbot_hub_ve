# Architecture

`ChatbotHubVe` is a private multi-tenant chatbot hub for Venezuela. The MVP is focused on e-commerce because the first workflows are product discovery, stock/price facts, store policies, recommendations, and custom store APIs.

The app name stays broader than e-commerce so the core can support future verticals without a rename. Keep reusable concerns in hub contexts and isolate e-commerce code under explicit contexts.

## Core Boundaries

- `Accounts`: internal operators and admin authentication.
- `Tenants`: tenant records, status, tiers, origins, and settings.
- `ApiKeys`: widget keys, integration/admin keys, scopes, digests, rotation, and revocation.
- `Chat`: sessions, recent redacted messages, summaries, response lifecycle.
- `LLM`: provider routing, model catalog, usage normalization, cost accounting.
- `RAG`: retrieval, grounding traces, prompt context assembly.
- `Usage`: message/token/cost events and daily rollups.
- `Audit`: operator and security events.

## E-Commerce Boundaries

- `Ecommerce`: framework-neutral integration behaviours and connection settings.
- `Catalog`: derived product documents, embeddings, sync jobs, and retrieval fields.
- `EcommerceIntegrations`: adapter modules for custom e-commerce APIs, including Spree Store VE as the first example.

## API Strategy

Use REST JSON v1 for public and server-to-server APIs. GraphQL is deferred because chat, sync, live facts, and webhook workflows map cleanly to REST resources and REST is easier for custom e-commerce integrations.

Browser chat identity uses:

- `tenant_public_id`
- widget token
- request `Origin`
- anonymous `session_id`

Server-to-server identity uses:

- integration/admin token in `Authorization: Bearer <token>`
- optional HMAC signature for callbacks
- timestamp header and idempotency key
- tenant inferred from token digest

## Data Strategy

The hub stores derived, rebuildable product documents for retrieval. E-commerce systems remain the source of truth.

Use live e-commerce calls only for volatile facts such as current stock and price. Do not call the e-commerce API for every stable catalog fact during every chat turn.

Do not store permanent full transcripts by default. Store bounded redacted recent messages, summaries, usage metrics, retrieval traces, ratings, and audit events.
