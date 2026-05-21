# Phase 29: Widget TypeScript Architecture And Provider Rate-Limit Hardening

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: In implementation

## Overview

Phase 29 splits the widget/runtime preflight out of the old monolithic Phase 29
quality-evaluation plan. The goal is to make the embeddable widget easier to
maintain, debug, deploy, and QA before broad conversation-quality evaluation
starts.

This phase starts with the current QA blocker: provider-side LLM throttling must
not look like shopper message spam. Local widget request limits and provider
`429` saturation need distinct public codes, copy, retry behavior, cooldown
state, and admin audit signals before the widget code is moved.

After that runtime ambiguity is fixed, the widget refactor proceeds as a
behavior-preserving TypeScript migration. The storefront contract must remain
the same: `/widget/v1/embed.js`, iframe frame path, `window.ChatbotHubVeWidget`
API, postMessage event names, storage keys, public widget API payloads, SSE
event names, CSS/test hooks, and customer-visible workflows. Internally, the
large loader/frame files should become small TypeScript modules around real
boundaries: protocol, state, API/SSE transport, rendering, storage, placement,
and lifecycle effects.

## Confirmed Decisions

- Provider `429` classification/cooldown is implemented before the broad widget
  refactor, so Phase 30 does not inherit ambiguous runtime failures.
- `typescript` may be added as an `assets/` devDependency for `tsc --noEmit`.
  Runtime frontend dependencies remain discouraged unless a task justifies them.
- Use direct `.ts` widget entrypoints while preserving the generated
  `widget_loader.js` and `widget_frame.js` public bundle filenames.
- Do not add Vitest or another JS unit test runner in this phase. Use
  typecheck, Playwright, `mix assets.build`, focused Mix tests, and browser
  mocks/fixtures.
- There are no production widget installs yet, only staging. Still preserve
  public contracts so staging and future stores do not get a moving target.
- Small accessibility/copy improvements are allowed when discovered during the
  refactor, but only if they are local, low-risk, and covered by browser QA.
  General visual redesign remains out of scope.
- Provider `429` without a usable retry hint falls back to a conservative
  30-second cooldown. Provider retry hints may override it within a bounded
  configurable maximum.
- Staging smoke is required for widget architecture changes. Live provider QA is
  optional but allowed when quota is available; live Cerebras checks must be
  serialized and respect the 5 RPM limit.

## Prerequisites

- Phase 28 is complete and archived.
- The current widget behavior has been inspected before moving code.
- No new frontend runtime is introduced. Keep Phoenix esbuild, Tailwind v4, the
  iframe boundary, and the existing app/widget asset bundles.
- Widget credentials remain low-privilege widget tokens only. Admin,
  integration, e-commerce, and provider credentials stay server-only.
- No cart, checkout, order mutation, product mutation, or support handoff is
  added.

## Non-Goals

- Do not redesign the widget visually beyond distinct provider-throttling states
  and small low-risk accessibility/copy fixes.
- Do not migrate to React, Vite, Shadow DOM, or a new embeddable runtime.
- Do not add Vitest or a new JS test runner unless this plan is revised.
- Do not change public widget install snippets except documented optional
  attributes that are backwards-compatible.
- Do not run broad conversation-quality corpus scoring in this phase.

## Sprint 1: Provider Rate-Limit UX And Audit Hardening

**Goal**: Make provider-side throttling distinguishable from local shopper rate
limits before the widget architecture changes.

**Demo/Validation**:

- Local widget throttling still uses shopper-message-limit copy.
- Provider `429` uses assistant/provider saturation copy and a retry cooldown.
- Operators can audit the provider failure without raw prompts, provider
  payloads, customer text, keys, or tokens.

### Task 1.1: Split Public Rate-Limit Classification

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
  - relevant widget API/controller tests
- **Description**: Keep local widget request throttling as `rate_limited` while
  exposing provider-side LLM throttling as `assistant_rate_limited` with safe
  retry metadata when available.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Local request throttling returns the existing local rate-limit code and
    `Retry-After`.
  - Provider LLM `rate_limited` errors return `assistant_rate_limited`.
  - Public payloads include only bounded retry/cooldown metadata.
  - Provider payloads, prompts, customer text, keys, tokens, and raw headers are
    never exposed.
