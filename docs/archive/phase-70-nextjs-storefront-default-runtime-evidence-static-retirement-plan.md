# Plan: Phase 70 Next.js Storefront Default Evidence And Static Retirement

**Generated**: 2026-07-03
**Estimated Complexity**: High

## Overview

Phase 70 finishes the staging default runtime migration that Phase 69 could
not fully accept. The phase converts operator-provided evidence that the
static widget workflow works on the current Next.js storefront into repeatable
pre-flip and post-flip acceptance evidence, then retires the deprecated static
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` runtime only after
the assignment-backed default path is proven and rollback has been rehearsed.

The active customer storefront is now Next.js at
`http://82.39.186.26:34161/ve/es`. Rails/Spree at
`http://82.39.186.26:34159` remains the admin, Store API, media, settings,
checkout/payment, and `/agentic-assistant-platform/v1/*` contract source of
truth. Phoenix at `http://82.39.186.26:34160` remains the widget iframe/API,
search, RAG, chat runtime, workflow assignment, LLM attempt, usage, audit, and
observation owner.

Execution must complete and validate one sprint before moving to the next.
Every sprint must end with a sprint-specific commit after validation. Static
runtime retirement must not start until pre-flip evidence, post-flip evidence,
`assignment_default` observation, safe audit review, and rollback rehearsal
have all passed for the approved staging tenant.

## Clarified Decisions

- Use the strict evidence gate before static retirement:
  deterministic Next.js widget smoke, one bounded live LLM attempt before the
  flip, one bounded live LLM attempt after the flip, observation, audit review,
  and rollback rehearsal.
- Leave assignment-backed default enabled only if every acceptance check
  passes; otherwise restore the default-disabled or static-fallback state while
  preserving safe evidence.
- Scope Phase 70 to one approved staging tenant storefront. Future tenants are
  covered by reversible provisioning verification, not by adding another live
  tenant to this phase.
- Use `http://82.39.186.26:34161/ve/es` for active customer-widget QA and keep
  Rails `34159` documented only as admin/API/media/contracts source of truth.
- Update direct widget QA scripts for the Next.js storefront without weakening
  clearance or protected-content safety checks.
- Extract or rename the shared planned-tool-answer coordinator before removing
  active static `PlannedWorkflow` runtime selection.
- Record only safe IDs, hashes, statuses, bounded counts, bounded reason
  codes, and command names in closeout evidence.
- End Phase 70 with a separate production rollout plan requirement. Do not
  enable production runtime adoption or imply production readiness.

## Prerequisites

- Phase 69 local implementation is closed.
- Phase 69 `assignment_default` provisioning, readiness seal, default
  adoption policy, default observation command, and static-retirement stop gate
  remain available.
- The approved staging tenant public ID is known to the operator and is not
  committed into docs or test defaults unless it is already a public fixture.
- Staging provider credentials and admin QA credentials are available only
  during an operator-approved live validation window.
- The Next.js storefront includes the Phoenix widget embed with browser-safe
  values only: platform origin, tenant public ID, low-privilege `aapv_wgt_`
  token, frame path, clearance selector, protected-content selector, and
  clearance policy.
- Current Next.js clearance markers are:
  `[data-agentic-assistant-platform-clearance]` and
  `[data-agentic-assistant-platform-protected-content]`.
- Forbidden data classes remain forbidden in docs, logs, traces, telemetry,
  LiveView assigns, rendered HTML, JSON responses, runbooks, screenshots, test
  fixtures, and command output: raw prompts, raw customer messages, provider
  payloads, tool payloads, credentials, tokens, token digests, authorization
  headers, private logs, hidden reasoning, and private screenshots.

## Out Of Scope

- Production workflow adoption or production readiness.
- Organization catalog live runtime migration.
- Prompt-body editing.
- Approval-decision persistence.
- Side-effecting tools.
- Cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement.
- Arbitrary live graph topology execution beyond the supported
  `planned_tool_answer` template.
- Trusting model output, browser params, widget attributes, localStorage,
  sessionStorage, postMessage payloads, or user-supplied workflow IDs for
  runtime adoption.

## Sprint 1: Cross-App Target Correction And Smoke Repair

**Goal**: Align docs, operator commands, and direct widget QA scripts with the
current staging boundary before collecting evidence.

**Commit**: `test: align nextjs widget smoke target`

**Demo/Validation**:

- Customer widget evidence targets Next.js `34161/ve/es`.
- Rails `34159` remains documented as admin/API/media/contracts only.
- Widget smoke defaults and selector assertions match the current Next.js
  contract without weakening safety checks.
- Documentation-only validation and focused Playwright dry smoke are ready for
  the next sprint.

### Task 1.1: Record Phase 70 Implementation Start

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: When implementation starts, update the roadmap status from
  planned to in-progress while preserving the existing high-level roadmap
  context and child-plan link.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - The roadmap links to
    `docs/archive/phase-70-nextjs-storefront-default-runtime-evidence-static-retirement-plan.md`.
  - The Phase 70 entry clearly indicates implementation has started only after
    the first execution sprint begins.
  - No Phase 70 completion claim is made before implementation and evidence.
