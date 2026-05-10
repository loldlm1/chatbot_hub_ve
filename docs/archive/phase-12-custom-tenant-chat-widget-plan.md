# Plan: Phase 12 Custom Tenant Chat Widget

**Generated**: 2026-05-10
**Estimated Complexity**: High
**Status**: Complete / Archived

## Overview

Phase 12 adds the owned embeddable chatbot widget for tenant storefronts. The goal is to let each tenant install a branded, hub-controlled widget without depending on a third-party chat UI while preserving the backend security model already built in earlier phases.

The recommended v1 architecture is:

- A small public loader script installed on the storefront.
- A hub-hosted iframe for the actual widget UI.
- Tenant-scoped widget settings stored in the hub.
- Existing widget API endpoints for sessions and messages.
- SSE-first chat responses with fallback to the synchronous message endpoint.
- Admin-side settings, live preview, and copyable installation snippet.

The iframe is important because it isolates widget UI/CSS from storefront CSS and isolates storefront CSS from the widget. The loader script is still needed because the iframe itself runs on the hub origin, while the security boundary must validate the parent storefront origin.

## Implementation Notes

Phase 12 implemented the v1 iframe widget path end to end:

- Added `ChatbotHubVe.Widget` with tenant-scoped `widget_settings`.
- Added safe public config under `GET /api/v1/widget/config`.
- Added `/widget/v1/embed.js` and `/widget/v1/frame` for storefront installation.
- Added isolated widget JS/CSS bundles for launcher, panel, streaming submit, sync fallback, cancellation, disabled/error/degraded states, mobile layout, and teardown.
- Preserved origin validation by passing the effective storefront origin from iframe `postMessage` into `X-Widget-Parent-Origin`.
- Added admin tenant settings, live preview, placeholder install snippet, and one-time widget-token install snippet on create/rotate.
- Updated architecture, security, README, and roadmap documentation.
- Added context, controller/plug, LiveView, and widget frame tests.

Final verification should include the commands listed in the testing strategy plus browser QA against a restarted local server.

## Confirmed Decisions

- Use an iframe widget for v1.
- Use public low-privilege widget tokens, still stored server-side only as digests.
- Keep widget tokens origin-locked through `tenant_origins`.
- Pass the widget token to the iframe through `postMessage`, not through iframe query params.
- Use a secure parent-origin handshake so iframe API calls validate the storefront origin, not only the hub origin.
- Include initial settings:
  - enabled/disabled
  - corner position
  - primary color
  - launcher label
  - welcome message
  - input placeholder
  - suggested prompts
  - language/tone
- Include admin live preview.
- Include a copyable install snippet.
- Use SSE streaming by default with synchronous fallback.
- Keep v1 simple and robust.
- Defer human handoff, cart/checkout actions, product mutations, custom CSS editor, analytics dashboard, and expanded commerce behavior.
- Defer binary logo/avatar upload unless a future storage/security plan is added. Phase 12 can include an optional validated `avatar_url` string because it is lightweight.

## Planning References

- Project rules:
  - `AGENTS.md`
  - `docs/security.md`
  - `docs/architecture.md`
  - `docs/next-integration-roadmap.md`
- Existing widget API:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_cors.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
- Existing admin tenant UI:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
- Phoenix 1.8 docs via Context7:
  - Router scopes/pipelines should separate browser, API, and custom request stacks.
  - `mix assets.deploy` remains the production asset compilation path.
  - LiveView hooks and colocated hooks are appropriate for admin-only client interop when a unique DOM id is present.

## Non-Goals

- No third-party chat widget dependency.
- No React, shadcn/ui, Radix, or new frontend runtime.
- No cart, checkout, order mutation, product mutation, or support handoff.
- No custom CSS editor.
- No binary file uploads for logos/avatars in v1.
- No public analytics dashboard.
- No full transcript viewer.
- No admin/integration tokens in the browser.
- No raw widget token persistence.
- No permanent full transcript storage.
- No Phase 13 staging deployment work inside this phase.