- **Validation**:
  - Focused widget API/controller tests for both classes.

### Task 1.2: Add Provider Cooldown Handling After Upstream 429

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_pacer.ex`
  - `lib/chatbot_hub_ve/llm/provider_correlation.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `test/chatbot_hub_ve/llm/provider_pacer_test.exs`
  - provider-specific tests
- **Description**: Parse safe retry hints and apply a bounded per-tenant,
  per-provider/model cooldown after upstream `429`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `Retry-After` or equivalent safe headers are parsed when available.
  - Missing retry hints fall back to a conservative 30-second cooldown.
  - Provider retry hints may override the fallback only within a bounded
    configurable maximum.
  - Cooldown state is tenant/route scoped.
  - Cooldown metadata is available to audit and widget retry UX without unsafe
    provider payloads.
- **Validation**:
  - Provider pacer tests for scope, expiry, fallback delay, retry-hint override,
    and bounded maximum.
  - Provider adapter tests for safe retry metadata extraction.

### Task 1.3: Update Current Widget Status, Copy, And Retry Cooldown

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Before TypeScript extraction, update the existing widget
  frame so local shopper throttling and temporary assistant/provider saturation
  render as distinct states. Gate retry buttons during server-provided or
  conservative cooldowns.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - `rate_limited` keeps shopper-message-limit copy.
  - `assistant_rate_limited` uses neutral assistant/provider saturation copy.
  - Retry UI is disabled or countdown-gated during cooldown and becomes
    available afterward.
  - Restored failed turns keep the correct classification and retry path.
  - Any copy/accessibility improvement is small, local to the affected state,
    and covered by browser QA.
- **Validation**:
  - Focused browser QA for status text, retry behavior, restored failed turns,
    and no immediate retry loop.

### Task 1.4: Clarify Admin Audit For Provider Throttling

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Show provider `429` as an internal provider attempt failure
  for one visible widget turn.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Audit separates visible widget turn count from provider request count.
  - Provider throttling displays workflow phase, provider, model, HTTP status,
    and cooldown/retry classification.
  - Audit stays redacted and does not expose prompts, raw messages, tokens, or
    provider payloads.
- **Validation**:
  - Focused admin LiveView tests.

### Task 1.5: Prove Provider-Rate-Limit Preflight

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - `docs/deployment/staging-runbook.md`
  - focused backend tests
- **Description**: Prove the provider-rate-limit distinction before moving the
  widget code. Prefer deterministic tests and mocked widget responses. Use live
  provider checks only when quota is available.
- **Dependencies**: Tasks 1.1-1.4.
- **Acceptance Criteria**:
  - Local throttling and provider throttling render different public states.
  - Provider throttling is auditable without raw transcripts or prompts.
  - Retry cooldown prevents immediate retry loops.
  - Any live Cerebras validation is serialized and respects 5 RPM; no parallel
    live LLM tests are run.
- **Validation**:
  - Focused Mix tests.
  - Focused Playwright smoke with mocked or deterministic provider-rate-limit
    payloads.
  - Optional single live widget-turn QA when provider budget allows.

## Sprint 2: Contract Inventory, Typecheck, And Characterization

**Goal**: Capture the widget public contract and add enough characterization
coverage to refactor without guessing.

**Demo/Validation**:

- A documented contract inventory exists for loader, frame, storage, postMessage,
  API, SSE, DOM, CSS, and QA hooks.
- Current widget smoke tests still pass before extraction starts.
- TypeScript validation can run without changing production behavior.

### Task 2.1: Inventory Widget Public Contracts

- **Location**:
  - `docs/architecture.md`
  - `docs/deployment/staging-runbook.md`
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Document the exact contracts that must stay stable during the
  refactor: script data attributes, iframe URL shape, `window.ChatbotHubVeWidget`
  methods, postMessage event names, localStorage keys, DOM/CSS selectors used by
  tests, public API paths, public error codes, and SSE event names.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Contract list includes every externally visible widget integration point.
  - Any planned internal rename explicitly preserves the generated public bundle
    filename.
  - The inventory states which contracts are allowed to change only in a later
    compatibility phase.
  - Staging-only compatibility risk is documented, but contracts still remain
    stable for future production installs.
