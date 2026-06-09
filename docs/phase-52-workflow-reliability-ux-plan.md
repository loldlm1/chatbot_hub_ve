# Plan: Phase 52 Workflow Reliability, Prompt Visibility, And Widget Progress UX

**Generated**: 2026-06-08
**Estimated Complexity**: Critical / Security-Sensitive
**Status**: Implemented through Sprint 8

## Overview

Phase 52 turns the June 8 staging incident into a reliability, observability,
and UX hardening phase. The failed staging session did not primarily fail
because OpenRouter timed out. The provider request succeeded, then the planned
workflow crashed while handling a planner-only fast-path error from
`AgentMemory.MemoryGuard`; the backend deadline worker later marked the turn as
`timeout`.

This phase fixes that workflow failure mode, improves admin diagnosis and
exports so runtime crashes are not hidden behind "no failed attempts", upgrades
the widget waiting experience into a public-safe Hermes-like workflow trail,
aligns OpenRouter reasoning privacy with the product security model, and adds
owner-admin prompt visibility for deterministic prompt contracts plus redacted
dynamic prompt previews.

Because this phase touches browser-visible contracts, hidden-reasoning handling,
owner-only prompt visibility, admin exports, tenant-scoped runtime evidence,
provider calls, and cancellation semantics, execute exactly one Sprint per
batch. Validate and commit each Sprint before moving to the next.

## Accepted Product Decisions

- Cover all four audit areas: runtime failure, admin diagnosis/export clarity,
  widget progress UX, and reasoning privacy/config alignment.
- Preserve tenant settings for planner reasoning effort. `Planner reasoning`
  controls effort level when the selected route supports reasoning; excluding
  returned reasoning text must not disable the model's internal reasoning.
- Target OpenRouter reasoning privacy as `reasoning.exclude: true` wherever
  reasoning is enabled and supported. Keep safe metadata such as effort, route,
  token counts, response shape, and length/count diagnostics.
- Keep all public widget progress information privacy-safe. Never expose hidden
  reasoning, raw prompts, raw provider bodies, tool arguments, tool results,
  credentials, headers, raw customer messages, or permanent full transcripts.
- Build a richer Hermes-like workflow trail inside the chat bubble/status area,
  but use public-safe labels only.
- Add 30-second and 60-second long-wait states:
  - 0-30s: normal progress trail.
  - 30s: show that the answer is taking longer than normal.
  - 60s: show a calm degraded state and avoid starting duplicate LLM work.
- Do not offer retry while the original backend turn is still running.
- Add cooperative backend cancellation at safe workflow boundaries. This is a
  cost limiter, not a refund mechanism. It can avoid future provider/tool calls,
  but already-sent provider requests may still be billed.
- Retry should be available only after a terminal state such as `failed`,
  `timeout`, or `cancelled`.
- Owner admins may click to reveal deterministic prompt contracts and redacted
  dynamic prompt previews without a feature flag.
- Prompt reveal must be owner-only, tenant-scoped, server-rendered on demand,
  audited as a sensitive owner action, and clear about whether a view is exact,
  hash-verified, current-registry-only, redacted, or unavailable.
- Sanitized exports must clarify provider attempt failures, workflow step
  failures, runtime worker crashes, watchdog timeouts, user-visible turn
  failures, and analytics denominators separately.
- Real staging widget QA must create a fresh widget chat session/turn from the
  frontend. It must not reuse or mutate the failed reference session
  `chat_sess_ZdCbL0CvnkL_vqhV5tBiOgzu`.
- The `Daily live cap` setting is not inherently staging-only. It applies when
  runtime opts mark a call as `live_qa`, which currently includes free
  OpenRouter widget/demo routes and explicit live QA paths. Paid production
  routes may instead be governed mainly by the tenant daily cost budget. The
  UI and exports must make this distinction clear.

## Success Criteria

- The memory-guard planner fast-path failure returns a normal `{:error, ...}`
  result to `Chat.run_widget_turn/3`, fails the turn immediately, broadcasts a
  terminal failure event, and never waits for the backend watchdog.
- Admin turn/session audit shows a deterministic root cause when the provider
  attempt succeeded but the worker crashed afterward.
- Session exports and admin analytics distinguish provider-attempt failure from
  workflow/runtime/user-visible turn failure.