## Architecture Notes

### Widget Context

Add a new core `Widget` context for tenant-owned presentation/runtime settings. This keeps widget behavior out of generic tenant JSON while preserving tenant scoping.

Suggested schema:

- `widget_settings`
  - `tenant_id`
  - `enabled`
  - `position`
  - `primary_color`
  - `launcher_label`
  - `welcome_message`
  - `input_placeholder`
  - `suggested_prompts`
  - `locale`
  - `tone`
  - `avatar_url`
  - `metadata`
  - timestamps

`tenant_id` should be unique so each tenant has one active widget settings record for v1.

### Runtime Routes

Suggested public widget routes:

- `GET /widget/v1/embed.js`
  - Returns/cache-serves the loader script or redirects to a compiled static asset.
  - Reads configuration from script `data-*` attributes, not query params.
- `GET /widget/v1/frame`
  - Serves the iframe HTML shell.
  - Accepts only non-sensitive query params such as `tenant_public_id`.
  - Does not accept widget token in URL.
- `GET /api/v1/widget/config`
  - Authenticated with widget token.
  - Returns safe public widget settings.
- Existing:
  - `POST /api/v1/widget/sessions`
  - `GET /api/v1/widget/sessions/:session_id`
  - `POST /api/v1/widget/sessions/:session_id/messages/stream`
  - `POST /api/v1/widget/sessions/:session_id/messages`

### Parent-Origin Handshake

The iframe runs on the hub origin, so normal API `Origin` headers would no longer represent the storefront origin. The plan must preserve the current origin-locking guarantee.

Recommended handshake:

1. Storefront includes loader script with `data-tenant-public-id` and `data-widget-token`.
2. Loader creates iframe with only non-sensitive params.
3. Iframe sends `widget:ready` to parent.
4. Loader replies with `widget:init` using `targetOrigin` set to the hub origin.
5. Iframe reads the true parent origin from `message.event.origin`.
6. Iframe stores:
   - tenant public id
   - widget token
   - verified parent origin from `event.origin`
7. Iframe API calls send:
   - `Authorization: Bearer <widget_token>`
   - `X-Widget-Parent-Origin: <event.origin>`
8. Server validates `X-Widget-Parent-Origin` through the same tenant origin allowlist when the request is from the hub iframe path.

Direct cross-origin widget API requests must continue using normal CORS `Origin` validation. The parent-origin header should not weaken existing CORS behavior for non-iframe clients.

### Frame Security Headers

The iframe route cannot use a default header stack that blocks framing through `x-frame-options: sameorigin`. It should use a dedicated widget frame pipeline/controller response that:

- Avoids session and CSRF state unless required.
- Sets a tenant-aware `Content-Security-Policy` with `frame-ancestors` for allowed tenant origins when practical.
- Keeps script/style sources tight.
- Sets `Referrer-Policy`.
- Avoids exposing tokens in URLs, HTML comments, logs, or rendered server templates.

## Prerequisites

- Phase 11 is complete and archived.
- Existing widget API tests continue to pass.
- Tenants have at least one allowed origin before installation.
- Tenant has a widget token; raw token can only be shown once when created/rotated.
- Asset pipeline can intentionally add widget-specific JS/CSS bundles if needed.

## Sprint 1: Widget Settings Domain

**Goal**: Add validated, tenant-scoped widget settings before exposing any runtime UI.

**Demo/Validation**:

- A tenant has default widget settings.
- Admin/context code can update allowed settings.
- Tenant isolation tests prove one tenant cannot read/update another tenant's widget settings.

### Task 1.1: Add Widget Settings Migration

- **Location**:
  - `priv/repo/migrations/*_create_widget_settings.exs`
- **Description**: Add a `widget_settings` table keyed by tenant.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `tenant_id` references tenants.
  - Unique index on `tenant_id`.
  - Fields support v1 settings.
  - Check constraints validate finite enums where practical.
  - Suggested prompts are stored as JSONB.
  - No raw tokens or secrets are stored.