- **Validation**:
  - Documentation review against `assets/js/widget_loader.js`,
    `assets/js/widget_frame.js`, and `.qa/web/tests/staging-widget.spec.mjs`.

### Task 2.2: Add Frontend Typecheck And Build Guard

- **Location**:
  - `assets/package.json`
  - `assets/package-lock.json`
  - `assets/tsconfig.json`
- **Description**: Add `typescript` as an `assets/` devDependency if needed and
  wire a minimal `tsc --noEmit` validation path for browser assets.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - No runtime frontend dependency is added for typechecking.
  - `npm run typecheck --if-present` works from `assets/`.
  - Phoenix asset build output paths stay unchanged.
  - `tsconfig.json` supports the direct `.ts` widget entrypoints planned for
    this phase.
- **Validation**:
  - `cd assets && npm run typecheck --if-present`
  - `mix assets.build`

### Task 2.3: Add Widget Characterization Coverage

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - optional `.qa/web/tests/widget-contract.spec.mjs`
- **Description**: Add compact browser coverage for the behavior most likely to
  regress during extraction: init handshake, resize messages, open/close,
  route-change refresh, stored UI/session state, provider-rate-limit retry
  cooldown, product-card rendering, image fallback, and teardown/re-mount
  behavior.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - Tests do not print widget tokens or raw customer messages.
  - At least one test proves the public global API can refresh/open/close and
    destroy without leaving duplicate iframes.
  - Provider-rate-limit characterization uses mocked/deterministic payloads
    rather than live LLM calls.
  - The current files pass the tests before extraction begins.
- **Validation**:
  - `cd .qa/web && npm test -- --project=chromium`

## Sprint 3: Modular Widget Loader Extraction

**Goal**: Split the host-page loader into focused TypeScript modules while
preserving `/widget/v1/embed.js` behavior.

**Demo/Validation**:

- The storefront still renders exactly one iframe.
- Placement, clearance, hide-on-cart/checkout, route-change refresh, and teardown
  behavior match the characterization tests.

### Task 3.1: Create Direct TypeScript Loader Entry

- **Location**:
  - `assets/js/widget_loader.ts`
  - `assets/js/widget_loader/config.ts`
  - `assets/js/widget_loader/types.ts`
  - `config/config.exs`
- **Description**: Convert the loader entrypoint to TypeScript and route Phoenix
  esbuild to the new direct `.ts` entrypoint while preserving the generated
  `widget_loader.js` bundle name served by `EmbedController`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `/widget/v1/embed.js` still serves the built loader asset.
  - Script attributes continue to parse with the same defaults.
  - Missing `tenant_public_id` or widget token still exits silently.
  - The public bundle filename and `window.ChatbotHubVeWidget` contract are
    unchanged.
- **Validation**:
  - `cd assets && npm run typecheck --if-present`
  - `mix assets.build`
  - Existing widget controller tests.

### Task 3.2: Extract Placement And Clearance Logic

- **Location**:
  - `assets/js/widget_loader/placement.ts`
  - `assets/js/widget_loader/dom.ts`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Move viewport, rectangle, clearance, protected-content, and
  cart/checkout hide-placement decisions into pure or mostly pure functions with
  typed inputs.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Existing `ecommerce-compact-hide-v3` behavior is unchanged.
  - Placement logic can be browser-tested without initializing the whole loader
    through a live storefront.
  - Host page selectors remain best-effort and invalid selectors fail closed
    without breaking the widget.
- **Validation**:
  - Focused browser tests for catalog, cart, checkout, mobile, and protected
    content placements.

### Task 3.3: Extract Loader Protocol And Lifecycle

- **Location**:
  - `assets/js/widget_loader/protocol.ts`
  - `assets/js/widget_loader/lifecycle.ts`
  - `assets/js/widget_loader/index.ts`
- **Description**: Move postMessage handling, global API methods, history
  patching, event listener registration, observer setup, and teardown into
  explicit modules.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `window.ChatbotHubVeWidget.matches/isMounted/refresh/open/close/destroy`
    stays compatible.
  - Destroy removes event listeners, observers, container DOM, and the global
    reference when it owns it.
  - Re-loading the script does not create duplicate iframes for the same config.
- **Validation**:
  - Characterization tests for remount and teardown.

## Sprint 4: Modular Widget Frame Extraction