- Prompt evidence screens keep the default safe manifest view, and add
  owner-only click-to-reveal views for deterministic prompt contracts and
  redacted dynamic prompt previews.
- Reasoning effort settings continue to work per tenant and per phase, while
  provider-returned hidden reasoning text is excluded where supported.
- Widget users see a smooth public-safe progress trail with long-wait states,
  terminal failure recovery, and no duplicate retry while work is still running.
- Cancellation requests stop future work at safe checkpoints and settle the
  widget into a terminal `cancelled` state when cancellation wins.
- Local focused tests, `mix precommit`, compact browser QA, and a fresh staging
  widget smoke pass.

## Non-Goals

- No raw hidden reasoning viewer for widget or admin users.
- No raw provider request/response body viewer.
- No permanent persistence of raw dynamic prompt bodies by default.
- No replay, retry, or re-execution action from admin audit pages.
- No cart, checkout, order mutation, product mutation, or support handoff.
- No React, Vite, Shadow DOM, or widget runtime rewrite.
- No automatic retry before a running turn reaches a terminal state.
- No guarantee that cancellation refunds already-sent provider calls.

## Prerequisites

- Read `AGENTS.md`, `docs/security.md`, `docs/architecture.md`, and
  `docs/planner-execution-discipline.md` before implementation.
- Keep all changes tenant-scoped through contexts and query boundaries.
- Use `Req` for external HTTP; do not add new HTTP clients.
- Preserve public widget contracts unless a Sprint explicitly extends them in a
  backward-compatible way.
- Preserve supported `assets/js/app.js` and `assets/css/app.css` bundles.
- Use `mix precommit` at phase handoff unless an environment limitation blocks
  it.
- Use token-efficient browser QA for widget-facing changes after native checks.

## Architecture References

Local references:

- `AGENTS.md`
- `docs/security.md`
- `docs/architecture.md`
- `docs/planner-execution-discipline.md`
- `docs/admin-phase-51-contract-baseline.md`
- `docs/archive/phase-50-llm-prompt-runtime-architecture-plan.md`
- `docs/archive/phase-51-admin-llm-operations-ux-and-audit-alignment-plan.md`
- `lib/chatbot_hub_ve/chat.ex`
- `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
- `lib/chatbot_hub_ve/agent_memory/memory_guard.ex`
- `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
- `lib/chatbot_hub_ve/chat/turn_events.ex`
- `lib/chatbot_hub_ve/admin_operations.ex`
- `lib/chatbot_hub_ve/admin_operations/prompt_evidence.ex`
- `lib/chatbot_hub_ve/chat/prompt_manifest.ex`
- `lib/chatbot_hub_ve/widget.ex`
- `lib/chatbot_hub_ve/widget/settings.ex`
- `assets/js/widget_frame.ts`

External references:

- OpenRouter reasoning tokens documentation:
  `https://openrouter.ai/docs/use-cases/reasoning-tokens`

## Sprint 1: Planned Workflow Fast-Path Failure Repair

**Goal**: Fix the immediate staging failure mode and prevent a planner
fast-path memory-guard error from crashing the Oban turn worker.

**Demo/Validation**:

- A regression test simulates `MemoryGuard.validate_planner_answer/1` returning
  `planner_memory_guard_topic_drift`.
- The planned workflow returns `{:error, %{reason: %LLMError{}}}`.
- `Chat.run_widget_turn/3` marks the turn failed immediately and broadcasts a
  terminal failure event.
- No backend deadline timeout is needed to settle the turn.

### Task 1.1: Add fast-path error regression coverage

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Add a test where the planner returns
  `needs_clarification`, `MemoryGuard` rejects the visible planner-only answer,
  and the workflow returns a normal error result instead of raising.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - The test fails on current code with the unhandled `CaseClauseError`.
  - The test asserts the safe metadata includes
    `planner_memory_guard_topic_drift` or `planner_memory_guard`.
  - The test asserts no raw message, prompt, or reasoning text is exposed in the
    failure payload.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

### Task 1.2: Handle `PlannerPhase.maybe_complete_fast_path/1` errors

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- **Description**: Extend `complete_native_fast_path/3` to handle
  `{:error, failure}` and return the failure to the caller. Preserve the
  existing `{:ok, result}` and `:continue` paths.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - No `CaseClauseError` occurs for planner fast-path failures.
  - The returned error shape is compatible with `Chat.run_widget_turn/3`.
  - Existing planned workflow happy paths still pass.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 1.3: Assert immediate widget turn failure semantics

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Verify that the normal error path in `run_widget_turn/3`
  marks the turn failed, records safe failure metadata, and emits an SSE failure
  before the deadline worker would run.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Failed turn `error_type` reflects the underlying `LLMError` category rather
    than `timeout` when the failure occurs before the backend deadline.
  - The failure event is terminal for the client stream.
  - The deadline worker is not required to repair the state.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