- **Validation**:
  - Proofread changed roadmap section.
  - `git diff --check`

### Task 1.2: Correct Staging Runbook Widget Targets

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Update the Phase 69/Phase 70 default-evidence runbook
  commands so customer widget smoke and live widget attempts use the Next.js
  storefront URL. Keep Rails `34159` as the Rails admin/API contract source of
  truth where appropriate.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Pre-flip and post-flip widget evidence commands use
    `BASE_URL=http://82.39.186.26:34161/ve/es`.
  - Live widget attempt commands use
    `WIDGET_ORIGIN=http://82.39.186.26:34161/ve/es`.
  - Rails `34159` language is not removed from admin/API/media/setup sections
    where it is still correct.
  - Runbook states that Phase 70 does not enable production adoption.
- **Validation**:
  - Proofread changed runbook section.
  - `git diff --check`

### Task 1.3: Update Deterministic Widget Smoke Defaults

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - `.qa/web/tests/admin-staging-correlation.spec.mjs`
  - `.qa/web/tests/widget-live-workflow.spec.ts`
  - `.qa/web/package.json`
- **Description**: Update direct storefront defaults and any Phase 70 helper
  script names so the deterministic smoke and bounded live widget tests target
  Next.js by default. Keep explicit environment overrides.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Default storefront URLs use `http://82.39.186.26:34161/ve/es`.
  - Existing `BASE_URL`, `WIDGET_ORIGIN`, and `STOREFRONT_URL` overrides still
    work for local or emergency runs.
  - Safe diagnostic scrubbers continue redacting tokens, authorization values,
    provider payload markers, and hidden reasoning markers.
  - The package scripts expose a clear Phase 70 command or existing commands
    are documented as Phase 70-compatible.
- **Validation**:
  - `npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`
  - If staging is unavailable, record the first safe failure line and the
    rerun command instead of weakening assertions.

### Task 1.4: Repair Clearance And Protected-Content Assertions

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Update stale Rails-era clearance checks so they validate
  the current Next.js selector contract:
  `[data-agentic-assistant-platform-clearance]` and
  `[data-agentic-assistant-platform-protected-content]`.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Smoke verifies the embed script carries the configured clearance selector,
    protected-content selector, and clearance policy.
  - Smoke verifies the page has matching clearance/protected markers when the
    public storefront renders them.
  - The test still catches unsafe missing selector wiring and widget overlap
    regressions.
  - The sticky-header close-click issue is handled by targeting the iframe
    control reliably, not by skipping close behavior.
- **Validation**:
  - `npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`

## Sprint 2: Pre-Flip Static Live Widget Baseline

**Goal**: Capture repeatable static-runtime baseline evidence from the real
Next.js storefront before assignment-backed default adoption is enabled.

**Commit**: `test: prove nextjs static widget baseline`

**Demo/Validation**:

- Static default execution still works from the Next.js storefront.
- One bounded live LLM widget attempt completes during an approved staging
  window.
- Evidence contains only safe IDs, statuses, hashes, bounded counts, and
  command names.

### Task 2.1: Verify Static Runtime Is Still The Baseline

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
- **Description**: Before collecting pre-flip evidence, verify runtime
  adoption config is disabled or not selecting `assignment_default` for the
  approved tenant.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Operator command or remote-console check confirms static/default-disabled
    state before pre-flip evidence.
  - The check prints no raw config values containing secrets.
  - Any existing assignment remains persisted but not selected as default.
- **Validation**:
  - Run the safe config check documented in the runbook.
  - If remote access is unavailable, mark Sprint 2 blocked and do not proceed
    to the flip.

### Task 2.2: Run Deterministic Next.js Widget Smoke

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - `.qa/web/playwright.config.ts`
- **Description**: Run the shell smoke against the Next.js storefront with the
  Phoenix platform URL and approved tenant public ID.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Widget embed script loads exactly once.
  - Widget iframe/config succeeds.
  - Launcher and panel open/close behavior works despite storefront sticky UI.
  - Clearance/protected-content behavior is preserved.
  - Console and network diagnostics show no new widget-breaking errors.
- **Validation**:
  - `BASE_URL=http://82.39.186.26:34161/ve/es PLATFORM_URL=http://82.39.186.26:34160 TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`

### Task 2.3: Run One Bounded Pre-Flip Live Widget LLM Attempt

- **Location**:
  - `.qa/web/tests/admin-staging-correlation.spec.mjs`
  - `.qa/web/tests/widget-live-workflow.spec.ts`
  - `docs/deployment/staging-runbook.md`
- **Description**: During an operator-approved staging validation window, run
  exactly one bounded live widget attempt from the Next.js storefront.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - The widget creates or restores a session safely.
  - A turn stream starts and completes.
  - A safe LLM attempt record exists.
  - Evidence shows the pre-flip runtime source is static/default-disabled, not
    assignment-backed default.
  - No forbidden data classes are written to command output or artifacts.