**Goal**: Split the iframe widget into TypeScript modules without changing
customer-visible behavior.

**Demo/Validation**:

- Preview mode, storefront mode, streaming, session restore, product cards,
  provider-rate-limit cooldown, retry cards, local storage, and open/close
  behavior remain stable.
- The frame code has typed boundaries for state, public payloads, SSE events,
  storage records, and render models.

### Task 4.1: Create Direct TypeScript Frame Entry

- **Location**:
  - `assets/js/widget_frame.ts`
  - `assets/js/widget_frame/types.ts`
  - `assets/js/widget_frame/state.ts`
  - `config/config.exs`
- **Description**: Introduce typed state and payload contracts for widget config,
  messages, turns, citations, public errors, SSE events, parent messages, and
  local storage records. Route Phoenix esbuild to the new direct `.ts`
  entrypoint while preserving the generated `widget_frame.js` bundle name.
- **Dependencies**: Sprint 2 and Sprint 3 when loader/frame integration is
  needed.
- **Acceptance Criteria**:
  - Generated bundle remains `widget_frame.js`.
  - State defaults match the existing runtime after Sprint 1 provider-rate-limit
    changes.
  - The frame still boots in preview mode without a widget token.
- **Validation**:
  - `cd assets && npm run typecheck --if-present`
  - `mix assets.build`
  - Widget frame controller tests.

### Task 4.2: Extract API, SSE, And Error Normalization

- **Location**:
  - `assets/js/widget_frame/api.ts`
  - `assets/js/widget_frame/sse.ts`
  - `assets/js/widget_frame/errors.ts`
- **Description**: Move fetch calls, authorization headers, SSE parsing, abort
  handling, public error mapping, retry metadata parsing, cooldown state
  extraction, and response normalization out of rendering code.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - API calls still send only widget token and effective parent origin.
  - SSE parsing keeps existing `message_started`, `tool_call`, `delta`,
    `completed`, and `error` behavior.
  - Errors are normalized into safe public codes without provider internals.
  - `assistant_rate_limited` retry metadata remains compatible with Sprint 1.
- **Validation**:
  - Browser tests that mock API/SSE responses and failure cases.

### Task 4.3: Extract Rendering And Message Mapping

- **Location**:
  - `assets/js/widget_frame/render.ts`
  - `assets/js/widget_frame/messages.ts`
  - `assets/js/widget_frame/citations.ts`
  - `assets/css/widget.css`
- **Description**: Move safe text rendering, Markdown-lite message blocks,
  product-card normalization, preview cards, retry button markup, status markup,
  and message hydration into focused modules.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Dynamic text still uses safe escaping or `textContent`-equivalent behavior.
  - Product URLs and images still pass protocol validation.
  - Existing DOM class names used by CSS and Playwright remain stable.
  - Any small accessibility/copy improvement is local, intentional, and covered
    by browser QA.
- **Validation**:
  - Preview product-card smoke.
  - Provider-rate-limit status/cooldown smoke.
  - Image fallback smoke.
  - Typecheck and asset build.

### Task 4.4: Extract Storage, Timers, And DOM Effects

- **Location**:
  - `assets/js/widget_frame/storage.ts`
  - `assets/js/widget_frame/effects.ts`
  - `assets/js/widget_frame/protocol.ts`
  - `assets/js/widget_frame/index.ts`
- **Description**: Move localStorage reads/writes, session restore, terminal
  refresh timers, provider-cooldown timers, composer sizing, scroll pinning,
  parent postMessage handling, keyboard shortcuts, event binding, and
  cleanup-sensitive effects into explicit modules.
- **Dependencies**: Tasks 4.1-4.3.
- **Acceptance Criteria**:
  - Storage keys remain unchanged.
  - Timers are cancellable and do not survive reset/teardown flows.
  - Parent messages are origin-checked before affecting frame state.
  - Open/close, restore, cooldown, and route-change behavior remain stable.
- **Validation**:
  - Characterization tests for restore, route refresh, hide/unhide, cooldown,
    and retry.

## Sprint 5: Staging Signoff And Phase 30 Gate

**Goal**: Prove the refactored widget and provider throttling behavior before
the realistic evaluation phase starts.

**Demo/Validation**:

- Local and staging widget smoke pass against the refactored modules.
- Provider throttling is visibly and audibly distinct from local widget rate
  limiting.