## Sprint 2: Runtime Diagnosis, Analytics, And Export Clarity

**Goal**: Make admin audit and JSON exports explain failures accurately when
provider attempts succeeded but runtime workflow or worker execution failed.

**Demo/Validation**:

- The failed reference session exports `runtime_worker_failures: 1`,
  `user_visible_turn_failures: 1`, and `provider_attempt_failures: 0`.
- Admin turn/session pages surface a deterministic root-cause category for
  runtime crashes.
- Analytics labels no longer imply the session had "no failures" just because
  provider attempts succeeded.

### Task 2.1: Add runtime diagnosis read model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/failure_diagnosis.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Derive safe diagnosis categories from runtime diagnostics,
  including Oban discarded/retryable worker rows, `CaseClauseError`, backend
  watchdog timeout, and workflow-step failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Runtime diagnostics produce a stable category such as
    `runtime_worker_crash`, `backend_watchdog_timeout`, or
    `workflow_step_failed`.
  - Diagnosis includes safe evidence only: worker, state, job id, turn id,
    bounded error type/category, and no raw prompt/provider/customer content.
  - Existing attempt-based diagnoses remain unchanged.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations_test.exs`

### Task 2.2: Split provider, workflow, runtime, and turn failure counts

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/session_workspace.ex`
  - `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
  - `lib/chatbot_hub_ve/admin_operations/sanitized_export.ex`
  - `test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`
  - `test/chatbot_hub_ve/admin_operations/session_workspace_test.exs`
- **Description**: Add explicit summary fields for provider attempt failures,
  workflow step failures, runtime diagnostics, watchdog timeouts, cancelled
  turns, and user-visible failed turns.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Exports distinguish `failed_attempts` from `failed_turns`.
  - `outcome: :needs_review` has a visible reason when runtime diagnostics are
    present.
  - Counts are tenant-scoped and bounded.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`
  - `mix test test/chatbot_hub_ve/admin_operations/session_workspace_test.exs`

### Task 2.3: Update admin UI labels for failure summaries

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/conversations_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
  - Related admin LiveView tests
- **Description**: Present provider attempts, workflow failures, runtime
  diagnostics, and user-visible turn failures as separate facts.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Operators can see that an LLM attempt succeeded even if the turn failed
    later.
  - Runtime diagnostics show a recommended next action.
  - UI copy does not imply provider timeout when the root cause is worker crash.
- **Validation**:
  - Focused LiveView tests for conversation and turn pages.

## Sprint 3: Reasoning Privacy And Runtime Setting Semantics

**Goal**: Preserve tenant-selected reasoning effort while excluding returned
hidden reasoning text by default where supported, and clarify the daily live
cap semantics.

**Demo/Validation**:

- Planner reasoning effort still follows the tenant setting.
- OpenRouter request metadata shows reasoning enabled with the selected effort
  and `exclude: true` for supported reasoning routes.
- Free route compatibility behavior remains intact where reasoning is disabled.
- Admin settings clarify what the daily live cap counts.

### Task 3.1: Change reasoning policy defaults to exclude returned reasoning

- **Location**:
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/llm/reasoning_policy_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Update reasoning policy construction so reasoning remains
  enabled with tenant-selected effort but returns `%{exclude: true}` by
  default.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `ReasoningPolicy.for(:planner, effort: "low")` returns low effort with
    `exclude: true`.
  - Request builder sends `reasoning.exclude: true` when reasoning is enabled.
  - `reasoning: false` still disables reasoning for routes that require it.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/reasoning_policy_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`

### Task 3.2: Preserve tenant phase overrides and audit metadata

- **Location**:
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - Relevant audit tests
- **Description**: Ensure `planner_reasoning_effort`,
  `final_answer_reasoning_min_effort`, and `final_answer_reasoning_max_effort`
  continue to drive effort selection while `exclude` remains true.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Provider path events record `reasoning_enabled`, `reasoning_effort`,
    `reasoning_exclude`, and `reasoning_policy`.
  - No hidden reasoning text is stored, rendered, or exported.
  - Existing final-answer effort bounds still clamp correctly.
- **Validation**:
  - Focused LLM structured output and provider path tests.

### Task 3.3: Clarify daily live cap UI and export semantics

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenant_workspace/settings_live.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/admin_operations/sanitized_export.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Rename or add helper text for the cap so admins understand
  it counts tenant-scoped OpenRouter live QA/free-route attempts per UTC day,
  not messages and not necessarily every paid production route.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - UI explains that one message can consume multiple attempts.
  - UI explains that paid routes may also be governed by cost budgets.
  - Export includes the configured cap and current counted attempts when
    available.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`

