# Platform Rebrand

The product identity is **Agentic Assistant Platform VE**.

Phase 55 has started the technical rename. The OTP application name is now
`agentic_assistant_platform_ve`; the Elixir namespace remains `AgenticAssistantPlatformVe`
until the namespace sprint completes. These names are technical runtime
identifiers, not the product boundary.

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

Phase 55 uses product-facing copy and documentation that say Agentic Assistant
Platform VE while moving internal runtime names in ordered sprints:

- OTP app: `agentic_assistant_platform_ve`
- Elixir namespace: `AgenticAssistantPlatformVe`
- Release binary: `bin/agentic_assistant_platform_ve`
- Existing tenant widget public contracts: `/widget/v1/embed.js`,
  `window.AgenticAssistantPlatformVeWidget`, `aapv:*` storage keys, `.aapv-*` CSS hooks, and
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

Phase 55 execution removes old public runtime names instead of keeping aliases.
This is safe only while the system remains development/staging-only. If
production traffic exists before Phase 55 finishes, stop and write a new
compatibility plan.

Phase 55 target public names:

- Widget global: `window.AgenticAssistantPlatformVeWidget`.
- Widget storage/event prefix: `aapv:*`.
- Widget DOM/CSS hooks: `.aapv-*`, `#aapv-widget-root`, and
  `#aapv-widget-iframe-container`.
- Branded widget attributes: `data-platform-origin` and
  `data-agentic-assistant-platform-*`.
- E-commerce read-only contract path/header:
  `/agentic-assistant-platform/v1/*` and
  `X-Agentic-Assistant-Platform-Timestamp`.
- Token prefixes: `aapv_wgt_*`, `aapv_int_*`, and Spree-owned
  `spv_aapv_*`.
- External smoke/env names: `AGENTIC_ASSISTANT_PLATFORM_*`,
  `bin/agentic-assistant-platform-contract-smoke`, and
  `bin/agentic-assistant-platform-widget-smoke`.

Name-neutral paths such as `/widget/v1/embed.js`, `/widget/v1/frame`, and
`/api/v1/widget/*` may stay if implementation confirms they do not carry old
product naming.

## Non-Goals

- Do not add cart, checkout, order mutation, reservation, product mutation, or
  support handoff during the rebrand.
- Do not build the Flutter organization API in Phase 54.
- Do not choose REST versus GraphQL for the Flutter app in Phase 54.
- Do not make the organization assistant search all tenant data by default.
  Cross-tenant retrieval requires an explicit knowledge scope.