- **Validation**:
  - `PHASE51_STAGING_CORRELATION=true WIDGET_TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" WIDGET_ORIGIN=http://82.39.186.26:34161/ve/es PLATFORM_URL=http://82.39.186.26:34160 npm --prefix .qa/web run test:admin-staging-correlation`

### Task 2.4: Record Safe Pre-Flip Evidence

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Add safe completion notes or operator checklist items that
  identify the pre-flip evidence without storing private screenshots or raw
  payloads.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Evidence names command, timestamp, public IDs, and pass/fail status only.
  - Any failure records bounded reason codes and first useful safe failure
    line only.
  - No prompt text, customer text, provider payload, token, token digest,
    authorization header, private log, hidden reasoning, or private screenshot
    is recorded.
- **Validation**:
  - Proofread evidence notes.
  - `git diff --check`

## Sprint 3: Assignment-Default Readiness And Staging Flip

**Goal**: Verify or create the `assignment_default` workflow, seal readiness,
and enable assignment-backed default adoption for the approved staging tenant
only.

**Commit**: `ops: enable staging assignment default evidence`

**Demo/Validation**:

- Phase 69 default provisioning and readiness pass for the approved tenant.
- Runtime adoption config selects only the trusted staging tenant and
  `assignment_default` scope.
- Production remains disabled and out of scope.

### Task 3.1: Verify Default Workflow Provisioning

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/default_storefront_workflow.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Run the Phase 69 verify-only path, then activate only if the
  selected workflow/version/gate is expected for the approved staging tenant.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Verify-only passes for `staging.assignment_default`.
  - Activation is idempotent and reversible.
  - Output includes only public IDs, hashes, statuses, counts, and bounded
    reason codes.
  - Production environment usage is refused.
- **Validation**:
  - `mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id "$TENANT_PUBLIC_ID" --verify-only`
  - If needed:
    `mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id "$TENANT_PUBLIC_ID" --activate`

### Task 3.2: Verify Default-Scope Live Provider Evidence

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase68.live_eval.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase68.live_eval_test.exs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Confirm mandatory live-provider readiness eval evidence
  exists for `assignment_default`, or run the bounded live eval during an
  approved staging validation window.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Evidence is scoped to the same tenant, assistant surface, environment,
    rollout scope, workflow version, graph hash, sidecar hash, and compiled
    hash.
  - `assignment_canary` evidence is not accepted as default readiness.
  - Eval evidence stores no raw prompts, messages, provider payloads, tool
    payloads, tokens, token digests, private logs, or hidden reasoning.
- **Validation**:
  - `mix agentic_assistant_platform_ve.phase68.live_eval --tenant-public-id "$TENANT_PUBLIC_ID" --environment staging --rollout-scope assignment_default --run`

### Task 3.3: Seal Default Readiness

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_ready.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/default_readiness.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase69.default_ready_test.exs`
- **Description**: Verify and seal readiness after deterministic gate and
  live-provider readiness evidence pass.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Readiness summary reports the selected assignment, version, hashes, and
    evidence status safely.
  - Seal is operator-controlled and audit-backed.
  - Missing or stale evidence blocks readiness.
- **Validation**:
  - `mix agentic_assistant_platform_ve.phase69.default_ready --tenant-public-id "$TENANT_PUBLIC_ID"`
  - `mix agentic_assistant_platform_ve.phase69.default_ready --tenant-public-id "$TENANT_PUBLIC_ID" --seal`

### Task 3.4: Enable Trusted Staging Default Adoption

- **Location**:
  - `config/runtime.exs`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Enable assignment-backed default adoption through trusted
  server-side config for the approved tenant only.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Config uses `enabled: true`, `mode: "default"`,
    `strategy: "allowlist"`, `environment: "staging"`, and
    `rollout_scope: "assignment_default"`.
  - Tenant or assistant allowlist contains only the approved staging target.
  - Production config fails closed or remains ignored.
  - Runtime selection ignores browser params, widget attributes, browser
    storage, postMessage payloads, model output, and user-supplied workflow
    IDs.
- **Validation**:
  - Safe remote-console config check.
  - Focused resolver tests if code changes are needed:
    `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`

## Sprint 4: Post-Flip Assignment-Backed Widget Proof

**Goal**: Prove the real Next.js storefront widget path uses assignment-backed
default execution and records only safe metadata after the flip.

**Commit**: `test: prove assignment default widget path`

**Demo/Validation**:

- Deterministic widget smoke still passes after the flip.
- One bounded live LLM widget attempt completes after the flip.
- Runtime metadata shows assignment-backed default selection.
- Public widget contracts remain unchanged.

### Task 4.1: Run Post-Flip Deterministic Widget Smoke

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Re-run the exact deterministic smoke from Sprint 2 against
  the Next.js storefront after runtime adoption is enabled.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Widget script load, iframe/config, launcher, panel, close, clearance, and
    protected-content checks still pass.
  - No browser-visible prompt bodies, provider payloads, admin/integration
    tokens, token digests, private traces, or raw transcripts appear.
  - No unexpected widget API 4xx/5xx responses appear.
- **Validation**:
  - `BASE_URL=http://82.39.186.26:34161/ve/es PLATFORM_URL=http://82.39.186.26:34160 TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`