## Sprint 4: Owner-Only Prompt Reveal And Redacted Dynamic Preview

**Goal**: Add sensitive owner-admin prompt visibility without weakening default
hash-only prompt evidence or leaking hidden reasoning/provider/customer data.

**Demo/Validation**:

- Default prompt evidence remains safe and hash-only.
- Owner admins can click to reveal deterministic prompt contract text when the
  registry can verify the layer identity/hash/version.
- Owner admins can view redacted dynamic prompt previews from safe retained or
  reconstructable inputs.
- Every reveal is audited.

### Task 4.1: Define prompt preview contracts and safety states

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/prompt_evidence.ex`
  - `lib/chatbot_hub_ve/admin_operations/prompt_preview.ex` (new)
  - `test/chatbot_hub_ve/admin_operations/prompt_evidence_test.exs`
- **Description**: Add a read model for prompt reveal availability:
  `deterministic_exact`, `deterministic_current_registry`, `redacted_preview`,
  `hash_only_unavailable`, and `not_reconstructable`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - The read model never returns raw provider bodies, hidden reasoning, tokens,
    headers, or raw customer messages.
  - The read model states whether the displayed text is exact or a safe preview.
  - Existing prompt manifest evidence remains unchanged by default.
- **Validation**:
  - Focused prompt evidence tests.

### Task 4.2: Implement deterministic prompt contract reveal

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_layer_registry.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/admin_operations/prompt_preview.ex`
  - `test/chatbot_hub_ve/admin_operations/prompt_preview_test.exs`
- **Description**: Resolve stable deterministic layer IDs to current registry
  text and compare available hashes. If exact historical reconstruction cannot
  be proven, label it as current-registry text rather than exact attempt text.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Owner admins can inspect deterministic contracts such as planner contract
    and assistant voice when available.
  - Hash/version mismatch is visible and safe.
  - No deterministic prompt text is exposed to widget routes, JS payloads, logs,
    telemetry, or non-owner contexts.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/prompt_preview_test.exs`

### Task 4.3: Implement redacted dynamic prompt preview

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/prompt_preview.ex`
  - `lib/chatbot_hub_ve/chat/redactor.ex`
  - `lib/chatbot_hub_ve/agent_memory/context_assembler.ex`
  - Related tests
- **Description**: Build redacted previews for dynamic layers only from safe
  retained data and safe reconstruction inputs, including latest user message,
  bounded recent transcript, tenant expertise preview, workflow state, and
  redacted retrieval/tool evidence where available.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Preview is bounded by characters/tokens and clearly labeled redacted.
  - Preview does not claim exactness when source data was pruned or unavailable.
  - Preview redacts secrets, tokens, headers, provider errors, raw tool payloads,
    and raw customer text outside retention rules.
- **Validation**:
  - Focused redaction and prompt preview tests.

### Task 4.4: Add owner-only reveal UI and audit events

