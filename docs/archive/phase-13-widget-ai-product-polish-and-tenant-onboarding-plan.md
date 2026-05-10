# Plan: Phase 13 Widget AI Product Polish And Tenant Onboarding

**Generated**: 2026-05-10
**Estimated Complexity**: High
**Status**: Implemented

## Overview

Phase 13 upgrades the completed iframe widget from a safe v1 shell into a polished AI-native ecommerce assistant experience before staging. It also closes the current operator onboarding gap by adding tenant creation in the admin UI and by expanding the e-commerce integration contract into a practical developer onboarding guide.

The intended result is that an operator can create a tenant, configure origins/connections/widget settings, generate the widget install snippet, and see a modern AI support widget that is ready for staging-to-staging QA.

This phase should stay product-facing and setup-facing. It should not add cart, checkout, order mutation, product mutation, human handoff, external analytics, or a new frontend runtime.

## Implementation Result

Implemented in Phase 13:

- Admin tenant creation from `/admin/tenants` with owner/admin mutation checks, validation, default widget settings, redirect to tenant detail, and sanitized audit event.
- Tenant detail setup checklist linking the operator through origins, widget token, connection settings, sync runs, and RAG validation.
- Expanded e-commerce integration contract with operator setup, developer setup, credential boundaries, staging QA, and troubleshooting.
- Polished iframe widget visual system with blue/teal AI defaults, sparkles launcher, status model, modern chat panel, ecommerce prompt chips, preview-only safe replies, and response-ready badge state.
- Safe client rendering for existing product citation metadata from streaming and sync widget responses.

## Design Direction

Use a refined AI ecommerce assistant direction:

- A compact sparkles/AI launcher mark.
- Clear AI identity and status, for example "Asistente IA" or tenant-configured assistant name.
- Modern assistant/user bubbles with strong readability and product-safe citation affordances.
- Response-ready notification when the panel is closed.
- Distinct but restrained status colors for ready, streaming, degraded, rate-limited, and error states.
- Blue/teal AI support as the default visual palette, with tenant `primary_color` still overriding the main accent.
- Ecommerce-oriented suggested prompts.
- Mobile-first panel behavior that still feels native inside an iframe.

The design should be inspired by current AI messenger patterns such as AI identity disclosure, assistant avatars, CTA expectation setting, open/close launcher APIs, response indicators, and polished prompt chips, but it must remain custom to ChatbotHubVe and not copy any third-party widget.

## Confirmed Decisions

- Keep the iframe widget architecture from Phase 12.
- Keep browser credentials limited to widget tokens plus origin validation.
- Keep all admin/integration credentials server-only.
- Include tenant creation in this phase.
- After tenant creation, redirect the operator to the tenant detail setup screen.
- Use blue/teal AI support as the default polished widget palette while preserving tenant accent overrides through `primary_color`.
- Keep response-ready notification visual-only in v1; do not add sound notification.
- Update `docs/ecommerce-integration-contract.md` with onboarding flow for external ecommerce developers and future agents.
- Do not introduce React, shadcn/ui, Radix, or a new frontend runtime.
- Do not add custom CSS editor, binary uploads, analytics dashboard, cart/checkout/order mutations, or human handoff in this phase.

## Planning References