### Task 4.2: Run One Bounded Post-Flip Live Widget LLM Attempt

- **Location**:
  - `.qa/web/tests/admin-staging-correlation.spec.mjs`
  - `.qa/web/tests/widget-live-workflow.spec.ts`
- **Description**: Run exactly one bounded live widget attempt from the
  Next.js storefront after the flip.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Session, turn stream, LLM attempt, workflow step, usage, and audit records
    are created as expected.
  - Safe metadata includes:
    - `workflow_runtime_source: "assignment"`
    - `rollout_scope: "assignment_default"`
    - `default_selection: "selected"`
  - Output and artifacts contain no forbidden data classes.
- **Validation**:
  - `PHASE51_STAGING_CORRELATION=true WIDGET_TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" WIDGET_ORIGIN=http://82.39.186.26:34161/ve/es PLATFORM_URL=http://82.39.186.26:34160 npm --prefix .qa/web run test:admin-staging-correlation`

### Task 4.3: Verify Safe Runtime Metadata Projection

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata.ex`
  - `test/agentic_assistant_platform_ve/chat/assignment_backed_planned_workflow_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`
- **Description**: Add or update focused assertions that only safe runtime
  metadata reaches provider request metadata, attempt metadata, workflow-step
  metadata, audit events, and browser-observable responses.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Safe assignment metadata is present where required for observation.
  - Unsafe keys are rejected or omitted before persistence/display.
  - Metadata projection remains bounded.
  - Tests cover raw prompt/message/provider/tool/token/header/hidden-reasoning
    regressions.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_planned_workflow_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`

## Sprint 5: Observation, Audit Review, And Rollback Rehearsal

**Goal**: Accept or reject the flipped default state using safe observation,
audit review, rollback trigger evaluation, and reversible rollback rehearsal.

**Commit**: `ops: record assignment default observation gate`

**Demo/Validation**:

- `assignment_default` observation threshold passes or blocks.
- Safe audit review passes or blocks.
- Rollback trigger recommendation is known.
- Rollback paths are rehearsed without deleting evidence.
- Final staging state is assignment-backed default enabled only if all gates
  pass.

### Task 5.1: Run Default Observation

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_observe.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Run the safe default observation command for the approved
  tenant and minimum default turn threshold.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Observation is scoped to `staging.assignment_default`.
  - Minimum default turn threshold is met or the phase blocks before static
    retirement.
  - Rollback trigger recommendation is `ready` before acceptance.
  - Output contains only safe metadata and bounded counts.
- **Validation**:
  - `mix agentic_assistant_platform_ve.phase69.default_observe --tenant-public-id "$TENANT_PUBLIC_ID" --min-default-turns "$PHASE69_MIN_DEFAULT_TURNS" --max-observation-records 500 --audit`

### Task 5.2: Review Safe Audit Records

- **Location**:
  - `lib/agentic_assistant_platform_ve/audit.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Review bounded audit records for default observation,
  readiness seal, live eval, activation, and widget runtime metadata.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Audit records include public IDs, hashes, rollout scope, status, counts,
    and bounded reason codes.
  - Audit records do not include forbidden data classes.
  - Unsafe audit findings block static retirement.
- **Validation**:
  - Run the safe `Audit.list_events/1` projection documented in the runbook.
  - Proofread copied evidence snippets before committing.

### Task 5.3: Rehearse Rollback Paths

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
- **Description**: Rehearse immediate rollback paths without deleting evidence:
  runtime config disable before static retirement, assignment disable or
  revocation, assignment rollback to a compatible known-good version, and kill
  switch.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Runtime config disable returns the system to static/default-disabled state
    before static retirement.
  - Assignment disable/revocation stops active assignment resolution when
    config is re-enabled.
  - Assignment rollback requires compatible deterministic, live-provider, and
    readiness evidence.
  - Kill switch blocks assignment-backed selection.
  - Rehearsal leaves the system in the intended final state:
    assignment-backed default enabled only when all gates pass; otherwise
    default-disabled/static fallback with evidence preserved.
- **Validation**:
  - Focused rollback/resolver tests if code changes are needed:
    `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
    `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
  - Run documented safe operator commands during the staging window.

### Task 5.4: Record Acceptance Or Blocker Decision

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Record whether Phase 70 evidence is accepted for static
  retirement or blocked. Do not proceed to Sprint 6 unless every strict gate
  has passed.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Decision includes safe command names, public IDs, hashes, statuses, counts,
    and bounded reason codes only.
  - If blocked, the plan records the exact safe blocker and leaves
    assignment-backed default disabled or static fallback available.
  - If accepted, the plan explicitly authorizes Sprint 6 static runtime
    extraction and retirement.
- **Validation**:
  - Proofread decision notes.
  - `git diff --check`

## Sprint 6: Shared Engine Extraction And Static Runtime Retirement

**Goal**: Remove active dependency on the deprecated static
`PlannedWorkflow` wrapper after evidence acceptance by extracting a shared
planned-tool-answer engine and making assignment-backed execution use it
directly.

**Commit**: `refactor: retire static planned workflow runtime`

**Demo/Validation**:

- Assignment-backed execution no longer delegates to the static wrapper.
- Active static runtime selection is removed.
- Unassigned or invalid assignment-backed traffic fails closed with bounded
  public errors instead of falling back to static execution.
- Historical docs/archive references can remain, but active runtime and tests
  no longer depend on the static wrapper.

### Task 6.1: Add Characterization Tests Before Extraction

- **Location**:
  - `test/agentic_assistant_platform_ve/chat_test.exs`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve/chat/assignment_backed_planned_workflow_test.exs`
  - related `test/agentic_assistant_platform_ve/chat/runtime/*_test.exs`
