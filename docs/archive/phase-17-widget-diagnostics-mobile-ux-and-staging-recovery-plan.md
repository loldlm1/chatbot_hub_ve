# Plan: Phase 17 Widget Diagnostics, Mobile UX, And Staging Recovery

**Generated**: 2026-05-12
**Estimated Complexity**: High
**Status**: Complete - Archived

## Overview

Phase 17 fixes the currently observed staging widget failure and turns that failure mode into a permanent, operator-visible diagnostic workflow. The immediate staging symptom is that the Spree Store VE storefront renders the Chatbot Hub widget loader, but Hub returns `401 Unauthorized` for `GET /api/v1/widget/config`, so the widget falls back to default copy, shows `No disponible`, hides tenant suggested prompts, and cannot answer messages.

This phase should improve the Hub-owned iframe widget without expanding the read-only e-commerce contract. The widget remains Hub-hosted, iframe-isolated, token-authenticated, origin-validated, and tenant-configured. Rails continues to render the install snippet and owns the current stored browser widget token, but Hub owns token validation, admin diagnostics, widget UI, frame sizing, session resume, RAG, LLM calls, and public widget APIs.

The UX target is a compact, non-intrusive ecommerce assistant:

- Closed state is a small icon/status bubble by default.
- Desktop hover or keyboard focus may expand the closed bubble to show label and status.
- Mobile closed state does not hover-expand.
- Open desktop and tablet state is a floating rounded panel.
- Open phone state is a keyboard-safe bottom sheet that keeps a small amount of storefront context visible when possible.
- Suggested prompts, welcome copy, assistant label, and theme continue to come only from Hub tenant widget settings.

## Research Findings

- Staging storefront `http://82.39.186.26:34159/` renders `http://82.39.186.26:34160/widget/v1/embed.js` with tenant `ten_g6PuNsp2Cjaz4cpT`.
- Hub health endpoints are up:
  - `GET /up` returns 200.
  - `GET /api/v1/status` returns 200.
- Hub frame CSP allows the storefront origin:
  - `frame-ancestors 'self' http://82.39.186.26:34159`.
- Widget config requests return 401 with the currently rendered Rails widget token.
- Browser smoke confirmed repeated `401 /api/v1/widget/config?tenant_public_id=...` across desktop, phone, tablet, and short keyboard-like viewport.
- Browser smoke confirmed the open desktop panel has `border-radius: 0px` because the iframe is 410px wide and the internal CSS `@media (max-width: 520px)` rule treats the frame as mobile.
- Browser smoke confirmed route navigation re-creates the frame and re-runs config load, so users see the boot/error state again.
- Current widget settings support suggested prompts, but prompts cannot render when config authentication fails.

## Planning References

