# Platform Rebrand

The product identity is **Agentic Assistant Platform VE**.

The current OTP application name remains `chatbot_hub_ve` and the Elixir
namespace remains `ChatbotHubVe` during Phase 54. Those names are technical
runtime identifiers, not the product boundary.

## Product Positioning

Agentic Assistant Platform VE is a private multi-tenant platform for deploying
role-specific agentic assistants. E-commerce is the first vertical because the
current production-like workflows are catalog discovery, product grounding,
live price/stock facts, store policies, and storefront widgets.

The platform boundary is broader than e-commerce:

- Organizations can group multiple tenants, such as a mall, franchise, network,
  or operator group.
- Tenants remain isolated storefront or store-assistant boundaries.
- Agentic assistants are role-specific runtime actors, such as a tenant
  e-commerce assistant or an organization catalog assistant.
- Knowledge scopes define which tenant catalogs an assistant may search.
- Connections are existing e-commerce connection settings that let the platform
  read from source systems such as Spree Store VE.

## Internal Name Policy

Phase 54 uses product-facing copy and documentation that say Agentic Assistant
Platform VE, while preserving internal runtime names:

- OTP app: `chatbot_hub_ve`
- Elixir namespace: `ChatbotHubVe`
- Release binary: `bin/chatbot_hub_ve`
- Existing tenant widget public contracts: `/widget/v1/embed.js`,
  `window.ChatbotHubVeWidget`, `chv:*` storage keys, `.chv-*` CSS hooks, and
  current widget API/SSE names
- Organization widget install snippets use the same compatible loader with
  organization-specific attributes: `data-organization-public-id` plus the
  browser-safe organization widget token. Raw widget tokens are sent to the
  iframe through `postMessage`; they are never placed in iframe URLs or
  persisted in browser storage.

Do not rename these technical contracts inside Phase 54 unless a Sprint
explicitly includes compatibility coverage.

## Phase 55 Rename Gate

A full technical rename to `agentic_assistant_platform_ve` and
`AgenticAssistantPlatformVe` is allowed because the app is not yet in
production. It should still be handled as a separate Phase 55 because it touches
many files and contracts without changing product behavior.

Phase 54 stops at the product-facing rebrand. The technical namespace rename is
planned in `docs/archive/phase-55-technical-namespace-rebrand-plan.md` and must
not be implemented until that phase is explicitly approved.

The Phase 55 inventory must cover:

- OTP app name and Mix config
- Elixir modules and file paths
- release binary and runtime commands
- deploy service/image names and staging runbooks
- database names and environment defaults
- asset bundle config
- widget globals, storage keys, CSS hooks, and public paths
- tests, docs, scripts, and examples

If public widget contracts are renamed, Phase 55 must provide aliases or an
explicit migration plan so existing staging snippets do not break silently.

Inventory from the Sprint 13 rename gate classifies these as public
compatibility surfaces that require aliases before any removal:

- `/widget/v1/embed.js` and `/widget/v1/frame`.
- `window.ChatbotHubVeWidget`.
- `chv:*` storage/event names, `.chv-*` DOM/CSS hooks, `#chv-widget-root`, and
  `#chv-widget-iframe-container`.
- `data-chatbot-hub-*` and `data-hub-origin` script attributes.
- `/chatbot-hub/v1/*` e-commerce contract paths and
  `X-Chatbot-Hub-Timestamp`.
- Existing token prefixes and external smoke/env names such as
  `CHATBOT_HUB_STOREFRONT_URL` and `bin/chatbot-hub-widget-smoke`.

## Non-Goals

- Do not add cart, checkout, order mutation, reservation, product mutation, or
  support handoff during the rebrand.
- Do not build the Flutter organization API in Phase 54.
- Do not choose REST versus GraphQL for the Flutter app in Phase 54.
- Do not make the organization assistant search all tenant data by default.
  Cross-tenant retrieval requires an explicit knowledge scope.