- **Description**: Lock down current supported `planned_tool_answer` behavior
  before moving code out of `PlannedWorkflow`.
- **Dependencies**: Sprint 5 accepted.
- **Acceptance Criteria**:
  - Tests cover answer-now, tool-assessment, final-answer retry, failure, and
    assignment-backed metadata paths.
  - Tests cover fail-closed behavior for missing assignment, invalid version,
    stale evidence, kill switch, unsupported shape, and unsafe metadata.
  - Tests assert no static fallback once a request is assignment-selected.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_planned_workflow_test.exs`

### Task 6.2: Extract Shared Planned-Tool-Answer Engine

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
  - `lib/agentic_assistant_platform_ve/chat/runtime/planned_tool_answer_engine.ex`
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
- **Description**: Move the shared planner/tool/final-answer coordinator into
  a neutral engine module, such as
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine`, and make
  assignment-backed execution call that engine directly.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - The extracted engine keeps the same public inputs and outputs used by chat
    runtime tests.
  - Assignment-backed runtime validates the persisted compiled shape, projects
    safe metadata, wraps ops, and calls the shared engine directly.
  - No prompt, message, provider, tool, token, authorization, private log, or
    hidden-reasoning payload becomes browser-visible or audit-visible.
  - Module names and docs no longer describe assignment-backed execution as
    delegating to the static runtime.
- **Validation**:
  - Focused runtime tests from Task 6.1.
  - `mix compile --warnings-as-errors`

### Task 6.3: Remove Static Runtime Selection

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat_test.exs`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
- **Description**: Remove active selection of
  `Chat.Runtime.PlannedWorkflow`. After retirement, supported storefront
  `planned_tool_answer` traffic resolves through assignment-backed execution or
  fails closed with bounded public behavior.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - `Chat` no longer aliases or calls the static wrapper.
  - Runtime adoption disabled after retirement no longer means static
    fallback; it produces the documented bounded unavailable behavior unless a
    valid assignment-backed path is selected.
  - Static-only tests are removed or rewritten against the shared engine.
  - Historical docs/archive references are not churned.
- **Validation**:
  - `rg -n "Chat.Runtime.PlannedWorkflow|PlannedWorkflow.run|planned_workflow.ex" lib test`
  - Focused chat and runtime tests.

### Task 6.4: Update Post-Retirement Runbook Semantics

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/agentic-workflow-staging-default-runtime-migration-contract.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Document the new rollback semantics after static
  retirement.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - Runbook says runtime config disable no longer falls back to static
    execution after retirement.
  - Safe rollback paths are assignment disable/revocation, assignment rollback
    to compatible known-good version, activation kill switch, or bounded public
    failure behavior until a fixed default assignment is available.
  - Production rollout remains deferred to a separate plan.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

## Sprint 7: Closeout, Validation, And Production Handoff

**Goal**: Finalize Phase 70 with complete local/staging validation, safe
evidence notes, and a clear production-planning handoff.

**Commit**: `docs: close phase 70 staging default runtime`

**Demo/Validation**:

- Phase 70 acceptance checklist is complete or clearly blocked.
- Final validation commands have passed or documented staging-only blockers.
- Production rollout is explicitly deferred to a new plan.

### Task 7.1: Run Focused Runtime And QA Checks

- **Location**:
  - changed runtime tests
  - `.qa/web/tests/staging-widget.spec.mjs`
  - `.qa/web/tests/admin-staging-correlation.spec.mjs`
  - `.qa/web/tests/widget-live-workflow.spec.ts`
- **Description**: Run focused checks for all changed runtime, metadata, QA,
  and runbook surfaces.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Focused ExUnit tests pass.
  - Deterministic Next.js widget smoke passes.
  - Live LLM attempt evidence has already been accepted from Sprints 2 and 4.
  - Any staging-only limitation is documented with rerun commands.
- **Validation**:
  - Relevant `mix test path/to/test_file.exs` commands.
  - `npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`

### Task 7.2: Run Project Quality Gates

- **Location**:
  - whole repository
- **Description**: Run final quality checks.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Formatting is clean.
  - Compilation has no warnings.
  - Diff has no whitespace errors.
  - Project precommit passes unless a documented staging-only limitation
    prevents it.
- **Validation**:
  - `mix format --check-formatted`
  - `mix compile --warnings-as-errors`
  - `git diff --check`
  - `mix precommit`

### Task 7.3: Update Phase 70 Completion Notes

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/deployment/staging-runbook.md`
  - this plan file
