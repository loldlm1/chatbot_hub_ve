# Phase 28 Follow-Up: Widget Runtime QA And Audit Clarity

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: Implemented

## Overview

This follow-up hardens the storefront widget behavior found during manual Phase
28 QA. The tenant expertise and planned workflow are working, but three
operator-visible issues make QA harder to trust:

- `planned_answer` creates one shopper-visible chat turn, while the internal
  runtime correctly runs planner, server tools, and answer attempts. Admin and
  QA output must make that distinction obvious.
- Product recommendation images are blocked by the widget iframe CSP when the
  storefront image origin is an allowed tenant HTTP origin, as in staging.
- Opening a product in a new tab briefly renders the default empty chat before
  the stored session snapshot is restored.
- Live QA should use the same durable widget-turn path as real storefront chat.
  Older direct-response evaluation paths are too easy to confuse with manual QA
  because they skip widget turns, workflow steps, restore behavior, retry state,
  and admin parity.

The goal is a small, testable runtime polish sprint that keeps the Phase 28
prompt model intact while making the widget and audit surfaces match how
operators actually validate the product.

## Prerequisites

- Phase 28 generalized tenant expertise has been deployed to staging.
- Staging tenant `ten_g6PuNsp2Cjaz4cpT` remains configured for live widget QA
  with `planned_answer` and `cerebras/gpt-oss-120b`.
- Tenant origins remain the source of truth for which storefronts may embed the
  widget and load product media.
- No raw prompts, provider payloads, credentials, widget tokens, or full
  unredacted customer transcripts are added to logs, browser payloads, or docs.

## Sprint 1: Plan And Runtime Ownership

**Goal**: Make the manual QA findings explicit and pin the runtime ownership
model before code changes.

**Demo/Validation**:

- Roadmap links this follow-up from Phase 28.
- Staging runbook explains that one shopper turn can have multiple internal
  phases.
- Live QA instructions prefer widget-turn evaluation only.

### Task 1.1: Add follow-up plan and roadmap link

- **Location**:
  - `docs/phase-28-follow-up-widget-runtime-qa-and-audit-clarity-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document the follow-up scope, risks, acceptance criteria, and
  validation path.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Phase 28 remains the parent work.
  - The follow-up is explicitly about widget runtime QA and audit clarity, not
    prompt reshaping.
  - The plan calls out CSP, image fallback, restore hydration, audit wording,
    and widget-turn-only live QA parity.
- **Validation**:
  - Documentation review.

### Task 1.2: Update staging runbook QA guidance

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Clarify manual QA steps for planned widget turns and
  recommended product cards.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `planned_answer` is described as one visible turn with internal planner,
    tool, and answer phases.
  - QA checklist includes no broken card images and no empty-chat restore flash.
  - Live QA commands use widget-turn harnesses; direct-response checks are
    documented as deprecated or low-level only.
- **Validation**:
  - Documentation review.

## Sprint 2: Widget Product Media And Restore UX

**Goal**: Fix the customer-facing widget regressions visible in manual QA.

**Demo/Validation**:

- Recommended product cards load allowed storefront images or show a designed
  fallback instead of broken image icons.
- Opening a recommended product in a new tab restores the existing session
  without showing the default welcome/prompts first.

### Task 2.1: Allow tenant storefront image origins in widget CSP

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
- **Description**: Extend `img-src` for the iframe shell with active tenant
  origins already allowed for `frame-ancestors`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Active tenant origins are included in `img-src`.
  - Inactive origins are not included.
  - Existing `self`, `https:`, and `data:` sources remain.
  - Unknown tenants keep a restrictive default CSP.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`

### Task 2.2: Add product-card image fallback

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Replace failed card images with the existing product/assistant
  placeholder state so broken icons are never shown.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Product card images have an `error` handler.
  - The fallback preserves card dimensions and does not shift text.
  - Browser QA detects CSP image failures and fails the test.
  - Browser QA accepts either loaded images or the designed fallback, never a
    native broken image icon.
- **Validation**:
  - Focused Playwright widget QA.

### Task 2.3: Add restoring-session widget state

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: When a stored session exists at iframe boot, render a compact
  restoring state instead of the default welcome/prompts until session snapshot
  restore succeeds or misses.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Existing sessions no longer flash the empty welcome card while restoring.
  - New sessions still show the welcome/prompts normally.
  - Snapshot failure remains recoverable and does not block new messages.
  - The restoring state is accessible through `role="status"`.
- **Validation**:
  - Playwright new-tab restore smoke.

## Sprint 3: Audit Clarity And Widget-Turn QA Parity

**Goal**: Make automated/live QA produce the same durable objects as manual
widget chat.

**Demo/Validation**:

- Admin audit shows one visible turn plus internal phase/attempt details clearly.
- Evaluation tooling no longer advertises direct-response live QA as a normal
  path.

### Task 3.1: Clarify admin audit labels

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - relevant LiveView tests under `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Add copy and counters that distinguish visible shopper turns,
  provider attempts, workflow phases, and server tools.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Turn audit displays `planner -> server tools -> answer` when those steps
    exist.
  - Session audit shows visible turn count separately from provider request
    count.
  - Tests cover `planned_answer` audit display.
- **Validation**:
  - Focused admin LiveView tests.

### Task 3.2: Make live evaluation widget-turn only by default

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/mix/tasks/assistant.evaluate.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `test/mix/tasks/assistant_evaluate_test.exs`
- **Description**: Keep the durable widget-turn runner as the only normal live
  evaluation path. Remove or hide old direct live QA entry points from operator
  docs and task output; any low-level direct path must require an explicit
  internal option and must not appear in standard runbooks.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Dry-run summaries report `runner=widget_turn`.
  - Live evaluation uses `start_widget_turn` and `run_widget_turn`, creating
    chat turns, workflow steps, attempts, retrieval traces, and widget retry
    state.
  - Staging runbook no longer recommends direct live assistant calls.
  - Tests cover the default runner.
- **Validation**:
  - Focused evaluation tests.

## Testing Strategy

- Run focused controller tests for CSP generation.
- Run focused admin LiveView tests for audit labels.
- Run focused evaluation tests for widget-turn parity.
- Run `mix precommit` after code changes.
- Run staging Playwright widget smoke after deploy:
  - no CSP image failures,
  - product card images load or fallback cleanly,
  - new-tab restore does not flash empty welcome content,
  - planned live widget turns remain auditable.

## Potential Risks And Gotchas

- **CSP too broad**: Only active tenant origins should be added to `img-src`.
  Do not add a global `http:` wildcard for production.
- **Restore state stuck forever**: The restoring state must clear after success,
  recoverable miss, or error so customers can still start a new chat.
- **Image fallback hiding bad data**: Browser QA should still record and fail CSP
  failures; fallback is for customer polish, not a replacement for origin
  correctness.
- **Audit copy drift**: Wording must not imply there are multiple shopper turns
  when only one user message was sent.
- **Provider budget**: Live widget QA remains capped and provider-paced.

## Rollback Plan

- Revert widget asset changes to restore the previous render/restore behavior.
- Revert CSP changes to the previous `img-src 'self' https: data:` policy if an
  origin handling regression appears.
- Keep Phase 28 database/schema changes intact; this follow-up does not require
  data migrations.
- Disable live QA or switch staging widget mode back to demo response if
  provider capacity blocks validation.