- **Location**:
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
  - `lib/chatbot_hub_ve_web/live/admin/turns_live/show.ex`
  - `lib/chatbot_hub_ve/audit.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Add click-to-reveal controls for prompt preview evidence,
  enforce owner-only access, and record reveal events with safe metadata.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Reveal controls are unavailable to unauthenticated users.
  - Reveal events are tenant-scoped and include operator id, tenant id, turn id,
    attempt id, layer id, preview type, and no prompt body.
  - Copy controls clearly distinguish safe metadata from sensitive preview.
- **Validation**:
  - Focused LiveView authorization and audit tests.

## Sprint 5: Widget Public Workflow Trail

**Goal**: Replace static "Pensando..." waits with a safe, progressive workflow
trail aligned with the existing widget design.

**Demo/Validation**:

- During a running widget turn, the assistant bubble/status area shows current
  safe phase labels.
- At 30s it shows a long-wait message.
- At 60s it shows a degraded but non-duplicating state.
- Tool/progress events never expose private tool details.

### Task 5.1: Define public progress event vocabulary

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_events.ex`
  - `lib/chatbot_hub_ve/chat/tool_activity.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `test/chatbot_hub_ve/chat/turn_events_test.exs`
- **Description**: Define safe public progress phases such as
  `understanding`, `planning`, `checking_catalog`, `validating_options`,
  `preparing_answer`, `long_wait`, and `degraded_wait`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Event payloads contain stable phase IDs and localized safe labels.
  - No prompt content, reasoning, raw tool args/results, provider bodies, or
    credentials appear in event payloads.
  - Existing SSE clients continue to handle old `message_started`, `tool_call`,
    `delta`, `completed`, and `failed` events.
- **Validation**:
  - Focused turn event tests.

### Task 5.2: Emit safe workflow progress from backend phases

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Publish public progress events at stable phase boundaries:
  turn started, planner running, retrieval/tool review running, final answer
  running, and terminal states.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Healthy planned workflows produce multiple progress events before the final
    response.
  - Progress event dispatch failures cannot crash the workflow.
  - Terminal failure clears active progress.
- **Validation**:
  - Widget controller/SSE focused tests.

### Task 5.3: Render workflow trail in the widget frame

- **Location**:
  - `assets/js/widget_frame.ts`
  - Widget CSS in supported asset files
  - Existing widget JS tests if present, or focused characterization tests added
    under the project test convention
- **Description**: Render a compact workflow trail inside the assistant pending
  bubble/status area. Preserve current visual style, responsive behavior,
  iframe isolation, postMessage boundaries, storage keys, and public API paths.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - The pending bubble no longer stays on only "Pensando..." for all phases.
  - Trail is accessible, mobile-safe, and does not resize erratically.
  - No new frontend runtime or dependency is introduced.
  - Existing widget public contracts remain compatible.
- **Validation**:
  - Focused widget tests.
  - Asset build check through `mix assets.deploy` or project equivalent if
    covered by `mix precommit`.

### Task 5.4: Add client-side long-wait timers

- **Location**:
  - `assets/js/widget_frame.ts`
- **Description**: Add client timers that update display-only state after 30s
  and 60s while a turn is still non-terminal. Clean up timers on completion,
  failure, cancellation, retry, teardown, and iframe unload.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - 30s message appears only for still-running turns.
  - 60s degraded message does not start another LLM request.
  - Timers are cleaned up during widget teardown.
- **Validation**:
  - Focused JS/timer tests or deterministic browser smoke.

## Sprint 6: Cooperative Backend Cancellation

**Goal**: Add safe user cancellation that stops future workflow work at phase
boundaries and avoids duplicate token spend.

**Demo/Validation**:

- A user can request cancellation for a running turn.
- Backend broadcasts `cancelling` and then `cancelled` when a checkpoint sees
  the request.
- If cancellation arrives during an in-flight provider request, the UI explains
  that work is stopping at the next checkpoint and no duplicate retry starts.

### Task 6.1: Add tenant-scoped cancellation request API

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget_controller.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Add a widget-token-authorized endpoint or action to request
  cancellation for the current tenant/session/turn.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Origin and widget token validation are enforced.
  - A tenant cannot cancel another tenant's turn.
  - Terminal turns are idempotent no-ops.
  - Request does not expose server-side credentials or admin data.
- **Validation**:
  - Widget controller authorization tests.

### Task 6.2: Persist cancellation request and terminal cancelled state

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `lib/chatbot_hub_ve/chat/turn.ex`
  - `priv/repo/migrations/`
  - `test/chatbot_hub_ve/chat/turn_lifecycle_test.exs`
- **Description**: Represent cancellation request safely, preferably through
  existing metadata/status fields if possible. Add a migration only if existing
  constraints cannot represent the needed states cleanly.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Running turns can become `cancelling`/`cancelled` without breaking existing
    completed/failed semantics.
  - Deadline worker ignores or respects terminal `cancelled` turns.
  - Cancellation metadata does not store user message or prompt content.
- **Validation**:
  - Focused lifecycle tests.
  - Migration review if needed.

### Task 6.3: Add planned workflow cancellation checkpoints

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - Related tests
- **Description**: Check cancellation before expensive steps and before storing
  or broadcasting the final answer. Do not assume an in-flight provider call can
  be refunded.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Cancellation before planner saves all provider attempts.
  - Cancellation between planner and final answer avoids the final answer call.
  - Cancellation after provider call but before persistence prevents stale final
    response from appearing if cancellation wins.
  - Cancellation result is terminal and retryable by the user.
- **Validation**:
  - Focused planned workflow cancellation tests.

### Task 6.4: Wire widget cancel UX and terminal retry

- **Location**:
  - `assets/js/widget_frame.ts`
  - Widget CSS in supported asset files
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Add a safe cancel affordance for active turns and expose retry
  only after `failed`, `timeout`, or `cancelled`. Keep copy clear that
  cancellation stops at the next backend checkpoint.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - No active-turn retry button starts duplicate LLM work.
  - Cancel button is disabled or settled after request.
  - Terminal retry creates a new turn rather than mutating a running turn.
- **Validation**:
  - Widget controller tests.
  - Browser smoke after Sprint 7.

## Sprint 7: Integrated Regression And Browser QA

**Goal**: Verify the backend, admin, widget, prompt preview, and cancellation
changes together locally before staging.

**Demo/Validation**:

- Focused tests pass.
- `mix precommit` passes.
- Local browser QA verifies progress trail, long-wait state simulation where
  practical, cancellation, terminal retry, and admin prompt reveal.

### Task 7.1: Add full incident regression test fixture

- **Location**:
  - `test/chatbot_hub_ve/admin_operations_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - Optional safe fixture under `test/support/fixtures/`