- **Description**: Record completion notes with safe evidence and deferred
  work.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Completion notes include the accepted final staging state:
    assignment-backed default enabled if every gate passed, otherwise
    default-disabled/static fallback state before retirement or bounded
    assignment-only failure behavior after retirement.
  - Notes include only safe command names, public IDs, hashes, statuses,
    counts, and bounded reason codes.
  - Notes explicitly say production rollout requires a separate plan.
  - Notes preserve remaining deferred work: organization catalog migration,
    prompt editing, approval persistence, side-effecting tools, and commerce
    mutations.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 7.4: Handoff Next Phase Requirement

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Add a concise next-phase handoff. The next phase should be
  either production deployment planning or organization catalog runtime
  migration, but not both.
- **Dependencies**: Task 7.3.
- **Acceptance Criteria**:
  - The roadmap does not imply production readiness from staging evidence
    alone.
  - Production adoption requires a separate deployment plan with production
    evidence thresholds, observation windows, rollback, and client readiness.
  - Organization catalog migration remains a separate scoped phase.
- **Validation**:
  - Proofread changed roadmap.
  - `git diff --check`

## Testing Strategy

- Start with focused ExUnit tests for changed runtime selection, assignment
  resolver behavior, metadata projection, readiness, observation, and rollback
  logic.
- Run deterministic Playwright widget smoke against
  `http://82.39.186.26:34161/ve/es` before and after the default flip.
- Run exactly one bounded live widget LLM attempt before the flip and exactly
  one bounded live widget LLM attempt after the flip during an
  operator-approved staging window.
- Use compact Playwright reporters and safe diagnostics only. Capture expensive
  artifacts only on failure, and do not commit private screenshots, traces, raw
  logs, tokens, prompts, customer text, provider payloads, or hidden reasoning.
- Run `mix compile --warnings-as-errors`, `mix format --check-formatted`,
  `git diff --check`, and `mix precommit` before closeout unless a documented
  staging-only limitation prevents one of those checks.

## Acceptance Checklist

- [x] Active customer-widget QA target is documented and used as
      `http://82.39.186.26:34161/ve/es`.
- [x] Rails `34159` is not used as the public widget acceptance target.
- [x] Pre-flip deterministic widget smoke passes from the Next.js storefront.
- [x] Pre-flip bounded live widget LLM attempt passes from the Next.js
      storefront while static/default-disabled state remains the baseline.
- [x] `assignment_default` provisioning/readiness succeeds for the approved
      staging tenant and remains reversible.
- [x] Assignment-backed default adoption is enabled only for the approved
      staging tenant in `staging.assignment_default`.
- [x] Post-flip deterministic widget smoke passes from the Next.js storefront.
- [x] Post-flip bounded live widget LLM attempt passes with assignment-backed
      default metadata.
- [x] `assignment_default` observation threshold passes.
- [x] Safe audit review finds no forbidden data classes.
- [x] Rollback rehearsal covers runtime config disable, assignment
      disable/revocation or known-good assignment rollback target, and kill
      switch.
- [x] Static `PlannedWorkflow` is retired from active runtime and tests only
      after shared-engine extraction and accepted evidence.
- [x] Final validation passes or records exact staging-only blockers.
- [x] Production rollout remains deferred to a separate plan.

## Potential Risks And Gotchas

- The Next.js storefront can render the widget while still having layout
  differences that break stale Rails-era Playwright assertions. Fix the smoke
  to reflect the current contract without skipping real safety checks.
- Live LLM attempts depend on staging provider credentials, rate limits, model
  availability, and operator timing. If the provider window is unavailable,
  block the flip instead of accepting fake-provider evidence.
- `assignment_canary` evidence from Phase 68 is useful context but must not be
  accepted as `assignment_default` readiness.
- Static runtime retirement is a refactor with behavioral risk. Add
  characterization tests before extraction and keep the shared engine behavior
  stable.
- Removing static fallback changes rollback semantics. Before retirement,
  config disable can restore static/default-disabled behavior. After
  retirement, rollback must use assignment disable/revocation, assignment
  rollback, kill switch, or bounded public failure behavior.