- **Validation**:
  - Migration review for locks, defaults, indexes, constraints, and rollback.

### Task 1.2: Add Widget Schema And Context

- **Location**:
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Add context functions for default settings, fetch, create/update, and public config projection.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - All functions require `Tenants.Scope`.
  - Default settings are deterministic.
  - Position values are limited, for example `bottom_right`, `bottom_left`.
  - Colors are validated as safe hex colors.
  - Suggested prompts are bounded by count and length.
  - Welcome/placeholder/launcher text are bounded by length.
  - `avatar_url` is optional and must be HTTPS if provided.
  - Public config excludes internal ids and metadata not intended for browsers.
- **Validation**:
  - Context tests for defaults, updates, validation, public projection, tenant isolation.

### Task 1.3: Backfill Defaults For Existing Tenants

- **Location**:
  - `lib/chatbot_hub_ve/widget.ex`
  - optional migration or setup task if needed
- **Description**: Ensure existing tenants can get default settings without manual DB work.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Fetching settings for a tenant can create or return defaults safely.
  - Repeated calls are idempotent.
  - Concurrent calls cannot create duplicates.
- **Validation**:
  - Tests for idempotent default creation and unique constraint handling.

## Sprint 2: Public Widget Runtime Boundary

**Goal**: Serve the widget shell and safe config without weakening origin/token rules.

**Demo/Validation**:

- A browser can load the iframe shell.
- The iframe can fetch safe config only with a valid widget token and allowed parent origin.
- Tokens are never placed in iframe URLs.