- **Description**: Encode the reference incident shape in tests: succeeded
  provider attempt, failed workflow step, discarded turn worker, watchdog
  timeout or immediate fixed failure depending on path.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Test can prove fixed path no longer waits for the watchdog.
  - Admin/export test still recognizes old stored incident shape.
  - Fixture contains no raw customer text, prompts, credentials, or provider
    bodies.
- **Validation**:
  - Focused incident regression tests.

### Task 7.2: Run native checks

- **Location**:
  - Whole project
- **Description**: Run focused tests from prior Sprints, then `mix precommit`.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - All focused tests pass.
  - `mix precommit` passes or the exact environment limitation is documented.
- **Validation**:
  - `mix precommit`

### Task 7.3: Run local browser QA

- **Location**:
  - `.qa/web/` or project-native browser QA location
  - `assets/js/widget_frame.ts`
  - Admin LiveViews
- **Description**: Use token-efficient browser QA to smoke the widget and admin
  surfaces locally at `http://localhost:4000`.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Widget opens and sends a message.
  - Progress trail renders without overlap on desktop and mobile.
  - Long-wait state can be simulated or forced.
  - Cancel request settles correctly.
  - Terminal retry is available only after terminal states.
  - Admin prompt reveal is owner-only and audited.
- **Validation**:
  - Compact browser QA report with pass/fail counts and artifact paths.

## Sprint 8: Staging Fresh Widget Smoke And Release Handoff

**Goal**: Validate Phase 52 on staging with a new real widget session and a
clean audit trail, without mutating the failed reference session.

**Demo/Validation**:

- A fresh frontend widget session creates new session/turn rows on staging.
- The workflow trail is visible during the live attempt.
- Admin audit correlates the new session, turns, attempts, prompt evidence,
  runtime diagnostics, exports, and usage.
- The old reference session remains unchanged and usable as historical evidence.

### Task 8.1: Deploy or prepare staging with Phase 52 changes

- **Location**:
  - Deployment scripts/config as already used by the project
  - `docs/deployment/staging-runbook.md` if docs need updates
- **Description**: Prepare staging for a controlled real widget smoke. Confirm
  OpenRouter key, route catalog, tenant widget settings, origin allowlist, and
  daily caps before running the smoke.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - Staging `/up` is healthy.
  - Tenant has widget enabled and valid origin.
  - Daily cap has enough remaining attempts for the planned smoke.
  - No secrets are printed or sent to external docs/tools.
- **Validation**:
  - Health check.
  - Safe tenant/widget setting projection.

### Task 8.2: Run fresh frontend widget QA

- **Location**:
  - Staging widget URL/storefront
  - Admin conversation and turn pages