- Runbook output and test artifacts can accidentally leak tokens or private
  prompts. Keep diagnostics sanitized and store only safe summaries.
- Historical docs/archive references to `PlannedWorkflow` should not be churned
  just to make `rg` empty. Active `lib/` and `test/` references are the
  retirement target.

## Rollback Plan

- Before static retirement, immediately disable runtime adoption by deleting or
  setting `:agentic_workflow_runtime_adoption` to disabled. This restores the
  static/default-disabled path while evidence is preserved.
- Disable or revoke the active `assignment_default` assignment through the
  Phase 69 operator task when assignment-backed traffic must stop resolving
  after config is re-enabled.
- Roll back to a prior compatible known-good workflow version only when that
  version has compatible deterministic, live-provider, and readiness evidence.
- Use the activation kill switch to block assignment-backed selection for the
  tenant storefront default scope.
- After static retirement, do not rely on config disable as static fallback.
  Use assignment rollback/disable, kill switch, or bounded public unavailable
  behavior until a valid default assignment is restored.

## Completion Notes

Completion notes must include only safe command names, public IDs, hashes,
statuses, bounded counts, bounded reason codes, and final staging state. Do not
include private screenshots, raw logs, raw prompts, raw customer messages,
provider payloads, tool payloads, credentials, tokens, token digests,
authorization headers, hidden reasoning, or private traces.

### Sprint 1

- Committed as `e599b39` with message
  `test: align nextjs widget smoke target`.
- Updated active widget QA defaults and runbook commands to the Next.js
  storefront target `http://82.39.186.26:34161/ve/es`.
- Focused deterministic smoke passed with 4 tests and 1 intentional skip:
  `npx playwright test tests/staging-widget.spec.mjs --project=chromium
  --reporter=dot`.

### Sprint 2

- Staging release runtime adoption config was verified unset or disabled before
  collecting pre-flip evidence.
- Pre-flip deterministic Next.js widget smoke passed with 4 tests and 1
  intentional skip.
- Phase 70 live widget/admin correlation passed with safe public evidence IDs:
  `chat_sess_gAdRh9VwOeeBGqoH0cLXkVEP`,
  `chat_turn_zMa3kUAO4bl4tRe_Dk26hWQq`, and attempt `107`.
- Safe request statuses were config `200`, session create `201`, and turn
  stream `200`; browser/admin error, request failure, and failed-response
  counts were all `0`.

### Sprint 3

- Fixed the live-provider capability-gap failure with commit `88d3d1d` by
  allowing price/product mutation limitation wording only in planner
  capability-gap context while still rejecting completed price mutation claims.
- Staging release `31b9afe175b58bf530c9cea86cb59c0014166e67` booted healthy
  with server-side assignment-backed default adoption enabled for one tenant
  allowlist entry and no assistant allowlist entries.
- Default provisioning/readiness selected workflow `wf_q1cIk8PpMrYZfVHU`,
  version `wfv_debxxow_RXllpuJc`, assignment `wfa_9DhUcJ064jbZJ56i`, gate
  `wfg_bh1YsCaKeq25ibnq`, graph hash
  `4f81213c6f586e8fa5479ebcde932893472c9dcb0244150b694bdf869daf6363`,
  sidecar hash `c66d84b20522bd74a91b43f54ff4e85fc0ee5cccb9efd78b12cb146b2ecbf5e0`,
  and compiled hash
  `96007b33ae2545309e2afa52b480f95a05089fe752345458b4b51193fe36df7b`.
- Live-provider readiness eval `wfe_i94ZndKiJHqXGrwK` passed for
  `assignment_default` with 5 required cases passed, 0 failed, 0 blocked, and
  0 skipped.
- Default readiness was sealed at `2026-07-03T19:01:24Z`; release-side
  resolver validation selected `workflow_runtime_source=assignment`,
  `rollout_scope=assignment_default`, and `default_selection=selected`.
- Sprint 5 later accepted observation, audit, and rollback rehearsal after
  release `7845f1b6dfdb11465ed9f39253dd8ce9a5445a37` corrected rollback
  projection semantics.

### Sprint 4

- Updated the deterministic widget smoke so it waits for the current Next.js
  streaming/hydration timing and moves the pointer away before asserting the
  compact non-hover launcher state.
- Post-flip deterministic Next.js widget smoke passed with 2 applicable tests
  and 3 intentional prerequisite skips.
- Phase 70 post-flip live widget/admin correlation passed with safe public
  evidence IDs: `chat_sess_HPjpzDitROcwv6mt-Lqajjxx`,
  `chat_turn_Oz3DCSdluTsL5Kym1Rj8YSWT`, and attempt `146`.
- Safe request statuses were config `200`, session create `201`, and turn
  stream `200`; browser/admin error, request failure, and failed-response
  counts were all `0`.