### Task 2.1: Add Widget Runtime Routes And Pipeline

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/controllers/widget/*`
- **Description**: Add public widget routes for loader/frame/config using a dedicated pipeline where needed.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Frame route serves HTML without default anti-framing headers.
  - Config route returns JSON only after widget auth.
  - Widget frame route does not use admin/browser session state.
  - No raw token is accepted in query params.
- **Validation**:
  - Controller tests for frame, config success, config unauthorized, disabled tenant/settings.

### Task 2.2: Add Parent-Origin Support To Widget Auth

- **Location**:
  - `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_cors.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Preserve tenant origin validation for iframe requests by validating the parent origin passed from trusted hub iframe JS.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Existing direct CORS/API behavior continues to pass.
  - Iframe-origin requests can supply `X-Widget-Parent-Origin`.
  - Parent origin must match `tenant_origins`.
  - Disallowed parent origin fails.
  - Rate limit keys use the effective storefront origin.
  - CORS preflight continues to reject unapproved direct origins.
  - Header allowlist includes the parent-origin header only where needed.
- **Validation**:
  - Existing widget API tests.
  - New tests for iframe effective origin, spoofed/disallowed parent origin, and direct CORS behavior.

### Task 2.3: Add Safe Public Config Endpoint

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/config_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`
- **Description**: Return only settings needed by the widget runtime.
- **Dependencies**: Tasks 2.1, 2.2.
- **Acceptance Criteria**:
  - Returns enabled state, labels, colors, prompts, locale/tone, and avatar URL.
  - Does not return database ids, token metadata, digests, admin settings, or integration details.
  - Disabled widget returns a safe disabled response.
- **Validation**:
  - JSON response tests and negative assertions for sensitive fields.

## Sprint 3: Widget Loader And Iframe UI

**Goal**: Build the actual embeddable browser widget with isolated styles and clear runtime states.

**Demo/Validation**:

- A static test page can load the widget with a script snippet.
- The launcher opens/closes a mobile-safe chat panel.
- The widget starts/resumes a session and sends a message.
- Streaming works when available and falls back to sync when needed.

### Task 3.1: Add Widget Asset Bundles

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `config/config.exs`
  - `mix.exs`
- **Description**: Intentionally expand the asset pipeline with widget-specific JS/CSS bundles.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Loader bundle is small and standalone.
  - Frame bundle owns iframe UI behavior.
  - Widget CSS is scoped to the iframe and does not depend on storefront CSS.
  - Existing `app.js` and `app.css` remain supported.
  - `mix assets.build` and `MIX_ENV=prod mix assets.deploy` still pass.
- **Validation**:
  - Asset build commands.
  - Manual size review of generated loader bundle.

### Task 3.2: Implement Loader Script

- **Location**:
  - `assets/js/widget_loader.js`
  - `test` browser/asset smoke coverage if practical
- **Description**: Load exactly one widget instance per script tag and handle lifecycle with explicit init/teardown boundaries.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Reads `data-tenant-public-id` and `data-widget-token`.
  - Creates iframe without raw token in URL.
  - Sends token only by `postMessage` to the hub iframe origin.
  - Handles duplicate script load idempotently.
  - Exposes optional `window.ChatbotHubVeWidget.destroy()` or per-instance teardown.
  - Uses a predictable z-index and container id prefix.
  - Does not mutate unrelated page DOM.
- **Validation**:
  - Browser test page and Playwright checks for duplicate load, teardown, and no URL token leakage.

### Task 3.3: Implement Iframe Shell

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_html/*`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Render the iframe app shell and run the widget client.
- **Dependencies**: Tasks 3.1, 3.2.
- **Acceptance Criteria**:
  - Uses a minimal server-rendered shell.
  - Does not include inline `<script>` tags.
  - Loads only widget CSS/JS assets.
  - Receives init message from parent and validates `event.origin` through server config requests.
  - Shows ready, loading, streaming, retry, rate-limit, degraded, and error states.
  - Keyboard focus stays usable inside the iframe.
  - Mobile viewport uses a near-full-screen panel; desktop uses corner panel.
- **Validation**:
  - Controller tests for shell.
  - Playwright desktop/mobile checks.

### Task 3.4: Implement Session And Message Client

- **Location**:
  - `assets/js/widget_frame.js`
- **Description**: Connect iframe UI to existing widget API.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Stores session id in iframe-owned storage using tenant-safe key names.
  - Starts/resumes session through `/api/v1/widget/sessions`.
  - Sends messages to `/messages/stream` first using `fetch` streaming.
  - Falls back to `/messages` if streaming is unavailable or fails before response starts.
  - Handles public error codes:
    - `rate_limited`
    - `assistant_budget_exceeded`
    - `assistant_capacity_limited`
    - `assistant_unavailable`
    - `message_too_long`
    - `session_expired`
  - Does not log raw messages or tokens to console.
- **Validation**:
  - Playwright checks for happy path, failed stream fallback, and rate-limit/error display.

### Task 3.5: Add Accessibility And UX Polish Pass

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Make v1 simple but credible on desktop/mobile.
- **Dependencies**: Task 3.4.
- **Acceptance Criteria**:
  - Launcher button has accessible label.
  - Panel has title and close button.
  - Focus moves into the panel on open and back to launcher on close where practical.
  - Escape closes the panel.
  - Text does not overflow on narrow mobile screens.
  - Suggested prompts are usable buttons.
  - Streaming answer can be cancelled or at least visibly disabled while in progress.
- **Validation**:
  - Playwright keyboard and mobile viewport smoke checks.

## Sprint 4: Admin Settings, Preview, And Install Snippet

**Goal**: Let operators configure and preview the widget per tenant without exposing unsafe credentials.

**Demo/Validation**:

- Admin can edit widget settings.
- Admin can see a live preview.
- Admin can copy an installation snippet safely.

### Task 4.1: Add Admin Widget Settings UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - or `lib/chatbot_hub_ve_web/live/admin/widget_live/show.ex` if the tenant page becomes too large
  - `test/chatbot_hub_ve_web/live/admin/widget_settings_live_test.exs`
- **Description**: Add a tenant-scoped widget settings card/page.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Owner/admin can update widget settings.
  - Viewer can see settings but cannot mutate.
  - Form uses existing components.
  - Suggested prompts can be edited without raw JSON where practical.
  - Mutations create audit events with safe metadata.
  - Invalid settings render errors.
- **Validation**:
  - LiveView tests for update success, validation, viewer denial, audit event.

### Task 4.2: Add Admin Live Preview

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `assets/js/app.js` or colocated LiveView hook if needed
- **Description**: Show a preview iframe inside admin that reflects saved settings.
- **Dependencies**: Tasks 3.3, 4.1.
- **Acceptance Criteria**:
  - Preview uses the same iframe route/runtime as storefront embed.
  - Preview can run in a safe preview mode without requiring a raw token if possible.
  - If a token is required, the preview uses a server-owned preview route and never exposes integration/admin tokens.
  - Updating settings refreshes preview predictably.
  - Preview is clearly tenant-scoped.
- **Validation**:
  - LiveView render test.
  - Playwright visual/interaction smoke check.

### Task 4.3: Add Copyable Installation Snippet

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/api_keys_live_test.exs`
- **Description**: Provide the embed snippet while respecting one-time raw token reveal rules.
- **Dependencies**: Tasks 3.2, 4.1.
- **Acceptance Criteria**:
  - When a widget token is created/rotated, show a complete snippet with the raw token once.
  - Outside one-time reveal, show a snippet with `YOUR_WIDGET_TOKEN` placeholder and active token prefixes.
  - Snippet uses script `data-*` attributes, not query params.
  - Snippet does not include integration/admin tokens.
  - Raw token is not stored in LiveView longer than the existing reveal flow.
- **Validation**:
  - Tests prove raw token appears only during reveal.
  - Tests prove digest does not render.

### Task 4.4: Update Admin Navigation And Docs

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `README.md`
  - `docs/security.md`
  - `docs/architecture.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document the widget installation and security model.
- **Dependencies**: Tasks 4.1-4.3.
- **Acceptance Criteria**:
  - Admin page points operators to origins, widget tokens, and install snippet.
  - README explains local widget smoke test.
  - Security docs explain public low-privilege widget token, parent-origin validation, iframe isolation, and no token-in-URL rule.
  - Roadmap marks Phase 12 complete only after implementation and verification.
- **Validation**:
  - Documentation review.

## Sprint 5: End-To-End QA And Hardening

**Goal**: Validate the widget as a real storefront user would use it.

**Demo/Validation**:

- A local storefront fixture page embeds the widget.
- Desktop and mobile browser checks pass.
- Widget API security regression tests pass.
- `mix precommit` passes.

### Task 5.1: Add Local Storefront Fixture Page

- **Location**:
  - `test/support/fixtures/widget_storefront.html` or a dev-only route/static fixture
  - `test/playwright` script if the repo adopts one
- **Description**: Add a simple storefront page that intentionally has conflicting CSS/z-index to prove isolation.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Page loads the widget through the real embed snippet.
  - Conflicting storefront styles do not break widget layout.
  - Widget z-index remains predictable.
- **Validation**:
  - Playwright desktop/mobile checks.

### Task 5.2: Add Browser QA Script Or Checklist

- **Location**:
  - `docs/phase-12-custom-tenant-chat-widget-plan.md`
  - optional `scripts/qa_widget.sh` if useful
- **Description**: Document repeatable QA steps for local widget behavior.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Covers load, open/close, keyboard, mobile, session start, stream response, sync fallback, error state, rate limit state, and teardown.
  - Covers token not appearing in iframe URL.
  - Covers disallowed origin rejection.
- **Validation**:
  - Manual or scripted Playwright run.

### Task 5.3: Run Final Security Review

- **Location**:
  - Widget routes/controllers/plugs
  - Admin LiveViews
  - Asset files
  - Tests
- **Description**: Review all new browser and admin surfaces for token leakage, origin bypass, logging, and tenant scoping.
- **Dependencies**: Previous tasks.
- **Acceptance Criteria**:
  - No raw token in URLs.
  - No raw token in persisted DB fields.
  - No raw customer messages in logs.
  - Parent-origin validation cannot be skipped for iframe API calls.
  - Direct CORS behavior remains locked to tenant origins.
  - Admin preview does not expose server-only credentials.
- **Validation**:
  - `git diff --check`
  - `mix assets.build`
  - `MIX_ENV=prod mix assets.deploy`
  - focused tests
  - `mix precommit`
  - Playwright widget QA

## Testing Strategy

- Context tests:
  - Widget settings defaults, validation, updates, public projection, tenant isolation.
- Controller/plug tests:
  - Frame shell.
  - Config endpoint.
  - Existing direct CORS flow.
  - Iframe parent-origin flow.
  - Rejected disallowed parent origin.
  - Disabled tenant/settings.
  - Token not accepted in query params.
- LiveView tests:
  - Admin settings update.
  - Viewer mutation denial.
  - Audit event creation.
  - Preview render.
  - One-time token/snippet reveal.
- Browser checks:
  - Desktop open/close/message send.
  - Mobile panel layout.
  - Keyboard navigation.
  - Streaming response.
  - Sync fallback.
  - Error/rate-limit state.
  - z-index and CSS isolation.
- Final gate:
  - `mix format`
  - `mix compile --warnings-as-errors`
  - `mix test`
  - `mix precommit`
  - `mix assets.build`
  - `MIX_ENV=prod mix assets.deploy`

## Potential Risks And Gotchas

- **Iframe origin mismatch**: Iframe API calls originate from the hub origin, so relying only on the HTTP `Origin` header would weaken storefront origin validation. Mitigation: parent-origin `postMessage` handshake and server-side validation of effective parent origin.
- **X-Frame-Options conflict**: Phoenix secure browser headers can block iframe embedding. Mitigation: use a dedicated widget frame pipeline/response and tenant-aware CSP `frame-ancestors`.
- **Raw token reveal rules**: The backend cannot reconstruct raw widget tokens after creation. Mitigation: complete install snippets appear only during one-time token create/rotate reveal; otherwise show placeholder snippets.
- **Token in URL leakage**: Query-string tokens can leak through logs, referrers, and screenshots. Mitigation: pass token through script data attributes and postMessage, never iframe URLs.
- **Widget asset pipeline scope**: Adding loader/frame bundles intentionally changes asset config. Mitigation: keep bundles separate, small, documented, and covered by asset build checks.
- **Admin page size**: Tenant detail can become crowded. Mitigation: start with a compact widget card; split to `/admin/tenants/:tenant_id/widget` if the LiveView becomes too large.
- **Preview auth model**: Admin preview should not require exposing a stored raw token. Mitigation: use a preview mode or server-owned preview token path that cannot be used from arbitrary origins.
- **SSE browser support**: `EventSource` does not support POST with custom headers. Mitigation: use `fetch` streaming for POST SSE and fallback to synchronous POST.
- **Avatar URL abuse**: External avatar URLs can introduce tracking/mixed-content issues. Mitigation: require HTTPS, bound length, and consider proxying or deferring avatar support if policy becomes complex.
- **Accessibility in iframes**: Focus management across parent and iframe can be awkward. Mitigation: keep focus rules simple, test keyboard open/close, and provide clear accessible labels.

## Rollback Plan

- Disable widget globally or per tenant through `widget_settings.enabled`.
- Remove storefront embed snippet to stop loading the widget.
- Revoke or rotate affected widget tokens.
- Remove widget public routes from `router.ex` if the runtime surface must be disabled.
- Keep existing `/api/v1/widget` endpoints intact because they predate this phase and are used by tests.
- If iframe origin handling is unsafe, ship admin settings only and defer runtime embed until the handshake is corrected.
- If asset bundle changes destabilize deploys, revert widget-specific bundles while keeping domain settings and docs.

## Open Assumptions

- `avatar_url` is acceptable for v1; binary avatar/logo upload is deferred.
- The public widget token is allowed in storefront source because it is low privilege, origin-locked, revocable, and scoped to widget chat only.
- Storefront install will use script `data-*` attributes rather than inline JavaScript config.
- Admin preview can use a preview mode if no raw widget token is available.
- The widget remains an operator-configured service per tenant from the hub admin side.