- **Description**: Use the actual browser widget to start a new session and send
  a realistic e-commerce question. Do not reuse
  `chat_sess_ZdCbL0CvnkL_vqhV5tBiOgzu`.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - New chat session public id and turn ids are recorded.
  - Widget progress trail appears.
  - Response or terminal failure is clear and recoverable.
  - No duplicate retry starts while a turn is running.
  - No raw prompt, reasoning, token, provider body, or credentials appear in the
    browser.
- **Validation**:
  - Compact Playwright/browser smoke report.
  - Safe staging SQL or admin projection with new session/turn ids.

### Task 8.3: Verify staging admin audit and export

- **Location**:
  - Staging admin pages
  - Sanitized export JSON
- **Description**: Export the new session diagnostics and inspect admin views
  for diagnosis clarity, prompt preview availability, reasoning flags, retry
  budget, daily cap, workflow trail evidence, and runtime diagnostics.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Export separates provider attempts, workflow/runtime failures, and turn
    failures.
  - Prompt reveal is available only to owner admin and audited.
  - Reasoning metadata shows effort and exclude state where applicable.
  - Daily live cap current/limit semantics are clear.
- **Validation**:
  - Sanitized export inspection.
  - Admin audit page inspection.

### Task 8.4: Final release handoff

- **Location**:
  - `docs/phase-52-workflow-reliability-ux-plan.md`
  - Any release notes or deployment notes used locally
- **Description**: Summarize changed files, tests, staging session ids, known
  limitations, rollback plan, and residual risks.
- **Dependencies**: Task 8.3.
- **Acceptance Criteria**:
  - Handoff identifies the fresh staging session/turns.
  - Handoff confirms the failed reference session was not mutated.
  - Handoff lists exact verification commands and results.
- **Validation**:
  - Diff review.
  - Final `git status --short`.

## Sprint 8 Execution Handoff

**Date**: 2026-06-09

**Staging target**:

- Hub: `http://82.39.186.26:34160`
- Storefront origin: `http://82.39.186.26:34159`
- Tenant: `ten_b_4zorHBybq1pf-v`

**Fresh widget QA evidence**:

- Fresh session: `chat_sess_tMyBeRQ0tlm3WZ_UGDjy15Dc`
- Fresh turn: `chat_turn_yZmk0pBoG-xL-LTGOxKOUOpp`
- Provider attempts: `4..9`, all succeeded; final attempt `9`.
- The failed historical reference session
  `chat_sess_ZdCbL0CvnkL_vqhV5tBiOgzu` remained unchanged with 3 turns.

**Safe staging projection after the Sprint 8 validation deploy**:

- Tenant status `active`; widget enabled; LLM mode `live_openrouter`.
- Workflow contract `planned_tool_answer`; configured routes `8`.
- LLM retry budget `1`; planner reasoning effort `medium`.
- OpenRouter reasoning exclude expected `true`; daily live cap `1000`.
- Fresh session rows: 1 turn, 6 attempts, 0 failed attempts.
- Owner prompt preview reveal audit events are being recorded.

**Validation completed**:

- `mix test test/chatbot_hub_ve/admin_operations_test.exs test/chatbot_hub_ve/admin_operations/sanitized_export_test.exs test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
  passed with 24 tests and 0 failures.
- `mix precommit` passed with 963 tests and 0 failures.
- `PHASE51_STAGING_CORRELATION=true PHASE51_STAGING_SESSION_ID=chat_sess_tMyBeRQ0tlm3WZ_UGDjy15Dc WIDGET_TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v WIDGET_ORIGIN=http://82.39.186.26:34159 HUB_URL=http://82.39.186.26:34160 npm --prefix .qa/web run test:admin-staging-correlation`
  passed with 1 browser test and 0 failures. This was admin-only reuse of the
  fresh session and did not start another provider turn.
- `BASE_URL=http://82.39.186.26:34159 HUB_URL=http://82.39.186.26:34160 TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`
  passed with 2 browser tests and 3 intentional skips.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.

**Release notes**:

- The attempt inspector and attempt export now include explicit safe reasoning
  fields: `reasoning_enabled`, `reasoning_effort`, `reasoning_format`,
  `reasoning_exclude`, and `reasoning_policy`.
- The staging correlation smoke waits for LiveView hydration before clicking
  owner prompt reveal controls, then verifies the revealed prompt preview stays
  in the deterministic/redacted safe states.