- Phase 30 can trust widget runtime failures as their own category.

### Task 5.1: Update Staging Runbook

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/architecture.md`
  - `AGENTS.md`
- **Description**: Document the new JS/TS module boundaries, validation
  commands, provider-rate-limit QA, safe artifact rules, and serialized live LLM
  QA expectations.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Runbook includes focused commands for typecheck, asset build, Mix checks,
    and compact widget browser QA.
  - Documentation states that provider/runtime failures must be triaged before
    answer-quality scoring.
  - Cerebras live checks are documented as serialized and 5-RPM aware.
- **Validation**:
  - Documentation review.

### Task 5.2: Run Final Widget And Backend Checks

- **Location**:
  - implementation branch
- **Description**: Run narrow focused checks first, then broader checks. Use
  deterministic tests for rate-limit paths and staging smoke for widget
  architecture. Live provider checks are allowed only when budget is available.
- **Dependencies**: all prior tasks.
- **Acceptance Criteria**:
  - Typecheck and asset build pass.
  - Focused API, LLM provider pacer, admin audit, and widget tests pass.
  - Staging browser smoke passes for the refactored widget.
  - Optional live provider QA is serialized, capped, and redaction-safe.
  - `mix precommit` passes or the exact environment limitation is documented.
- **Validation**:
  - `cd assets && npm run typecheck --if-present`
  - `mix assets.build`
  - focused `mix test ...` commands for changed Elixir tests
  - `mix precommit`
  - `cd .qa/web && npm test -- --project=chromium`
  - optional single live widget-turn QA when provider budget allows

## Testing Strategy

- Fix provider-rate-limit classification first with focused backend and browser
  tests before moving widget code.
- Start the refactor with characterization tests before extraction.
- Keep pure extraction commits small enough to review independently.
- Run TypeScript validation after each module extraction.
- Run `mix assets.build` after any asset entrypoint or config change.
- Run focused Elixir tests for widget API, provider pacer, provider adapters,
  and admin audit changes.
- Avoid adding Vitest or another JS unit test runner in this phase; use
  Playwright/browser tests and Mix tests instead.
- For browser-facing changes, run compact Playwright smoke through `.qa/web` or
  `token-efficient-web-qa` after native Mix checks.
- Run staging browser smoke before Phase 29 completion.
- Run live provider checks only when quota is available, never in parallel, and
  with Cerebras pacing that respects 5 RPM.
- Run `mix precommit` before completion unless an environment limitation blocks
  it.

## Potential Risks And Gotchas

- **Contract drift during refactor**: Freeze the public contract inventory and
  keep old bundle filenames, globals, storage keys, CSS hooks, and API payloads.
- **TypeScript migration scope creep**: Convert only the widget modules touched
  by this phase. Do not migrate unrelated `app.js` or admin LiveView code.
- **Duplicate widgets after route changes**: Characterize and preserve destroy,
  refresh, history patch, and remount behavior.
- **Provider 429 still looks like shopper abuse**: Fix classification and
  cooldown before extraction, then preserve that behavior through TypeScript
  modules.
- **Cooldown too aggressive or too permissive**: Use a 30-second fallback,
  respect safe provider retry hints, and cap overrides with configuration.
- **QA artifacts leak tokens or messages**: Browser tests and runbooks must
  redact widget tokens and avoid raw customer/provider text.
- **Frontend dependency creep**: `typescript` as an `assets/` devDependency is
  allowed. Runtime frameworks and broad frontend dependencies remain out of
  scope.
- **Small polish expands into redesign**: Permit only local accessibility/copy
  fixes with direct test coverage.

## Rollback Plan

- Provider classification/cooldown can be reverted independently from widget
  TypeScript modules.
- Keep the old public bundle filenames so asset rollback can be a normal code
  revert plus redeploy.
- If loader extraction regresses host-page behavior, revert loader modules while
  keeping provider-rate-limit hardening separate.
- If frame extraction regresses chat behavior, revert frame modules without
  reverting server-side provider throttling fixes.
- Provider cooldown can be disabled or tuned through configuration if the
  30-second fallback or provider retry hints cause runtime issues.
- The old monolithic plan is superseded by Phases 29-31; no database migration
  is expected in this phase.