- `AGENTS.md`
- `docs/security.md`
- `docs/architecture.md`
- `docs/ecommerce-integration-contract.md`
- `docs/next-integration-roadmap.md`
- `docs/archive/phase-12-custom-tenant-chat-widget-plan.md`
- Current widget runtime:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/*`
- Current admin tenant UI:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/sync_runs_live/index.ex`

## Prerequisites

- Phase 12 is complete and archived.
- Local server and assets build successfully.
- `mix precommit` passes before implementation starts.
- Operators can already authenticate in `/admin`.
- Tenant, origin, connection, widget token, sync, RAG, and widget APIs already exist.

## Sprint 1: Admin Tenant Creation

**Goal**: Let operators create tenants from the admin UI so staging and future integrations no longer require manual shell setup.

**Demo/Validation**:

- Owner/admin can create a tenant from `/admin/tenants`.
- Viewer cannot create tenants.
- Newly created tenant appears in the tenants table and can be opened.
- Creation writes a sanitized audit event.

### Task 1.1: Add Tenant Create Form To Admin Tenants Index

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add a compact create-tenant form or modal on the tenants index using existing LiveView and component conventions.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Form accepts `name`, `status`, and `tier`.
  - Defaults are `active` and `starter`.
  - Successful creation redirects to the tenant detail setup screen.
  - Form uses existing `<.input>` components.
  - Mutating controls are hidden or disabled for viewer role.
  - Validation errors render without breaking filters/table layout.
- **Validation**:
  - LiveView test for successful create.
  - LiveView test for invalid create.
  - LiveView test for viewer denial.

### Task 1.2: Add Tenant Creation Audit Event

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Record a sanitized `admin.tenant.create` audit event after successful tenant creation.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Audit metadata includes safe tenant status/tier/public id.
  - Audit metadata excludes tokens, secrets, prompts, and raw integration credentials.
  - Event target is the created tenant.
- **Validation**:
  - Test confirms event exists and metadata is safe.

### Task 1.3: Initialize Tenant Setup Defaults

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - optional `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Ensure a newly created tenant is immediately ready for the Phase 12 setup flow.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Tenant has deterministic default widget settings by the time the detail page is opened.
  - Tenant public id is visible for installation/setup.
  - No widget token is auto-created because raw tokens must be one-time reveals.
- **Validation**:
  - LiveView test opens newly created tenant detail and sees widget setup section.

## Sprint 2: Integration Onboarding Documentation

**Goal**: Turn the e-commerce contract doc into a practical setup guide for external ecommerce developers and future agents.

**Demo/Validation**:

- A developer can read one doc and understand the full connection flow.
- The doc clearly separates browser widget credentials from server-to-server integration credentials.
- The doc explains how tenant creation, origins, connection settings, runtime env vars, catalog sync, RAG, and widget installation fit together.

### Task 2.1: Add Hub Operator Setup Flow

- **Location**:
  - `docs/ecommerce-integration-contract.md`
- **Description**: Add a step-by-step setup section for Chatbot Hub operators.
- **Dependencies**: Sprint 1 plan context.
- **Acceptance Criteria**:
  - Steps include create tenant, add origin, create widget token, create e-commerce connection, configure runtime env var, enqueue catalog sync, run RAG indexing, and install widget snippet.
  - Steps explicitly say raw widget tokens are shown once.
  - Steps explicitly say raw e-commerce integration tokens are never stored in the hub database.
- **Validation**:
  - Documentation review against current admin routes and context behavior.

### Task 2.2: Add E-Commerce Developer Setup Flow

- **Location**:
  - `docs/ecommerce-integration-contract.md`
- **Description**: Add a framework-neutral checklist for external ecommerce projects implementing the contract.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Describes required endpoints and response example files.
  - Describes server-side token authentication.
  - Describes product pagination, checksums, live facts, and read-only rules.
  - Describes widget install placement and storefront origin allowlisting.
  - Includes a minimal local/staging QA checklist.
- **Validation**:
  - Documentation review for clarity, security, and current implementation accuracy.

### Task 2.3: Add Troubleshooting And Common Failure Modes

- **Location**:
  - `docs/ecommerce-integration-contract.md`
- **Description**: Document likely integration blockers so future agents can debug efficiently.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Covers missing origin, wrong widget token type, missing runtime env var, unauthorized e-commerce token, bad pagination, empty catalog, failed sync, stale RAG chunks, and disabled widget settings.
  - Avoids suggesting unsafe token exposure.
- **Validation**:
  - Documentation review against `docs/security.md`.

## Sprint 3: Widget Visual System Upgrade

**Goal**: Improve the widget visual language without changing the security boundary or adding a frontend runtime.

**Demo/Validation**:

- Closed launcher feels AI-native and polished.
- Open chat panel has clearer hierarchy and modern bubbles.
- Theme remains tenant-safe, responsive, and isolated inside the iframe.

### Task 3.1: Define AI Widget Visual Tokens

- **Location**:
  - `assets/css/widget.css`
  - `assets/js/widget_frame.js`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - optional migration only if explicit new persisted fields are required
- **Description**: Define a refined default AI palette and token set for the widget while preserving tenant `primary_color` customization.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Default new-widget visual direction is blue/teal AI-native support, not generic orange support.
  - Existing tenant `primary_color` still controls the main brand accent.
  - Color usage passes practical contrast checks.
  - No external fonts, image assets, or UI libraries are introduced.
- **Validation**:
  - `mix assets.build`
  - Browser screenshot review desktop/mobile.

### Task 3.2: Upgrade Launcher And Status Badge

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/js/widget_loader.js`
  - `assets/css/widget.css`
- **Description**: Replace the simple launcher with a polished AI launcher including sparkles mark, status ring, and response-ready/unread badge.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Launcher supports ready, connecting, streaming, response-ready, degraded, and error states.
  - If the user closes the panel while a response is streaming, the launcher indicates when the response is ready.
  - Response-ready notification is visual-only for v1; no sound is added.
  - Badge state clears when the panel is opened.
  - Launcher remains keyboard accessible and has an accurate accessible label.
  - No token or message content is posted to the parent page.
- **Validation**:
  - Playwright desktop test for response-ready badge.
  - Playwright keyboard open/close check.

### Task 3.3: Upgrade Chat Panel, Header, And Bubbles

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Improve the open panel with AI identity, assistant status, modern bubbles, better composer, and richer empty state.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Header clearly communicates AI assistant identity.
  - Assistant/user bubbles are visually distinct and readable.
  - Streaming state shows a polished cursor or "thinking" indicator.
  - Suggested prompts are ecommerce-oriented and feel like chips, not plain buttons.
  - Mobile layout remains full-height and safe-area aware.
- **Validation**:
  - Browser screenshot review at desktop and mobile.
  - Playwright message submit flow still passes.

## Sprint 4: AI Interaction States And Grounded Result Presentation

**Goal**: Make the widget feel intelligent and trustworthy during retrieval, streaming, fallback, and grounded answers.

**Demo/Validation**:

- User sees useful state changes while the assistant works.
- Product citations are visible when grounding metadata is available.
- Error/degraded states are clear without exposing internals.

### Task 4.1: Add Client-Side Status Model For AI Work

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Refine client state so the widget can represent connecting, searching, streaming, ready, degraded, cancelled, rate-limited, and error states.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Status text is short, Spanish-first, and appropriate for Venezuela/e-commerce support.
  - Rate-limit and degraded states do not imply a human is available.
  - Cancelled state is recoverable.
  - Status styling does not shift layout.
- **Validation**:
  - Focused browser checks for normal, cancelled, degraded/sync fallback, and error states.

### Task 4.2: Render Product Citation Chips From Existing Grounding Metadata

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - optional widget controller tests if response shape changes
- **Description**: When the widget receives grounding/citation metadata, render safe product chips below the assistant answer.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Citation chips use only safe public fields already exposed by the widget response, such as title, URL, price/currency, and stock flags.
  - Chips never expose database IDs, tenant IDs, connection setting IDs, prompts, tokens, or provider payloads.
  - Links open safely and clearly indicate product navigation.
  - If no citations are present, no empty citation area renders.
- **Validation**:
  - Unit/controller test if response projection changes.
  - Playwright check with seeded catalog/citation response where practical.

### Task 4.3: Preserve Sync Fallback And Streaming Cancellation

- **Location**:
  - `assets/js/widget_frame.js`
  - tests under `test/chatbot_hub_ve_web/controllers/api/v1/widget_*`
  - optional browser QA script/checklist
- **Description**: Ensure the polished UI does not regress Phase 12's SSE-first flow, sync fallback, cancellation, or safe public errors.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Streaming response still updates incrementally.
  - Sync fallback still produces a degraded but useful answer.
  - Cancel stops the active stream without corrupting the session.
  - Public errors remain safe and do not expose provider internals.
- **Validation**:
  - Existing widget API tests still pass.
  - Playwright normal stream and cancellation checks pass.

## Sprint 5: Admin Preview And Setup Polish

**Goal**: Make the admin setup flow easy to audit before staging.

**Demo/Validation**:

- Operator can create tenant, configure widget, preview it, create token, and follow integration instructions.
- The admin preview reflects the polished widget states without exposing raw credentials.

### Task 5.1: Improve Tenant Setup Guidance In Admin

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
  - tests under `test/chatbot_hub_ve_web/live/admin/*`
- **Description**: Add concise setup guidance around tenant origin, widget token, connection, sync, and preview without turning admin into a marketing page.
- **Dependencies**: Sprint 1 and Sprint 2.
- **Acceptance Criteria**:
  - Tenant detail clearly exposes next setup steps.
  - Setup guidance links to API keys, connections, sync runs, catalog/RAG, and widget preview.
  - Viewer role can read guidance but cannot mutate.
  - No secrets appear in assigns or rendered HTML except one-time raw widget token reveal in API key flow.
- **Validation**:
  - LiveView tests for rendered setup links/guidance.

### Task 5.2: Update Admin Live Preview For Polished Widget

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Ensure the admin iframe preview shows the polished launcher/panel and can preview safe visual settings without a raw widget token.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Preview mode still uses only safe public widget config.
  - Preview can show closed launcher and open panel states.
  - Preview cannot send real chat messages unless explicitly designed with safe preview-only behavior.
- **Validation**:
  - LiveView/frame controller tests.
  - Browser screenshot check.

### Task 5.3: Update README And Roadmap Status Notes

- **Location**:
  - `README.md`
  - `docs/next-integration-roadmap.md`
  - `docs/ecommerce-integration-contract.md`
- **Description**: Keep setup documentation and roadmap terminology aligned after Phase 13 implementation.
- **Dependencies**: Previous sprints.
- **Acceptance Criteria**:
  - README points to the improved onboarding contract doc.
  - Roadmap can be marked complete/archive after implementation.
  - Integration flow is not duplicated in conflicting ways.
- **Validation**:
  - Documentation review.

## Sprint 6: Browser QA And Final Security Review

**Goal**: Validate the polished widget and tenant creation flow before staging.

**Demo/Validation**:

- Browser QA covers desktop, mobile, admin preview, tenant creation, and embed behavior.
- Security review confirms no new token/origin/logging regressions.

### Task 6.1: Add Or Update Repeatable Browser QA

- **Location**:
  - optional `scripts/qa_widget.sh` or documented QA checklist
  - optional Playwright helper under an agreed test/support path
- **Description**: Extend Phase 12 browser QA to cover the polished launcher, response-ready notification, citation chips, mobile layout, and tenant creation.
- **Dependencies**: Sprints 1, 3, 4, and 5.
- **Acceptance Criteria**:
  - QA checks that iframe URL does not contain token.
  - QA checks allowed origin success and disallowed origin rejection.
  - QA checks response-ready badge when panel is closed.
  - QA checks mobile full-height panel.
  - QA checks admin tenant creation and preview.
- **Validation**:
  - Run browser QA against restarted `mix phx.server`.

### Task 6.2: Run Final Security Review

- **Location**:
  - Widget routes/controllers/plugs
  - Widget JS/CSS assets
  - Admin LiveViews
  - Contract docs
  - Tests
- **Description**: Review the final diff for tenant scoping, token secrecy, origin validation, CSP, logging, and browser exposure.
- **Dependencies**: All previous tasks.
- **Acceptance Criteria**:
  - Raw widget token appears only in the one-time reveal and storefront snippet operator copy flow.
  - Raw integration/admin tokens are not rendered, logged, or persisted.
  - Parent-origin validation remains required for iframe API calls.
  - Direct widget API CORS remains tenant-origin locked.
  - Admin tenant creation uses context functions and writes audit events.
  - Public citation rendering exposes only safe fields.
- **Validation**:
  - `git diff --check`
  - focused LiveView/widget tests
  - `mix assets.build`
  - `MIX_ENV=prod mix assets.deploy`
  - `mix precommit`
  - Browser QA

## Testing Strategy

- Context tests:
  - Tenant create defaults and widget settings availability.
  - Widget public config remains safe.
- LiveView tests:
  - Tenant create success/validation/viewer denial.
  - Audit event for tenant create.
  - Setup guidance renders.
  - Admin preview still renders safe config.
- Widget controller/plug tests:
  - Existing config/session/message/stream security tests continue to pass.
  - Parent-origin and direct-origin behavior remains unchanged.
- Asset/browser checks:
  - Desktop launcher open/close.
  - Mobile full-height panel.
  - Keyboard focus and Escape close.
  - Streaming response and cancellation.
  - Response-ready notification.
  - Product citation chips where grounding metadata exists.
  - No token in iframe URL.
  - Host CSS cannot break iframe UI.
- Final gate:
  - `mix format`
  - `mix compile --warnings-as-errors`
  - `mix test`
  - `mix precommit`
  - `mix assets.build`
  - `MIX_ENV=prod mix assets.deploy`

## Potential Risks And Gotchas

- **Visual polish can expand scope**: Keep this phase focused on widget presentation, interaction states, tenant creation, and onboarding docs. Defer analytics, handoff, file uploads, custom CSS, and commerce mutations.
- **AI visual language can become generic**: Use AI cues sparingly and preserve ecommerce trust. The widget should look intelligent and useful, not decorative.
- **Response-ready notifications can leak message state to the host page**: The iframe may resize or show a badge, but it must not post message content or sensitive state to the parent.
- **Citation chips can expose internals**: Only use existing public citation fields. Do not expose database IDs, tenant IDs, connection setting IDs, raw metadata, prompts, or provider payloads.
- **Tenant creation can bypass setup discipline**: Creating a tenant must not auto-create raw widget tokens or integration credentials. Operators should intentionally create tokens so one-time reveal rules remain intact.
- **Contract doc can drift from implementation**: Verify onboarding steps against actual admin routes, Mix tasks, workers, and config names.
- **CSP and iframe styling**: Runtime theme styling must remain inside the hub-controlled iframe and should not weaken script policy.
- **Production assets**: `MIX_ENV=prod mix assets.deploy` may create ignored/static digest artifacts locally; do not commit generated artifacts unless the repo intentionally tracks them.

## Rollback Plan

- Revert widget asset changes to Phase 12 versions if visual polish breaks embedding.
- Disable response-ready notification in client state while keeping the base launcher.
- Hide citation chips if response metadata shape is unsafe or inconsistent.
- Keep tenant creation route/form behind owner/admin mutation checks; if needed, remove the create form while leaving existing tenant list/detail screens intact.
- Revert documentation changes independently if onboarding wording proves inaccurate.
- Re-run `mix assets.build` and restart the server after rollback.

## Resolved Implementation Decisions

1. Default polished widget palette should lean blue/teal AI support, while tenant `primary_color` can still override the main accent.
2. Response-ready notification should be visual-only for v1. Sound notification is deferred.
3. Tenant creation should redirect immediately to the tenant detail setup screen.