- The live/widget smoke defaults now point at the active staging tenant
  `ten_b_4zorHBybq1pf-v`.
- Direct-port staging still requires stopping the previous web container before
  deployment when port `34160` is already bound.

**Rollback**:

- Immediate functional rollback is the prior Sprint 7 release
  `d83b3226328ea7f2268bec2425e0162652dc5c2d`.
- Older Phase 51 staging fallback remains
  `9dfe1c644c0c1b44266b12d5c6f641393f50efc3`.
- Rolling back removes the Sprint 8 admin/export reasoning projection and the
  latest browser smoke hardening, but does not mutate the fresh staging QA
  session.

**Residual risks**:

- Already-sent provider requests are still billable even when cancellation wins
  later at a workflow boundary.
- The ignored local `.env.staging` may still contain an older validation tenant
  value; Sprint 8 browser commands pass `WIDGET_TENANT_PUBLIC_ID` explicitly.
- The staging environment is raw HTTP/direct-port and should not be treated as
  the production deployment model.

## Testing Strategy

- **Sprint 1**: Focused planned workflow and widget turn failure tests.
- **Sprint 2**: Admin operations, sanitized export, and LiveView tests for
  diagnosis and summary counts.
- **Sprint 3**: Reasoning policy, OpenRouter request builder, provider path,
  and admin settings tests.
- **Sprint 4**: Prompt preview read-model tests, redaction tests, owner-only
  LiveView tests, and audit-event assertions.
- **Sprint 5**: Turn event tests, widget SSE tests, frontend characterization
  tests, and asset build/precommit coverage.
- **Sprint 6**: Widget cancellation authorization, lifecycle, planned workflow
  checkpoint, and terminal retry tests.
- **Sprint 7**: All focused tests, `mix precommit`, and local browser QA.
- **Sprint 8**: Staging health check, fresh real widget browser QA, sanitized
  export inspection, and admin audit correlation.

## Potential Risks And Gotchas

- **Prompt reveal can weaken security if treated as a normal export feature.**
  Mitigation: keep reveal owner-only, on-demand, audited, bounded, and separate
  from default exports. Never include hidden reasoning or raw provider bodies.
- **Historical prompt exactness may be impossible.** Hash-only manifests cannot
  reconstruct all dynamic text after retention/pruning. Mitigation: label views
  as exact, current-registry, redacted preview, or unavailable.
- **Cancellation cannot guarantee provider cost savings once a request is in
  flight.** Mitigation: document this in UX copy and implement checkpoints
  before expensive future phases.
- **Retry while running can double-spend.** Mitigation: no active-turn retry;
  retry only after terminal states.
- **Daily live cap is easy to misunderstand.** Mitigation: clarify that it
  counts tenant-scoped OpenRouter live QA/free-route attempts per UTC day and
  that one message may consume multiple attempts.
- **Reasoning exclude semantics may vary by provider/model.** Mitigation: send
  OpenRouter's supported `reasoning.exclude: true`, keep sanitizer defenses,
  and verify provider path metadata in staging.
- **Widget trail can expose too much if it reuses tool metadata directly.**
  Mitigation: use allowlisted public phase IDs and labels, not raw tool names,
  args, results, or provider text.
- **Admin analytics may change expectations.** Mitigation: keep old fields where
  possible, add clearer fields rather than silently redefining existing ones,
  and update labels/tests.

## Rollback Plan

- Sprint 1 can be rolled back by reverting the planned workflow error handling
  and tests, but this would reintroduce the watchdog timeout failure.
- Sprint 2 can be rolled back by reverting read-model/export/UI changes; stored
  attempts and jobs are not mutated.
- Sprint 3 can be rolled back by restoring prior reasoning defaults, but only
  after re-evaluating hidden-reasoning exposure risk.
- Sprint 4 can be rolled back by removing prompt preview UI/read model; prompt
  manifests remain hash-only and safe.
- Sprint 5 can be rolled back by reverting widget trail rendering and backend
  progress event extensions; terminal SSE events remain.
- Sprint 6 can be rolled back by disabling/hiding cancel controls and leaving
  backend terminal states untouched. If a migration was added, provide a
  reversible migration or preserve columns as unused.
- Sprint 8 staging changes can be rolled back through the existing deployment
  rollback process. The fresh staging QA session should remain as diagnostic
  evidence and should not be manually deleted unless retention policy does it.