- `AGENTS.md`
- `docs/security.md`
- `docs/ecommerce-integration-contract.md`
- `docs/next-integration-roadmap.md`
- `docs/archive/phase-12-custom-tenant-chat-widget-plan.md`
- `docs/archive/phase-13-widget-ai-product-polish-and-tenant-onboarding-plan.md`
- Current widget runtime:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/*`
  - `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_cors.ex`
- Current admin surfaces:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/api_keys_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/connections_live/index.ex`
- Current tests:
  - `test/chatbot_hub_ve/widget_test.exs`
  - `test/chatbot_hub_ve/api_keys_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
  - `test/chatbot_hub_ve_web/plugs/widget_auth_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/api_keys_live_test.exs`

## External Reference Notes

- Phoenix 1.8 docs keep API requests in JSON pipelines and browser/frame requests in explicit HTML pipelines, which matches the current route split.
- Rails 8 docs continue to support ERB partial rendering and integration tests for response assertions, which informs the connected Spree plan.
- Current major widget products expose separate desktop/mobile visibility or position options, custom launchers, home screens/conversation starters, and install snippets on every page. Phase 17 should adopt the interaction principles, not copy third-party UI.

## Clarified Decisions

- Include both immediate staging recovery and permanent diagnostics.
- Immediate config repair means rotate or correct the invalid staging widget token/origin setup.
- Permanent diagnostics means authenticated operators can detect stale, revoked, wrong-tenant, wrong-origin, disabled-tenant, and disabled-widget conditions before release.
- Phone UX should use a bottom-sheet model by default, not an automatic full-screen takeover. It may temporarily use the full visual viewport only when the browser keyboard leaves too little space.
- Tablet UX should use the desktop-style floating rounded panel.
- Closed launcher should be compact by default and desktop hover/focus expands it. Responsive/mobile should not expand on hover.
- Suggested prompts remain Hub-controlled.
- This plan becomes Phase 17 and moves existing Usage, Retention, And Observability to Phase 18.
- The connected Rails plan should add a secure staging smoke/admin check for the rendered widget token without printing the raw token.

## Prerequisites

- Phase 16 is complete.
- Current staging Hub and Spree deployments remain reachable:
  - Hub: `http://82.39.186.26:34160/`
  - Storefront: `http://82.39.186.26:34159/`
- An operator can create or rotate a Hub widget token and update the matching Spree store setting.
- No cart, checkout, order mutation, product mutation, or support handoff behavior is added in this phase.
- No React, shadcn/ui, Radix, or new frontend runtime is introduced.
- Raw widget tokens, integration tokens, provider keys, e-commerce credentials, prompts, and customer messages remain excluded from logs, telemetry, rendered HTML, and admin diagnostics output.

## Sprint 1: Widget Auth Diagnostics And Staging Recovery

**Goal**: Make the current `401` staging failure diagnosable and repairable without exposing raw tokens.

**Demo/Validation**:

- An operator can run a Hub admin diagnostic for a tenant, storefront origin, and pasted widget token.
- The diagnostic reports safe failure categories such as token not found, token revoked, wrong token type, missing scope, tenant inactive, origin not allowed, or widget disabled.
- The public widget API still returns generic safe errors to browsers.
- Staging token repair can be verified with a 200 widget config response.

### Task 1.1: Add Safe Widget Token Diagnostic Domain Function

- **Location**:
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - `test/chatbot_hub_ve/api_keys_test.exs`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Add a diagnostic function that validates a raw widget token against tenant public ID, origin, required widget scope, tenant status, origin allowlist, and widget enabled state. It should return typed safe results for admin use only.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Valid token plus allowed origin returns `{:ok, diagnostic}`.
  - Revoked token, wrong token type, missing `widget:chat`, wrong tenant, inactive tenant, missing origin, disallowed origin, and disabled widget settings return typed safe errors.
  - The raw token is never returned in the diagnostic struct/map.
  - Digest, full token, and token prefix/last-four are not logged by the diagnostic.
  - Existing `ApiKeys.verify_widget_token/4` behavior remains unchanged for browser API auth.
- **Validation**:
  - `mix test test/chatbot_hub_ve/api_keys_test.exs`
  - `mix test test/chatbot_hub_ve/widget_test.exs`

### Task 1.2: Add Admin Diagnostic UI On Tenant Detail

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - optional shared component in `lib/chatbot_hub_ve_web/components/admin_components.ex`
- **Description**: Add an operator-only diagnostic panel on tenant detail that accepts storefront origin and widget token, runs the diagnostic function, and displays safe actionable results.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Owner/admin operators can run the check.
  - Viewer operators can see safe connection status summaries but cannot submit raw tokens.
  - The form uses `type="password"` or equivalent masked input for the pasted widget token.
  - The raw token is not stored in assigns after validation beyond the active event handler.
  - Results are explicit enough to distinguish "rotate token" from "add origin" from "enable widget".
  - Audit metadata records that a diagnostic was run without storing token values.
- **Validation**:
  - LiveView tests for valid diagnostic, revoked token, disallowed origin, wrong tenant, and viewer denial.

### Task 1.3: Add Staging Recovery Runbook Section

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/ecommerce-integration-contract.md`
- **Description**: Document the operational recovery steps for the current staging issue: create/rotate Hub widget token, update Spree store widget token, verify origin allowlist, and confirm widget config returns 200.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Runbook explains the difference between browser-safe widget token, Spree e-commerce token, and Hub integration event token.
  - Runbook includes a redaction-safe `curl` example that uses env vars and does not echo token values.
  - Runbook includes expected 200 and safe 401/403 failure meanings.
  - Runbook points to the connected Rails smoke command once that plan is implemented.
- **Validation**:
  - Documentation review against `docs/security.md`.

### Task 1.4: Keep Browser-Facing Errors Generic

- **Location**:
  - `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/error_helpers.ex`
  - `test/chatbot_hub_ve_web/plugs/widget_auth_test.exs`
- **Description**: Confirm or tighten the public widget auth boundary so detailed diagnostic reasons are not exposed to unauthenticated browser requests.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Browser widget API still returns safe `unauthorized`, `forbidden`, or `rate_limited` responses.
  - No response reveals whether a token exists, belongs to another tenant, is revoked, or has an origin mismatch.
  - Auth failure rate limiting still applies.
  - Diagnostic detail is available only in authenticated admin context.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/plugs/widget_auth_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`

## Sprint 2: Closed Launcher And Status UX

**Goal**: Replace the oversized closed launcher with a compact bubble that expands only on desktop hover/focus and aligns status copy cleanly.

**Demo/Validation**:

- Closed desktop launcher defaults to a compact bubble.
- Desktop hover or keyboard focus expands the launcher to show assistant label and status.
- Closed mobile launcher remains compact and does not expand.
- Error state no longer looks like a broken pill with misaligned `No disponible`.

### Task 2.1: Add Loader Resize Modes For Compact, Expanded, And Open States

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
- **Description**: Extend frame-to-loader resize messages so the iframe can request distinct closed compact, closed expanded, and open sizes. Use parent viewport data to decide mobile/tablet/desktop behavior.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Loader starts with compact closed dimensions, for example icon-sized with safe touch target.
  - Frame can request expanded closed dimensions on desktop hover/focus.
  - Mobile never requests hover expansion.
  - Open panel sizing still respects `position` and `zIndex`.
  - Resize messages are ignored unless they come from the Hub frame.
  - Existing `open`, `close`, and `destroy` public API methods keep working.
- **Validation**:
  - `mix assets.build`
  - Browser smoke on desktop and phone.

### Task 2.2: Redesign Closed Launcher Mark, Label, And Status

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Update the closed launcher markup/CSS so compact state shows the assistant icon plus status affordance, and expanded desktop state shows label and status with stable alignment.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Compact state has no large shadow rectangle behind the icon.
  - Expanded desktop state truncates gracefully without covering nearby storefront content unexpectedly.
  - `No disponible` is represented as a clear status, not as misaligned copy.
  - Focus-visible styles remain obvious.
  - Button has a meaningful accessible name containing assistant label and status.
  - Reduced-motion users do not get nonessential animation.
- **Validation**:
  - Browser smoke screenshots for desktop, phone, and tablet.
  - Manual keyboard tab/focus check.

### Task 2.3: Remove Redundant Header Copy

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Avoid rendering `Asistente IA` twice when the kicker and tenant launcher label are identical or semantically redundant.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Header has one primary assistant name.
  - Secondary text is either a short role label such as `Asistente de tienda` or omitted when redundant.
  - Existing tenant `launcher_label` remains the primary display name.
  - Long labels still truncate cleanly.
- **Validation**:
  - `mix test test/chatbot_hub_ve/widget_test.exs`
  - Browser smoke screenshot review.

### Task 2.4: Preserve Hub-Controlled Suggested Prompts

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`
- **Description**: Ensure prompt chips appear when widget config loads and stay hidden only when no prompts are configured or config auth fails.
- **Dependencies**: Sprint 1 staging recovery for real staging prompts.
- **Acceptance Criteria**:
  - Configured prompts render in the empty state.
  - Empty prompt arrays produce a balanced welcome state without a blank prompt container.
  - Prompt click sends the prompt text.
  - Prompt text is escaped and bounded.
  - Prompts remain Hub tenant settings only; no Rails prompt override is added.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`
  - Browser smoke after staging token repair.

## Sprint 3: Responsive Panel, Rounded Corners, And Keyboard Safety

**Goal**: Fix desktop rounded corners and mobile/tablet open chat truncation.

**Demo/Validation**:

- Desktop open panel is rounded.
- Tablet open panel is a floating rounded panel.
- Phone open panel is a bottom sheet, not a broken full-page overlay.
- Composer remains reachable when the on-screen keyboard shrinks the visual viewport.

### Task 3.1: Replace Iframe-Width Media Query With Parent Layout Mode

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Stop using the iframe width as the responsive breakpoint for panel styling. Have the loader pass parent viewport/layout mode to the frame, and render CSS based on explicit data attributes such as `data-layout="desktop|tablet|phone"`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Desktop 410px iframe no longer triggers mobile panel styles.
  - Desktop and tablet panels retain border and radius.
  - Phone layout receives phone-specific styles regardless of iframe internal width.
  - Resize/orientation changes update layout mode.
- **Validation**:
  - Browser smoke confirms desktop `.chv-panel` radius is nonzero.
  - Browser smoke confirms phone bottom sheet uses expected dimensions.

### Task 3.2: Implement Phone Bottom Sheet Mode

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Define phone open mode as a bottom sheet with safe-area padding, top rounded corners, and a small visible storefront sliver when viewport height allows.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Phone sheet width is viewport-safe, for example `calc(100vw - 16px)` with 8px side gutters.
  - Height targets roughly 88-92dvh when enough space is available.
  - When the visual viewport is short, the sheet adapts so the composer remains visible.
  - Header close/minimize control is always reachable.
  - No content is hidden behind safe-area inset or browser UI.
  - Body scroll behind the iframe is not trapped by the widget.
- **Validation**:
  - Browser smoke at iPhone SE dimensions.
  - Browser smoke at short keyboard-like viewport.

### Task 3.3: Keep Tablet As Floating Panel

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/css/widget.css`
- **Description**: Treat tablet-width viewports as floating panel mode rather than phone sheet mode.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Tablet open panel uses fixed/floating width and rounded corners.
  - Tablet panel stays within viewport with margins.
  - Tablet panel does not cover the entire storefront unless the viewport is genuinely narrow.
- **Validation**:
  - Browser smoke at 768x1024 and a landscape tablet-like viewport.

### Task 3.4: Make Composer Keyboard-Safe

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Use visual viewport sizing where available and CSS grid constraints so the message composer stays visible on mobile keyboards.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Composer remains inside the visible sheet.
  - Textarea and send button do not overlap.
  - Long placeholder text truncates or wraps cleanly.
  - Touch targets remain at least practical mobile size.
  - Enter/send behavior still works.
- **Validation**:
  - Browser smoke at short viewport.
  - Manual real-device or emulator check before staging signoff.

## Sprint 4: Route Reload, Config Cache, And Session Resume

**Goal**: Make route changes feel continuous even when the storefront performs full page navigations and recreates the iframe.

**Demo/Validation**:

- First page load may show a brief boot state.
- Later route changes render from cached safe config immediately and refresh in the background.
- Existing session ID and recent safe UI state resume without exposing transcripts or secrets.

### Task 4.1: Cache Public Widget Config In Browser Storage

- **Location**:
  - `assets/js/widget_frame.js`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs`
- **Description**: Cache successful public widget config by tenant and parent origin with a conservative TTL. Use the cached config for immediate paint on route changes, then refresh from the API.
- **Dependencies**: Sprint 1 for valid staging config.
- **Acceptance Criteria**:
  - Cache key includes tenant public ID and parent origin.
  - Cache stores only public config fields already returned to the widget.
  - Cache does not store raw tokens.
  - Disabled widget state invalidates or overrides cached enabled state after refresh.
  - Expired cache falls back to normal boot.
- **Validation**:
  - Browser smoke route navigation shows no repeated visible `Preparando chat...` after first valid load.

### Task 4.2: Persist Open/Closed State Conservatively

- **Location**:
  - `assets/js/widget_frame.js`
- **Description**: Persist whether the panel was open for same-tenant, same-origin navigation, while avoiding surprise reopening after long idle periods.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - State key includes tenant and origin.
  - Open state has a short TTL.
  - Closed remains the default for first-time visitors.
  - Checkout/cart paths can opt out later through config if needed, but no checkout mutation is added now.
- **Validation**:
  - Browser smoke home to product route.
  - Browser smoke product route back to home.

### Task 4.3: Add Safe Recent Message Resume

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `assets/js/widget_frame.js`
- **Description**: Provide a bounded safe recent-message snapshot for an existing widget session so the UI can restore recent redacted turns after a route change.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Snapshot requires valid widget auth, tenant scope, origin validation, and session ownership.
  - Snapshot returns only bounded redacted recent messages and public citation metadata.
  - Snapshot does not return raw prompts, raw provider payloads, internal message IDs, token metadata, or credentials.
  - Expired/closed sessions return existing safe session errors.
  - The frontend handles missing snapshot support gracefully.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

### Task 4.4: Make Boot/Error Copy Less Jarring

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Replace repeated full boot copy with a compact loading affordance and keep errors recoverable.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Closed cached state does not visibly show `Preparando chat...`.
  - Open loading state is understandable but compact.
  - Error state offers retry through normal message send or a visible retry action if config failed.
  - Public copy does not expose auth internals.
- **Validation**:
  - Browser smoke with valid config.
  - Browser smoke with intentionally invalid token in test/stub context.

## Sprint 5: Automated QA, Staging Smoke, And Release Readiness

**Goal**: Make the widget fix testable locally and against staging before Phase 18 begins.

**Demo/Validation**:

- Mix tests cover auth diagnostics, public auth privacy, widget config, session resume, and admin diagnostic UI.
- Asset build succeeds.
- Browser QA validates desktop, phone, tablet, short viewport, route navigation, prompts, rounded corners, and error states.
- Staging smoke proves Hub and Spree are aligned.

### Task 5.1: Add Focused Widget Browser Smoke Harness

- **Location**:
  - `.qa/web/` or project-native QA path if introduced later
  - `docs/deployment/staging-runbook.md`
- **Description**: Add or document a deterministic Playwright smoke that targets a base storefront URL and validates the embedded widget from outside the iframe.
- **Dependencies**: Sprints 2-4.
- **Acceptance Criteria**:
  - Smoke can target staging storefront `http://82.39.186.26:34159/`.
  - Checks widget script presence, iframe presence, config status, closed size, open size, panel radius, prompt count, and route navigation behavior.
  - Artifacts are captured only on failure.
  - Output is compact PASS/FAIL and redacts tokens.
- **Validation**:
  - `BASE_URL=http://82.39.186.26:34159 ...` smoke command documented and run after deploy.

### Task 5.2: Add Visual Regression Checklist For Manual Screenshots

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a short screenshot checklist for the exact viewport classes that failed during research.
- **Dependencies**: Sprints 2-4.
- **Acceptance Criteria**:
  - Checklist includes desktop, iPhone SE, tablet portrait, and short keyboard viewport.
  - Checklist names what must be visible: compact launcher, no redundant header, prompts after config, rounded desktop/tablet panel, keyboard-safe composer.
  - Checklist avoids storing tokens or sensitive chat content in screenshots.
- **Validation**:
  - Documentation review.

### Task 5.3: Run Focused Local Verification

- **Location**:
  - Existing test files and assets.
- **Description**: Run the narrowest meaningful local checks after implementation.
- **Dependencies**: All implementation tasks.
- **Acceptance Criteria**:
  - Relevant Mix tests pass.
  - `mix assets.build` passes.
  - `mix format --check-formatted` or `mix format` is clean.
  - Any skipped `mix precommit` reason is documented.
- **Validation**:
  - `mix test test/chatbot_hub_ve/api_keys_test.exs test/chatbot_hub_ve/widget_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_config_controller_test.exs test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - `mix assets.build`

### Task 5.4: Run Cross-App Staging Smoke

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - connected Spree plan smoke command
- **Description**: After Hub and Spree deployments, verify that the storefront-rendered widget token can fetch Hub config and the UI renders expected tenant settings.
- **Dependencies**: Hub deployment plus connected Rails smoke plan.
- **Acceptance Criteria**:
  - Hub config endpoint returns 200 for the storefront-rendered token.
  - Prompt count is greater than zero when tenant settings include prompts.
  - Closed launcher is compact.
  - Desktop/tablet panel radius is nonzero.
  - Phone composer is visible in short viewport.
  - Message send reaches the configured assistant path or returns a safe expected provider/budget error.
- **Validation**:
  - Staging Playwright smoke.
  - Rails redaction-safe widget smoke.

## Sprint 6: Phase 17 Completion, Turbo-Aware Runtime, And Staging Signoff

**Goal**: Close the remaining Phase 17 audit gaps without moving Usage, Retention, And Observability out of Phase 18 again.

**Demo/Validation**:

- Hub diagnostics distinguish disabled widget settings from token/origin failures.
- Session restore hydrates bounded redacted messages before the next customer send after route reload or Turbo navigation.
- Snapshot JSON exposes only redacted message text and public citation metadata.
- Loader remains idempotent across full reloads, history navigation, Turbo navigation, and future SPA-style history changes.
- Phone bottom sheet prioritizes composer visibility when the keyboard creates a short visual viewport.
- Compact Playwright smoke validates the real Rails staging storefront after deploy.

### Task 6.1: Finish Disabled Widget Diagnostics

- **Location**:
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `test/chatbot_hub_ve/api_keys_test.exs`
- **Description**: Add a widget settings diagnostic check to the admin-only token diagnostic path without changing public widget API auth behavior.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Enabled widget settings return an `ok` check.
  - Disabled widget settings return an explicit `widget_settings` error.
  - Missing settings are treated as default enabled settings without creating rows as a side effect.
  - Audit metadata still excludes raw token values and token hints.
- **Validation**:
  - `mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 6.2: Make Widget Session Restore Safe And Origin-Owned

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `assets/js/widget_frame.js`
- **Description**: Restore existing sessions before a new message is appended, enforce session origin ownership, and keep expired or closed sessions recoverable by clearing the browser session key.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Restore requires valid widget auth, tenant scope, origin allowlist, and matching session origin.
  - Route reload or Turbo navigation hydrates prior safe messages before the next send.
  - Cross-origin session replay inside the same tenant returns the existing safe `not_found` response.
  - Missing, closed, or expired stored sessions do not block a new session.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - Compact Playwright route-navigation smoke after deploy.

### Task 6.3: Narrow Session Snapshot Metadata

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Keep the session snapshot payload limited to redacted message content and public product citation metadata.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - User messages return no user metadata beyond redacted text and sequence.
  - Assistant restore payload omits provider, model, token counts, cost, retrieval trace IDs, tenant IDs, and internal e-commerce IDs.
  - Assistant restore payload may include up to five public citation maps with browser-safe product fields.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

### Task 6.4: Add Turbo And Future Framework Navigation Hooks

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
- **Description**: Make the loader idempotent and refresh page context across full reloads, browser history navigation, Turbo events, and future frameworks that use `history.pushState` or `history.replaceState`.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Re-rendered snippets reuse a matching mounted widget instead of duplicating iframes.
  - Stale Turbo snapshot containers are removed before mounting a new widget.
  - `pushState`, `replaceState`, `popstate`, `hashchange`, `turbo:load`, and `turbo:render` refresh page context.
  - The frame accepts page-context refresh messages only from the established parent origin.
  - Existing `open`, `close`, `destroy`, and `refresh` APIs keep working.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright route-navigation smoke after deploy.

### Task 6.5: Finalize Phone Bottom Sheet Keyboard Safety

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/css/widget.css`
- **Description**: Remove hard phone open-state minimums that can exceed the visual viewport and follow the selected UX rule: preserve a storefront sliver when height allows, but prioritize composer visibility when keyboard height is short.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Normal phone viewport uses a bottom sheet around 90dvh.
  - Short visual viewport never forces the iframe taller than the available viewport minus gutters.
  - Header close/minimize control and composer remain inside the visible frame.
  - Tablet remains a floating rounded panel.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright phone and short-viewport smoke after deploy.

### Task 6.6: Add Compact Staging Playwright Smoke

- **Location**:
  - `.qa/web/`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a small Playwright harness that targets the real Rails storefront and validates the Hub-owned widget shell from outside the iframe.
- **Dependencies**: Tasks 6.1-6.5.
- **Acceptance Criteria**:
  - Smoke defaults to `http://82.39.186.26:34159/` and accepts `BASE_URL`.
  - Checks one loader script, one iframe, successful config response, compact launcher, prompts, desktop/tablet rounded panel, phone bottom sheet, short viewport composer visibility, and route/context refresh behavior.
  - Output remains compact and artifacts are captured only on failure.
  - No raw widget token is printed or stored by the smoke.
- **Validation**:
  - `cd .qa/web && npm ci && npx playwright install chromium`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test -- --project=chromium`

## Sprint 7: Manual QA Follow-up, Visual Shell Polish, And Mobile Input Stability

**Goal**: Close the post-deploy manual QA issues found on the Rails staging storefront and Hub admin live preview before Phase 17 is considered complete.

**Demo/Validation**:

- Closed launcher renders as a compact circular bubble without a clipped rectangular shadow surface.
- Desktop hover expansion is restrained, desktop-only, and does not shift the launcher upward.
- Open panel keeps rounded shape without an obvious square shadow box.
- Closing the panel does not briefly render a large open-size launcher shell.
- Hub admin live preview closed state matches the storefront launcher behavior instead of stretching into a large oval.
- Touch devices do not run hover expansion and do not lose composer focus when the visual viewport changes for the soft keyboard.
- Compact Playwright smoke covers desktop, tablet, phone, short phone, close/reopen, and touch no-hover regressions after staging deploy.

### Task 7.1: Document And Reproduce Manual QA Findings

- **Location**:
  - `docs/archive/phase-17-widget-diagnostics-mobile-ux-and-staging-recovery-plan.md`
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
- **Description**: Classify the desktop, admin preview, mobile, and tablet findings as Hub widget shell issues unless implementation proves a Rails storefront conflict.
- **Dependencies**: Sprint 6 staging signoff.
- **Acceptance Criteria**:
  - Findings are captured as Phase 17 completion work, not moved to Phase 18.
  - Rails ownership is reserved only for snippet duplication, stale token rendering, or storefront-specific event conflicts.
  - Hub-owned issues have direct CSS, loader, frame, or preview acceptance criteria.
- **Validation**:
  - Manual review of this sprint section before implementation.

### Task 7.2: Remove Clipped Shadow Box From Closed Launcher And Open Panel

- **Location**:
  - `assets/css/widget.css`
  - `assets/js/widget_loader.js`
- **Description**: Reduce or remove shadows that are clipped by the iframe boundary and make the launcher/panel read as rectangular boxes. Keep enough border/elevation to separate the widget from the storefront without visible square clipping.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Compact launcher has no obvious rectangular shadow surface.
  - Expanded launcher keeps its pill outline without a heavy glow.
  - Open panel keeps rounded corners and does not show a square shadow box at the iframe edge.
  - Existing high z-index isolation and transparent iframe background remain unchanged.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright closed/open shell checks.
  - Manual desktop screenshot check on staging.

### Task 7.3: Make Desktop Hover Expansion Restrained And Desktop-Only

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Allow hover/focus expansion only for desktop fine-pointer environments. Remove vertical movement and soften the expanded launcher dimensions so it does not feel aggressive.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Desktop mouse hover expands the launcher without translating upward.
  - Tablet and phone touch modes never expand the launcher before open.
  - Keyboard focus expansion is limited to desktop/fine-pointer conditions.
  - Expanded launcher remains aligned with the same bottom edge as the compact launcher.
- **Validation**:
  - `mix assets.build`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test -- --project=chromium`
  - Full compact viewport smoke after staging deploy.

### Task 7.4: Remove Close-State Large Launcher Flash

- **Location**:
  - `assets/js/widget_frame.js`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Reorder close rendering so the parent iframe is resized back to compact before the closed launcher is painted. Avoid the open-size shell briefly showing a large centered bubble.
- **Dependencies**: Task 7.3.
- **Acceptance Criteria**:
  - Closing the panel leaves no visible large oval or open-size launcher flash.
  - Final closed iframe size returns to compact dimensions.
  - The persisted open/closed UI state still works across route reloads and Turbo navigation.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright close/reopen check.
  - Manual desktop close animation check on staging.

### Task 7.5: Fix Hub Admin Live Preview Closed State

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
- **Description**: Keep preview mode using the same frame code while constraining the closed launcher to storefront-like compact dimensions inside the full preview iframe. Preserve the currently correct open preview panel behavior.
- **Dependencies**: Task 7.4.
- **Acceptance Criteria**:
  - Closed live preview shows the compact launcher at the preview edge, not a full-card oval.
  - Open live preview still fills the preview card as a representative panel.
  - Preview mode does not require a widget token and does not expose any raw token values.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - Manual admin live preview check after staging deploy.

### Task 7.6: Stabilize Mobile And Tablet Composer Focus

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Prevent touch hover expansion and avoid re-rendering the composer during visual viewport resize events caused by mobile keyboards. Do not auto-focus the composer on phone/tablet open; let the customer tap the input intentionally.
- **Dependencies**: Task 7.5.
- **Acceptance Criteria**:
  - Tapping the launcher on phone/tablet opens the panel directly without an expanded intermediate launcher.
  - The soft keyboard does not immediately collapse because the textarea was replaced during visual viewport resize.
  - Desktop may still focus the composer after open.
  - Phone short-viewport sizing continues to keep the composer visible.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright phone and short-phone smoke.
  - Manual real phone/tablet keyboard QA after staging deploy.

### Task 7.7: Staging Redeploy And Manual QA Signoff

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `.qa/web/`
- **Description**: Deploy the Sprint 7 Hub fixes to staging, run Rails smoke and compact Playwright smoke, then hand off the remaining manual browser QA checklist.
- **Dependencies**: Tasks 7.2-7.6.
- **Acceptance Criteria**:
  - Staging Hub runs the Sprint 7 commit.
  - Rails widget smoke still returns script/config PASS without printing raw tokens.
  - Full compact Playwright viewport smoke passes.
  - Manual QA is explicitly requested for desktop close animation, admin live preview, and real mobile/tablet keyboard behavior.
- **Validation**:
  - `mix precommit`
  - `CHATBOT_HUB_STOREFRONT_URL=http://82.39.186.26:34159 /home/loldlm/rails_projects/spree_store_ve/bin/chatbot-hub-widget-smoke`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

## Sprint 8: Final Launcher Microinteractions, Notification Badge, And Product Card Preview

**Goal**: Complete the final Phase 17 widget polish pass after manual QA confirmed mobile keyboard stability and identified remaining desktop launcher, unread notification, icon, and product recommendation preview gaps.

**Demo/Validation**:

- Desktop hover expands with a smooth reveal, not a sudden or bouncing size jump.
- Expanded launcher status text is optically aligned and uses a single clear status row.
- Closing the open panel does not paint a large closed launcher during iframe resize.
- Compact launcher uses a chat-plus-AI glyph instead of a sparkle-only mark.
- Assistant-ready state uses an unread badge/count rather than changing the availability dot color.
- Product recommendations render as read-only product cards with safe links only; cart mutation remains out of scope.
- Compact Playwright smoke covers hover smoothness basics, unread badge behavior, icon presence, product card preview, close-to-compact behavior, and all existing viewport checks.

### Task 8.1: Smooth Desktop Launcher Reveal

- **Location**:
  - `assets/js/widget_loader.js`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Replace the abrupt expanded launcher hover with a restrained desktop-only reveal. The avatar should stay visually anchored while the label and status text fade/slide in.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - Hover expansion remains desktop/fine-pointer only.
  - Width transitions around 180-220ms with non-bouncy easing.
  - Height and bottom edge remain stable.
  - Label/status copy appears smoothly without layout jump.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright desktop hover checks.
  - Manual desktop hover QA after staging deploy.

### Task 8.2: Align Expanded Launcher Status Row

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Render the expanded launcher copy as a clear two-row stack with the availability dot aligned to the secondary status label.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - `Asistente IA` and the status row are vertically centered inside the pill.
  - The secondary dot is centered with the status text.
  - The compact state dot is hidden only when expanded copy is visible.
  - `Respuesta lista` appears as text only when an unread assistant response exists.
- **Validation**:
  - `mix assets.build`
  - Manual desktop expanded launcher QA.

### Task 8.3: Add Chat Plus AI Launcher Glyph

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Replace the sparkle-only launcher mark with a white chat glyph that includes one AI sparkle and two message dots, while preserving the current blue circular avatar and separate status dot.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Compact icon clearly reads as a chat at 48px.
  - Icon keeps at least one AI sparkle.
  - No mascot or robot styling is introduced.
  - The same glyph renders in compact launcher, expanded launcher, panel header avatar, and admin live preview.
  - No external image asset is added.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright icon presence check.
  - Manual screenshot QA.

### Task 8.4: Replace Ready Color Shift With Unread Badge

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Follow common chat launcher behavior by showing a numeric unread badge when an assistant response finishes while the panel is closed. Keep availability status color separate from unread state.
- **Dependencies**: Tasks 8.2 and 8.3.
- **Acceptance Criteria**:
  - Compact launcher shows `1`, `2`, ... `9+` for unread assistant responses.
  - The unread badge clears when the customer opens the widget.
  - `ready` state keeps the availability dot green.
  - `cancelled`, `degraded`, and `error` keep their status colors.
  - Unread count can survive same-origin route reload or Turbo navigation through existing UI state storage.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright unread badge check.
  - Manual closed-response QA on staging.

### Task 8.5: Reduce Close-State Launcher Flash Further

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/js/widget_loader.js`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Add a short closing transition state so the parent iframe returns to compact size before the closed launcher is painted. Avoid rendering a large closed bubble during the resize window.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Close action paints no large compact launcher inside the open-size frame.
  - Reduced-motion users do not get unnecessary delayed rendering.
  - Final iframe size is compact and still passes the existing close check.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright close check.
  - Manual desktop close animation QA.

### Task 8.6: Render Read-Only Product Recommendation Cards

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Upgrade assistant citation rendering from compact source chips to product recommendation cards with browser-safe public fields. Keep `View product` as the only customer action for Phase 17.
- **Dependencies**: Task 8.3.
- **Acceptance Criteria**:
  - Product recommendations render as horizontally scrollable cards when citation payloads include title and public URL or public metadata.
  - Cards can show title, price, stock, optional image, and a short recommendation reason when available.
  - Primary action is `Ver producto` for safe public URLs.
  - `Agregar al carrito` is not implemented in Phase 17 and remains documented as future contract work.
  - Assistant citation payload handling remains limited to browser-safe public fields.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright direct preview/product-card rendering check.
  - Manual product recommendation preview QA.

### Task 8.7: Staging Redeploy And Final Phase 17 Manual QA

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `.qa/web/`
- **Description**: Deploy the Sprint 8 Hub polish to staging, rerun Rails and Playwright smoke, and hand off the final manual QA checklist for desktop microinteractions and product card presentation.
- **Dependencies**: Tasks 8.1-8.6.
- **Acceptance Criteria**:
  - Staging Hub runs the Sprint 8 commit.
  - Rails widget smoke still returns script/config PASS without printing raw tokens.
  - Full compact Playwright viewport smoke passes.
  - Manual QA is explicitly requested for desktop hover feel, close flash, unread badge, admin live preview, and real product recommendation presentation.
- **Validation**:
  - `mix precommit`
  - `CHATBOT_HUB_STOREFRONT_URL=http://82.39.186.26:34159 /home/loldlm/rails_projects/spree_store_ve/bin/chatbot-hub-widget-smoke`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

## Sprint 9: Final Visual Alignment, Streaming Scroll, And Admin Product Preview

**Goal**: Close the final manual QA polish findings before Phase 17 signoff: optical launcher glyph centering, clearer expanded status placement, stable live-response scroll behavior, and an admin-only product recommendation preview that can render one to five sample products.

**Demo/Validation**:

- Compact launcher glyph is optically centered inside the blue mark.
- Expanded launcher renders `Asistente IA` and `En linea` as a centered two-line stack instead of a floating status row.
- Live assistant responses stay visible while streaming when the user is already at the bottom of the transcript.
- If a user manually scrolls away from the bottom during streaming, the widget preserves their scroll position and offers a small jump-to-latest control.
- Hub admin live preview includes the prompt `Vista previa de 3 productos`; typing `Vista previa de 1 producto` through `Vista previa de 5 productos` renders that exact number of sample read-only product cards.
- Product preview remains admin/preview-only and does not add fake recommendation behavior to the Rails storefront.
- Add-to-cart remains out of Phase 17 because the current e-commerce integration contract is read-only.

### Task 9.1: Optical Center Launcher Glyph

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Adjust the chat-plus-AI SVG and mark layout so the white bubble reads centered inside the circular avatar in compact launcher, expanded launcher, panel header, and admin live preview.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - The glyph no longer appears shifted down or left inside the blue mark.
  - The status dot remains anchored to the outer ring and does not affect icon centering.
  - The icon still includes a visible AI sparkle and reads as a chat mark at compact size.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright glyph presence check.
  - Manual desktop/admin preview screenshot QA.

### Task 9.2: Center Expanded Launcher Status Stack

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Rework the expanded launcher copy into a title/status stack where the status row is centered under the assistant label. Keep the compact status dot separate from the expanded status row.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - `Asistente IA` is the primary row.
  - `En linea`, `Buscando`, `Respuesta lista`, `Detenido`, and error/degraded statuses align visually under the title.
  - Expanded status text does not drift toward the icon or compete with the unread badge.
  - Mobile/tablet launcher remains compact with no hover expansion.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright hover check.
  - Manual desktop hover QA.

### Task 9.3: Stabilize Streaming Transcript Scroll

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Replace unconditional transcript scroll-to-bottom with pinned-scroll behavior. Keep the newest streaming text visible only when the user was already near the bottom; preserve manual scroll position otherwise and expose a small jump-to-latest control.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - Sending a message pins the thread to the newest assistant response.
  - Streaming deltas do not visibly scroll up and down.
  - Manual upward scrolling during streaming is respected.
  - Jump-to-latest returns the transcript to the current response.
  - Reduced-motion users do not get smooth scrolling animations.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright transcript/composer visibility checks.
  - Manual staging QA while the assistant is building a response.

### Task 9.4: Add Admin-Only Product Recommendation Preview Prompt

- **Location**:
  - `assets/js/widget_frame.js`
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_html/show.html.heex`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Add a deterministic preview-mode prompt for product-card QA. The admin preview should show `Vista previa de 3 productos` by default and accept typed counts from one to five products.
- **Dependencies**: Task 9.3.
- **Acceptance Criteria**:
  - Admin live preview shows `Vista previa de 3 productos` as a suggested prompt.
  - Typing `Vista previa de 1 producto`, `Vista previa de 2 productos`, `Vista previa de 3 productos`, `Vista previa de 4 productos`, or `Vista previa de 5 productos` renders the matching number of cards.
  - The same product-card renderer is used as real assistant citations.
  - Sample cards can show `Ver producto` links using safe public placeholder URLs.
  - The storefront widget path with a real widget token does not use preview-only fake product responses.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright direct preview product-count check.
  - Manual admin live preview QA.

### Task 9.5: Staging Redeploy And Final Manual QA Handoff

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `.qa/web/`
- **Description**: Deploy the Sprint 9 Hub polish to staging, rerun Rails widget smoke and compact Playwright smoke, then hand off the exact admin preview product prompts and final manual QA checklist.
- **Dependencies**: Tasks 9.1-9.4.
- **Acceptance Criteria**:
  - Staging Hub runs the Sprint 9 commit.
  - Rails widget smoke still returns script/config PASS without printing raw tokens.
  - Full compact Playwright viewport smoke passes.
  - Manual QA explicitly covers compact glyph centering, expanded launcher status alignment, streaming scroll, admin preview product counts, and mobile keyboard regression.
- **Validation**:
  - `mix precommit`
  - `CHATBOT_HUB_STOREFRONT_URL=http://82.39.186.26:34159 /home/loldlm/rails_projects/spree_store_ve/bin/chatbot-hub-widget-smoke`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

## Sprint 10: Final Launcher Geometry And Product Carousel Polish

**Goal**: Close the final visual QA findings around launcher concentric alignment, unread-badge clipping, and admin preview product-card presentation for three to five products.

**Demo/Validation**:

- Compact launcher reads as clean concentric layers: outer ring, centered blue mark, centered chat AI glyph.
- Unread badge floats above the launcher and is not clipped by the main bubble, iframe, or preview card edge.
- One product renders as a readable single card.
- Two to five products render as a deliberate carousel with visible scroll affordance, all cards reachable, and no accidental right-edge clipping.
- Admin preview close button, send button, product cards, and carousel controls stay inside the iframe shell.
- Rails storefront behavior remains unchanged except for the same launcher/product UI polish.

### Task 10.1: Rebuild Launcher Concentric Geometry

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `assets/js/widget_loader.js`
- **Description**: Split the launcher into an outer overflow-visible button and an inner visual surface so the compact launcher can center the ring, blue mark, and glyph independently from overlay badges/dots.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - Outer closed iframe size gives overlays enough room without changing the visible 72px bubble target.
  - Blue mark is centered inside the outer ring.
  - Chat AI glyph is centered inside the blue mark.
  - Expanded desktop launcher remains smooth and does not shift vertically.
- **Validation**:
  - `mix assets.build`
  - Compact Playwright launcher geometry checks.
  - Manual compact/expanded launcher QA.

### Task 10.2: Float Unread Badge Without Clipping

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `assets/js/widget_loader.js`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Render the unread count as an overlay outside the launcher surface and reserve compact iframe space so `1`, `2`, and `9+` badges are fully visible.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - Badge is not clipped by launcher overflow.
  - Badge is not clipped by the iframe container in storefront or admin preview.
  - Expanded launcher hides the badge while `Respuesta lista` remains visible in the status row.
- **Validation**:
  - Compact Playwright unread badge bounds check.
  - Manual closed-response QA.

### Task 10.3: Polish Product Recommendation Carousel

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Replace the product strip with a clearer carousel presentation for two to five products. Keep the single-card layout readable when only one product is returned.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - One product renders as a single readable card.
  - Two or more products render in a horizontal carousel with deliberate partial next-card hint and scroll controls/affordance.
  - All one to five admin preview cards exist in the DOM and can be reached by horizontal scroll.
  - Cards avoid accidental text clipping for core fields: title, price, stock, reason, and `Ver producto`.
  - `Agregar al carrito` remains out of scope.
- **Validation**:
  - Compact Playwright direct preview product-count and scrollability checks.
  - Manual admin live preview QA with `Vista previa de 1 producto` through `Vista previa de 5 productos`.

### Task 10.4: Add Admin Preview Overflow Regression Checks

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - `assets/css/widget.css`
- **Description**: Strengthen compact browser QA so the preview panel does not clip the close button, send button, carousel controls, or product cards at the right edge.
- **Dependencies**: Tasks 10.1-10.3.
- **Acceptance Criteria**:
  - Close button remains fully visible in admin preview.
  - Send button remains fully visible in admin preview.
  - Product carousel remains inside the panel bounds.
  - Staging viewport smoke still passes for desktop, tablet, phone, and short-phone.
- **Validation**:
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

### Task 10.5: Staging Cleanup, Redeploy, And Final Manual QA Handoff

- **Location**:
  - `.qa/web/`
  - staging Kamal host
- **Description**: Prune Hub staging containers/images safely, deploy Sprint 10, rerun Rails and Playwright smoke, and hand off the final manual QA checklist.
- **Dependencies**: Tasks 10.1-10.4.
- **Acceptance Criteria**:
  - Cleanup is scoped to Hub staging app artifacts and does not remove Postgres volumes or unrelated app containers.
  - Staging Hub runs the Sprint 10 commit.
  - Rails widget smoke still returns script/config PASS without printing raw tokens.
  - Compact Playwright smoke passes.
  - Manual QA explicitly covers launcher concentric alignment, unread badge visibility, and 1-5 product preview carousel behavior.
- **Validation**:
  - `mix precommit`
  - `CHATBOT_HUB_STOREFRONT_URL=http://82.39.186.26:34159 /home/loldlm/rails_projects/spree_store_ve/bin/chatbot-hub-widget-smoke`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

## Sprint 11: Simplified Ecommerce Compact Launcher Policy

**Goal**: Keep the generic Hub widget predictable across ecommerce storefronts
by applying host overlap mitigation only to the closed compact launcher, and
only on cart/checkout surfaces where a blocked CTA can prevent purchase
completion.

**Demo/Validation**:

- Catalog/product/homepage sections keep the launcher in the configured dock
  even when product-card CTAs or prices are nearby.
- The open chat panel is user-invoked and does not run host CTA/protected-content
  collision avoidance.
- Desktop hover-expanded launcher does not run host CTA/protected-content
  collision avoidance.
- Cart page, checkout pages, and visible cart drawers hide the closed compact
  launcher when the default dock overlaps a hard/protected cart/checkout region.
- The compact launcher reappears after the cart/checkout overlap is gone.

### Task 11.1: Preserve Generic Host Contract

- **Location**:
  - `assets/js/widget_loader.js`
  - `docs/archive/phase-17-widget-diagnostics-mobile-ux-and-staging-recovery-plan.md`
- **Description**: Treat Rails/Spree as one host implementation of a generic
  ecommerce contract. Keep selectors and marker names host-provided, not
  framework-coupled.
- **Acceptance Criteria**:
  - Hub continues to read `data-clearance-selector` and
    `data-protected-content-selector` from the embed script.
  - The new policy version is handled explicitly and legacy v2 clients retain
    the previous stable-placement behavior.
  - No Spree-specific selectors are hard-coded beyond the generic marker values
    supplied by the host page.
- **Validation**:
  - Code review for contract boundaries.

### Task 11.2: Implement Hide-Only Compact Policy

- **Location**:
  - `assets/js/widget_loader.js`
- **Description**: For the new policy version, keep the default configured dock
  and hide only the closed compact launcher when it overlaps hard/protected
  cart or checkout regions.
- **Acceptance Criteria**:
  - No opposite-side movement, edge-tab, or vertical lift under the new policy.
  - Product-card soft targets do not move or hide the launcher.
  - Protected product prices do not move or hide the launcher outside
    cart/checkout surfaces.
  - Visible `cart-*` and `checkout-*` hard/protected regions mark the current
    surface as cart/checkout even when the URL path is not `/cart` or
    `/checkout`.
  - Open panel and hover-expanded launcher are exempt.
- **Validation**:
  - `node --check assets/js/widget_loader.js`
  - `mix assets.build`
  - `mix compile --warnings-as-errors`
  - Synthetic Playwright loader geometry checks.

### Task 11.3: Update Browser QA Expectations

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Replace product-card no-overlap assertions with stable-dock
  assertions and cart/checkout compact-hide assertions.
- **Acceptance Criteria**:
  - Smoke confirms the new policy version from the host script.
  - Smoke confirms catalog/product card areas do not move the launcher away from
    the configured dock.
  - Smoke confirms compact launcher hides on cart/checkout overlap.
  - Full widget open/close smoke still passes.
- **Validation**:
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

### Task 11.4: Staging Redeploy And Audit Notes

- **Location**:
  - this plan execution notes
  - Rails active widget diagnostics plan
- **Description**: Deploy the simplified policy to staging, run Rails widget
  smoke and Hub browser smoke, and record results for later audit.
- **Acceptance Criteria**:
  - Staging Hub runs the Sprint 11 commit.
  - Staging Rails emits the Sprint 11 policy value.
  - Rails widget smoke returns PASS without exposing raw token values.
  - Hub focused and full browser smoke pass.
- **Validation**:
  - `CHATBOT_HUB_STOREFRONT_URL=http://82.39.186.26:34159 /home/loldlm/rails_projects/spree_store_ve/bin/chatbot-hub-widget-smoke`
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 npm test`

### Sprint 11 Execution Notes

- PASS: Hub `node --check assets/js/widget_loader.js`.
- PASS: Hub `mix format --check-formatted assets/js/widget_loader.js .qa/web/tests/staging-widget.spec.mjs`.
- PASS: Hub `mix compile --warnings-as-errors`.
- PASS: Hub `mix assets.build`.
- PASS: Synthetic Playwright loader check covered catalog stability, cart compact hide without movement, and open-panel overlap exemption.
- PASS: Deployed Hub staging `03c0f9e0153c1f4ad3c9fa2c2a3edeaa8024bddd`.
- PASS: Verified Rails staging emits `data-clearance-policy="ecommerce-compact-hide-v3"` at `92b0d034d6cef0fdeb75e9337a15c77cfaac492a`.
- PASS: Rails staging widget smoke returned config `200`, enabled widget, 3 prompts, and `bottom_right` position.
- PASS: Hub focused staging compact-hide gate `BASE_URL=http://82.39.186.26:34159/ HUB_URL=http://82.39.186.26:34160 npm test -- --grep "keeps catalog stable"` with `4 passed`.
- PASS: Hub full staging widget smoke `BASE_URL=http://82.39.186.26:34159/ HUB_URL=http://82.39.186.26:34160 npm test` with `9 passed, 3 skipped`.

## Testing Strategy

- Use context/unit tests for token diagnostics, widget settings, session snapshots, and tenant scoping.
- Use controller/plug tests for public API auth privacy, config loading, session resume, and safe error responses.
- Use LiveView tests for admin diagnostic permissions and result rendering.
- Use asset build checks for widget JS/CSS.
- Use staging browser smoke for layout issues that only appear in the real iframe/storefront composition.
- Keep screenshots token-free and customer-message-free.

## Potential Risks And Gotchas

- A stale staging widget token is an operational config issue, but without diagnostics it will recur. This phase must include both repair and prevention.
- The iframe only knows its own width, so CSS breakpoints based only on iframe width misclassify desktop panels as mobile. Parent viewport/layout mode is required.
- Full page navigations cannot keep a live iframe alive. The realistic UX improvement is cached immediate paint plus session/message resume, unless the storefront later adopts a persistent Turbo-compatible loader.
- Browser widget API errors must stay generic. Detailed token diagnostics belong only in authenticated admin flows.
- Local browser QA may not reproduce mobile keyboard behavior perfectly. Staging plus real device or mobile emulator validation should remain part of release signoff.
- Caching widget config can briefly show stale settings. Use conservative TTL and background refresh, and let disabled/error states override cache after refresh.
- Recent message resume must not expand retention beyond existing bounded redacted message policy.

## Rollback Plan

- Revert widget JS/CSS changes to the previous loader/frame assets and rebuild/digest assets.
- Disable the admin diagnostic panel route/rendering while keeping underlying token verification unchanged.
- Clear browser storage keys with prefix `chv:` during QA if cached config causes confusion.
- Rotate the staging widget token again if a bad token was copied to Spree.
- If session snapshot behavior causes risk, disable the frontend restore path while keeping existing session creation/resume behavior.