- Safe metadata verification for attempt `146` and linked workflow steps showed
  `workflow_runtime_source=assignment`, `rollout_scope=assignment_default`,
  `default_selection=selected`, assignment `wfa_9DhUcJ064jbZJ56i`, workflow
  `wf_q1cIk8PpMrYZfVHU`, version `wfv_debxxow_RXllpuJc`, gate
  `wfg_bh1YsCaKeq25ibnq`, and live eval `wfe_i94ZndKiJHqXGrwK`.
- Focused metadata projection tests passed:
  `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_planned_workflow_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`.

### Sprint 5

- Fixed rollback projection semantics with commit `7845f1b`: recovered failed
  LLM retry attempts remain visible as `failed_llm_attempt_count`, while the
  rollback-facing `provider_error_count` now counts terminal failed workflow
  steps.
- Focused validation passed:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`,
  `mix compile --warnings-as-errors`, and
  `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`.
- Staging release `7845f1b6dfdb11465ed9f39253dd8ce9a5445a37` booted healthy
  and `/up` returned `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
- Default observation passed for `staging.assignment_default`: 11 default turns
  met the threshold of 10, deterministic gate and live eval were passed,
  rollback recommendation was `ready`, and no rollback trigger codes were
  present.
- Latest safe audit projection passed for default observation, default
  readiness, and runtime adoption records. The latest observation counts were
  `workflow_step_count=28`, `llm_attempt_count=39`,
  `failed_llm_attempt_count=18`, `provider_error_count=1`,
  `schema_failure_count=0`, `unsafe_runtime_metadata_count=0`, and
  `unsupported_workflow_shape_count=0`.
- Rollback rehearsal preserved the final default-enabled state: config disable
  resolved to static with `blocked_reason=adoption_disabled`,
  transaction-rolled-back assignment disable resolved with
  `blocked_reason=missing_assignment`, transaction-rolled-back kill switch
  resolved with `blocked_reason=killed`, and active assignment
  `wfa_9DhUcJ064jbZJ56i` remained active afterward.

### Sprint 6

- Extracted the shared planner/tool/final-answer coordinator to
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine`.
- Updated `AssignmentBackedPlannedWorkflow` to validate the persisted compiled
  shape, project safe runtime metadata, wrap ops, and call the shared engine
  directly.
- Removed active static `Chat.Runtime.PlannedWorkflow` selection from `Chat`.
  Disabled, unselected, missing, killed, or invalid assignment-backed adoption
  now returns bounded unavailable behavior instead of running the retired
  static wrapper.
- Converted planned-runtime tests to use assignment-backed runtime fixtures and
  renamed the characterization suite to
  `planned_tool_answer_engine_test.exs`.
- Validation passed:
  `mix test test/agentic_assistant_platform_ve/chat_test.exs test/agentic_assistant_platform_ve/chat_response_test.exs test/agentic_assistant_platform_ve/chat/runtime/planned_tool_answer_engine_test.exs test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`,
  `mix compile --warnings-as-errors`, `git diff --check`, and
  `rg -n "Chat\\.Runtime\\.PlannedWorkflow|\\bPlannedWorkflow\\.run|planned_workflow\\.ex" lib test`
  returned no active static wrapper references.

### Sprint 7

- Deployed commit `292b282b8532874751145f26c6bd261bcb3eac8d` to Phoenix
  staging with the direct-port Kamal sequence. `/up` returned
  `{"status":"ok","app":"agentic_assistant_platform_ve"}`, and
  `kamal app version -d staging` reported the same commit.
- Focused runtime validation passed:
  `mix test test/agentic_assistant_platform_ve/chat_test.exs test/agentic_assistant_platform_ve/chat_response_test.exs test/agentic_assistant_platform_ve/chat/runtime/planned_tool_answer_engine_test.exs test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
  completed with 62 tests and 0 failures.
- Regression coverage for tests that previously depended on static fallback was
  aligned with assignment-backed runtime fixtures. The affected subset
  completed with 136 tests and 0 failures, and `mix precommit` completed with
  1483 tests and 0 failures.
- Final deterministic Next.js storefront widget smoke passed from `.qa/web`
  with `4 passed` and `1 skipped`:
  `npm exec -- playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`.
- Live-only browser specs remained guarded by explicit opt-in flags at closeout:
  `tests/admin-staging-correlation.spec.mjs` and
  `tests/widget-live-workflow.spec.ts` each reported `1 skipped`. Phase 70
  uses the accepted bounded live widget evidence from Sprints 2 and 4 instead
  of spending another provider attempt during closeout.
- Final local quality gates passed: `mix format --check-formatted`,
  `mix compile --warnings-as-errors`, `git diff --check`, and
  `mix precommit`.
- Production `assignment_default` adoption is not enabled or claimed by this
  phase. Production rollout requires a separate plan with production evidence
  thresholds, observation windows, rollback ownership, client readiness, and
  operator approval.
- Recommended next phase: production deployment planning for
  `assignment_default`. Organization catalog runtime migration remains a
  separate scoped phase and should not be merged into the production rollout
  plan.
