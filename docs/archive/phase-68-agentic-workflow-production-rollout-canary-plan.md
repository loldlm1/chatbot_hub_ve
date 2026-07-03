# Plan: Phase 68 Agentic Workflow Production Readiness And Canary Rollout

**Generated**: 2026-07-03
**Status**: Completed on 2026-07-03
**Estimated Complexity**: High / Security-Sensitive Agent Runtime Rollout,
Live LLM Evidence, Canary Routing, Operational Rollback
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 68 turns the Phase 67 assignment-backed `planned_tool_answer` staging
slice into a production-readiness rollout discipline. The project does not yet
have a production app, so staging is the main validation target for this phase.
The goal is to prove that persisted workflow assignment-backed execution can be
selected, observed, expanded, and rolled back safely before a later phase makes
it the broad default for tenant storefront traffic.

Phase 68 should not flip all staging or future production chat traffic to the
persisted workflow by default. General traffic should continue through the
static runtime:

```text
AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
```

Only explicitly selected canary traffic should use the assignment-backed
runtime:

```text
AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow
```

This answers the default-runtime question directly: Phase 68 validates the new
persisted `planned_tool_answer` workflow under trusted staging canary controls.
A later phase should use Phase 68 evidence to decide when tenant storefront
traffic can default to assignment-backed execution. Organization default
runtime migration should remain a separate later phase.

Implementation must complete and validate one sprint before moving to the next.
Each sprint below should end with a sprint-specific commit after validation.

## User Decisions Resolved For This Plan

- Phase 68 focuses on assignment-backed tenant storefront `planned_tool_answer`
  production readiness, live evidence, canary routing, observation windows, and
  rollback triggers.
- Organization catalog migration is out of scope for Phase 68.
- There is no production app yet. Staging is the production-readiness validation
  target.
- The static planned workflow runtime remains the broad default during Phase
  68.
- Assignment-backed execution is selected only for trusted canary traffic.
- Real live LLM attempts are mandatory evidence before canary rollout is
  considered production-ready.
- Canary routing must be trusted server-side routing only. Browser params,
  widget attributes, localStorage, sessionStorage, postMessage payloads, model
  output, and user-supplied workflow IDs must not influence routing.
- Observation should use an operator-approved shorter staging window plus a
  minimum sample threshold defined in config or the runbook. Do not require a
  fixed 24-hour window in this development phase.
- Rollback starts manual and operator-driven. The phase should define trigger
  evidence and safe alerts, but should not add fully automatic production
  rollback unless implementation proves current observability is strong enough.
- Operator UI should remain minimal and extend existing builder/gate surfaces
  only if needed.
- Prefer existing workflow version, assignment, eval run, gate decision, kill
  switch, audit, workflow step, LLM attempt, and usage records before adding
  new durable rollout tables.

## Current Context

Phase 67 completed:

- app-managed `planned_tool_answer` template loading
- idempotent staging bootstrap for tenant storefront assignments
- trusted runtime adoption config under `:agentic_workflow_runtime_adoption`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver`
- `AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow`
- chat facade routing through trusted server-side runtime adoption policy
- static runtime fallback for unselected traffic
- fail-closed behavior for explicitly selected assignment-backed traffic
- safe runtime metadata in provider requests, attempts, workflow steps, and
  audit events
- staging rollout and rollback documentation

Important current code boundaries:

- `AgenticAssistantPlatformVe.Chat` owns the public chat facade and selects the
  planned workflow runtime.
- `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` is the broad
  static live runtime default.
- `AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow`
  validates the persisted shape and delegates provider/tool/persistence
  behavior to the current planned workflow runtime.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy` is pure
  policy. It currently supports staging only and rejects production.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver`
  loads active assignments and verifies kill switches, gate evidence, and
  supported `planned_tool_answer` shape.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Runner` is deterministic
  only. It explicitly does not call live providers.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Evals.SuiteRegistry` currently
  exposes the deterministic required suite
  `workflow_eval.planned_tool_answer.required_v1`.
- Existing builder LiveViews own upload, preview, diff, simulation, eval gate,
  activation, rollback, and kill-switch workflows.
- Existing staging runbook documents Phase 67 bootstrap, runtime adoption
  enable/disable, safe audit review, and rollback.

Phase 67 still deferred:

- production default assignment-backed execution
- live-provider evals as required gates
- percentage or cohort canaries
- observation windows and automated rollback triggers
- organization catalog live runtime migration
- prompt-body editing
- approval-decision persistence
- side-effecting tools

## Non-Goals

- No global default flip to assignment-backed execution.
- No broad staging default flip without canary selection.
- No production environment enablement until a production app exists and a
  later production deployment plan approves it.
- No organization catalog live runtime migration.
- No tenant admin, organization admin, reporting, document, mailer, CRUD, or
  support assistant migration.
- No arbitrary graph topology execution in live chat.
- No prompt-body editing.
- No browser-visible prompt bodies.
- No approval decision persistence or reviewer UI.
- No side-effecting tools.
- No cart, checkout, order, product mutation, support handoff, admin CRUD,
  email, destructive action, or money movement.
- No model output, browser state, request params, or widget state authorizing
  runtime adoption, rollout expansion, rollback, activation, tool access, or
  retrieval scope.
- No new frontend framework, graph editor, or Mermaid JavaScript renderer.
- No new external dependency unless the implementation proves existing project
  tools cannot safely satisfy the phase.

## Prerequisites

- Phases 57 through 67 are implemented and passing.
- The Phase 67 `planned_tool_answer` bootstrap can create or verify a tenant
  storefront staging assignment.
- Required deterministic eval evidence can be generated and gate decisions can
  pass for the same owner, assistant surface, environment, and rollout scope.
- Existing live LLM provider configuration is available in staging for bounded
  real attempts.
- The staging tenant has widget, e-commerce integration, catalog/RAG, and
  provider configuration needed for representative storefront chat smokes.
- Existing activation kill switches are available for the target owner,
  assistant surface, environment, and rollout scope.
- Operators can disable `:agentic_workflow_runtime_adoption` immediately.
- All live eval fixtures, reports, audit metadata, logs, traces, screenshots,
  and runbook notes must exclude raw prompts, raw customer messages, raw
  provider payloads, raw tool args/results, credentials, tokens, token digests,
  authorization headers, session cookies, private logs, and hidden reasoning.

## Sprint 1: Contract, Decisions, And Rollout Vocabulary

**Goal**: Define Phase 68's runtime, evidence, canary, observation, and rollback
contract before changing code.

**Commit**: `docs: define phase 68 workflow rollout contract`

**Demo/Validation**:

- A contract document states that staging is the production-readiness target.
- The contract distinguishes static default traffic from assignment-backed
  canary traffic.
- The contract states that broad default migration is deferred to a later
  phase.
- Documentation validation passes.

### Task 1.1: Add Phase 68 Contract

- **Location**:
  - `docs/agentic-workflow-production-rollout-canary-contract.md`
- **Description**: Add a contract for staging-as-production-readiness canary
  rollout. Include runtime source semantics, live-provider eval evidence,
  canary routing, observation windows, rollback triggers, safe metadata,
  forbidden data classes, and out-of-scope items.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract states that there is no production app yet and staging is the
    Phase 68 production-readiness validation target.
  - Contract states that `PlannedWorkflow` remains the broad default during
    Phase 68.
  - Contract states that assignment-backed execution is canary-only.
  - Contract states that a later phase owns the broad tenant default flip.
  - Contract states that organization catalog runtime migration is deferred.
  - Contract defines safe live-provider eval evidence fields.
  - Contract defines forbidden data classes.
  - Contract defines manual rollback and kill-switch expectations.
- **Validation**:
  - Proofread changed docs.
  - `mix format --check-formatted`
  - `git diff --check`

### Task 1.2: Define Canary Vocabulary

- **Location**:
  - `docs/agentic-workflow-production-rollout-canary-contract.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Define the rollout terms used by code, audits, runbooks, and
  UI.
- **Dependencies**: Task 1.1.
- **Recommended Terms**:
  - `static_default`: unselected traffic uses `PlannedWorkflow`
  - `assignment_canary`: explicitly selected assignment-backed traffic
  - `assignment_observed`: canary traffic has enough safe evidence for review
  - `assignment_ready`: operator-approved state after evidence review
  - `assignment_blocked`: canary halted by gate, kill switch, unsafe metadata,
    failed live evidence, or rollback trigger
- **Acceptance Criteria**:
  - Terms are stable and safe to include in audit metadata.
  - Terms do not imply a broad default flip.
  - Terms distinguish canary eligibility from activation assignment state.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 1.3: Update Roadmap Phase 68 Entry

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Add Phase 68 as the next planned child phase after Phase 67.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Roadmap links to this Phase 68 child plan.
  - Roadmap states Phase 68 is planned, not complete.
  - Roadmap captures staging-as-production-readiness, live LLM evidence,
    canary routing, observation thresholds, rollback triggers, and static
    default preservation.
- **Validation**:
  - Proofread roadmap.
  - `git diff --check`

## Sprint 2: Live Provider Eval Evidence

**Goal**: Add mandatory bounded live LLM evidence for staging canary readiness
without storing sensitive payloads.

**Commit**: `feat: add live provider workflow eval evidence`

**Demo/Validation**:

- Operators can run a live-provider eval suite for a bootstrapped tenant
  storefront staging assignment.
- Live eval evidence persists through existing eval records where practical.
- Gate or readiness checks can distinguish deterministic evals from live
  provider evidence.
- Raw prompts, messages, provider payloads, and tool payloads are not stored.

### Task 2.1: Define Live Provider Eval Suite

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/suite_registry.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/suite.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/evals/suite_registry_test.exs`
- **Description**: Add an app-managed live-provider suite ref for the current
  storefront `planned_tool_answer` workflow.
- **Dependencies**: Sprint 1.
- **Recommended Suite Ref**:
  - `workflow_eval.planned_tool_answer.live_provider_readiness_v1`
- **Recommended Runner**:
  - `live_provider_readiness`
- **Acceptance Criteria**:
  - Suite is separate from deterministic required activation evals.
  - Suite is limited to the current supported storefront template.
  - Suite cases cover fast answer, clarification, tool path, capability gap,
    schema failure handling, and provider failure handling where feasible.
  - Suite metadata is artifact-safe.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/suite_registry_test.exs`

### Task 2.2: Add Live Provider Eval Runner

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/live_provider_runner.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/runner.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/evals/live_provider_runner_test.exs`
- **Description**: Add a bounded runner that executes representative live LLM
  attempts through the same provider/runtime boundary used by staging chat,
  while persisting only safe result summaries.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Runner requires explicit operator invocation or explicit test opts.
  - Runner does not run during normal activation by accident.
  - Runner enforces max cases, timeout, provider request cap, and cost/token
    metadata caps.
  - Runner records pass/fail/block/skipped status and safe reason codes.
  - Runner records model/provider route metadata only when safe.
  - Runner does not persist raw prompts, raw messages, provider request bodies,
    provider response bodies, raw retrieved text, raw tool args/results, or
    hidden reasoning.
  - Tests use fake or Mox provider boundaries for unit coverage and a tagged
    integration path for real staging validation.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/live_provider_runner_test.exs`
  - Tagged live validation command documented but not run by default unless
    staging credentials are intentionally available.

### Task 2.3: Persist Safe Live Evidence With Existing Eval Records

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/eval_run.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/eval_case_result.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/report.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/projection.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/evals/eval_run_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/evals/report_test.exs`
- **Description**: Use existing eval run and case-result tables for live
  evidence if their current fields can safely represent runner, conclusion,
  counts, hashes, and safe metadata.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - No new table is added unless existing records cannot represent immutable
    safe evidence.
  - `runner` and `runner_version` distinguish deterministic and live-provider
    evidence.
  - Report JSON stores only safe bounded summaries.
  - Unsafe metadata is rejected before persistence.
  - Existing deterministic eval behavior is unchanged.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/eval_run_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/report_test.exs`

### Task 2.4: Add Operator Command For Live Readiness Eval

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase68.live_eval.ex`
  - `lib/agentic_assistant_platform_ve/seeds.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve_phase68_live_eval_test.exs`
- **Description**: Add an explicit Mix task or release-callable seed function
  to run live-provider readiness evals for one trusted tenant storefront
  staging target.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Requires trusted `--tenant-public-id`, `--environment staging`, and
    `--rollout-scope`.
  - Defaults to verify-only behavior unless a run flag is supplied.
  - Prints only public IDs, hashes, statuses, counts, and reason codes.
  - Refuses organization scopes and unsupported surfaces.
  - Refuses production environment in Phase 68.
  - Does not print secrets, prompts, raw messages, provider payloads, tool
    payloads, token digests, authorization headers, or hidden reasoning.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve_phase68_live_eval_test.exs`

## Sprint 3: Canary Runtime Selection Policy

**Goal**: Add trusted server-side canary selection while keeping static runtime
as the broad default.

**Commit**: `feat: add workflow runtime canary policy`

**Demo/Validation**:

- With canary disabled, all traffic uses static runtime.
- With canary enabled, only trusted selected traffic becomes assignment-backed.
- Selection is deterministic and auditable without browser-controlled inputs.
- Selected assignment-backed traffic still fails closed.

### Task 3.1: Add Canary Policy Module

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`
- **Description**: Add pure policy for canary eligibility and deterministic
  selection. Keep environment, surface, tenant, assistant, and rollout scope
  checks server-side.
- **Dependencies**: Sprint 2.
- **Recommended Config Shape**:
  - `enabled: true`
  - `environment: "staging"`
  - `rollout_scope: "assignment_canary"`
  - `tenant_public_ids: [...]`
  - `assistant_public_ids: [...]`
  - `strategy: "allowlist" | "percentage" | "cohort"`
  - `percentage: 0..100`
  - `cohort_keys: [...]`
  - `min_live_eval_required: true`
  - `min_observed_turns: 10`
- **Acceptance Criteria**:
  - Policy is pure and testable.
  - Policy never reads request params or browser state.
  - Policy uses only trusted runtime scope and server config.
  - Percentage selection uses deterministic hashing of trusted identifiers, not
    random per-request selection.
  - Default config keeps assignment-backed traffic disabled.
  - Production remains unsupported in Phase 68 unless a later plan creates a
    production app and approves it.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`

### Task 3.2: Extend Live Assignment Resolver With Readiness Evidence

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`
- **Description**: Require compatible live-provider readiness evidence before
  canary selection can return assignment-backed execution.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Resolver still checks assignment, valid version, compilation, supported
    shape, deterministic activation gate, and kill switch.
  - Resolver additionally checks latest compatible live-provider eval evidence
    for the same owner, surface, environment, rollout scope, workflow version,
    graph hash, sidecar hash, and compiled hash.
  - Missing, failed, stale, wrong-scope, wrong-environment, wrong-rollout, or
    wrong-hash live evidence blocks canary selection.
  - Blocked metadata uses bounded reason codes.
  - Safe metadata may include live eval public ID and runner ref, but not raw
    eval payloads.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`

### Task 3.3: Preserve Static Default In Chat Facade

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Keep the chat facade default path on `PlannedWorkflow` while
  allowing selected canary traffic to use assignment-backed execution.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Disabled config uses static runtime.
  - Unlisted tenants use static runtime.
  - Non-canary rollout scopes use static runtime.
  - Selected canary traffic uses assignment-backed runtime only after all
    evidence checks pass.
  - Explicitly selected but invalid assignment-backed traffic fails closed.
  - Existing public widget/API contracts remain unchanged.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`

## Sprint 4: Observation Windows And Rollback Triggers

**Goal**: Provide safe evidence for whether a staging canary can be expanded,
held, or rolled back.

**Commit**: `feat: add workflow rollout observation evidence`

**Demo/Validation**:

- Operators can inspect a safe canary observation summary.
- The summary uses existing records first.
- Rollback triggers are explicit and reason-coded.
- No sensitive content is included in observation output.

### Task 4.1: Add Observation Projection From Existing Records

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`
- **Description**: Build a safe observation summary using existing audit
  events, workflow steps, LLM attempts, eval runs, gate decisions, usage, and
  assignment metadata.
- **Dependencies**: Sprint 3.
- **Recommended Initial Staging Thresholds**:
  - minimum assignment-backed canary turns: configurable, default 10
  - required live-provider readiness eval: passed
  - required deterministic eval gate: passed
  - critical unsafe metadata count: 0
  - unsupported shape count: 0
  - selected assignment-backed provider request cap breaches: 0
  - operator-approved observation window: documented in runbook, no fixed
    24-hour minimum in Phase 68
- **Acceptance Criteria**:
  - Projection is owner-scoped and tenant-scoped.
  - Projection filters by assistant surface, environment, rollout scope,
    workflow version, and assignment.
  - Projection includes counts and reason-code summaries only.
  - Projection does not include raw messages, prompt bodies, provider payloads,
    tool payloads, retrieved content, credentials, tokens, or hidden reasoning.
  - Query behavior is bounded and indexed by existing fields where practical.
  - New durable tables are not added unless existing records cannot produce a
    stable safe summary.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`

### Task 4.2: Add Rollback Trigger Evaluator

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/rollback_trigger.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/rollback_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/rollback_trigger_test.exs`
- **Description**: Add explicit trigger evaluation for hold, rollback, or ready
  recommendations. The evaluator should not perform automatic rollback in
  Phase 68.
- **Dependencies**: Task 4.1.
- **Recommended Trigger Codes**:
  - `live_eval_failed`
  - `deterministic_gate_failed`
  - `active_kill_switch`
  - `unsafe_runtime_metadata`
  - `unsupported_workflow_shape`
  - `missing_assignment`
  - `provider_error_threshold_exceeded`
  - `schema_failure_threshold_exceeded`
  - `tool_authorization_failure`
  - `provider_request_cap_exceeded`
  - `public_contract_regression`
- **Acceptance Criteria**:
  - Evaluator returns `ready`, `hold`, or `rollback_recommended`.
  - Evaluator never mutates assignments or config.
  - Trigger output is safe for audit and UI.
  - Rollback target still requires compatible prior known-good eval evidence.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/rollback_trigger_test.exs`

### Task 4.3: Record Safe Observation Audit Events

- **Location**:
  - `lib/agentic_assistant_platform_ve/audit.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/audit_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- **Description**: Add safe audit events for operator observation snapshots and
  rollback-trigger reviews.
- **Dependencies**: Task 4.2.
- **Recommended Audit Actions**:
  - `runtime.agentic_workflow.canary_observation`
  - `runtime.agentic_workflow.rollback_trigger_review`
- **Acceptance Criteria**:
  - Audit metadata contains public IDs, hashes, counts, statuses, reason codes,
    environment, rollout scope, and decision.
  - Audit metadata rejects unsafe content.
  - Observation audit is explicit and not emitted noisily for every static
    runtime request.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/audit_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

## Sprint 5: Minimal Operator Surface

**Goal**: Make canary readiness visible to operators without building a new
dashboard.

**Commit**: `feat: show workflow canary readiness status`

**Demo/Validation**:

- Existing builder pages show live eval evidence and canary readiness when a
  selected version is in scope.
- Operators can see whether the static default is preserved.
- Browser-facing admin changes pass LiveView tests and browser smoke if UI is
  changed.

### Task 5.1: Extend Builder Components With Canary Readiness

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: Extend existing workflow builder panels with a compact
  canary readiness section. Do not create a separate dashboard.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Shows runtime default: `static_default`.
  - Shows canary scope, selected assignment, workflow version, deterministic
    gate status, live-provider eval status, observation sample count, and
    rollback recommendation.
  - Shows safe reason codes for blocked or hold states.
  - Shows no raw prompts, raw messages, provider payloads, tool payloads,
    credentials, tokens, token digests, authorization headers, or hidden
    reasoning.
  - Organization builder does not imply organization live runtime migration.
  - Text fits existing admin layout on desktop and mobile.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`

### Task 5.2: Add Optional Operator Command For Observation Summary

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase68.canary_observe.ex`
  - `lib/agentic_assistant_platform_ve/seeds.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve_phase68_canary_observe_test.exs`
- **Description**: Add a release-callable task that prints the same safe
  observation summary for remote staging validation.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Requires trusted tenant public ID, staging environment, and rollout scope.
  - Prints only safe public IDs, hashes, counts, status, and reason codes.
  - Can optionally write a safe audit observation event.
  - Refuses unsupported owner scopes and production environment in Phase 68.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve_phase68_canary_observe_test.exs`

### Task 5.3: Browser QA For Admin UI Changes

- **Location**:
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - Browser QA artifacts under a temporary or ignored QA output path
- **Description**: Run targeted browser QA only if Sprint 5 changes rendered
  admin UI.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Tenant workflow builder renders canary readiness without overlap.
  - Mobile viewport shows readable readiness and gate panels.
  - No browser console errors from the changed surface.
  - QA output remains compact and excludes private data.
- **Validation**:
  - Existing LiveView tests.
  - Targeted browser smoke using the project browser QA workflow if UI changed.

## Sprint 6: Staging Runbook And End-To-End Readiness Drill

**Goal**: Document and validate the operator path from bootstrap to live eval,
canary enablement, observation, and rollback.

**Commit**: `docs: add phase 68 canary rollout runbook`

**Demo/Validation**:

- Runbook has exact staging commands.
- Operators can run the Phase 68 readiness drill without exposing secrets.
- Immediate rollback path is documented.
- Public widget/API contract stability is verified.

### Task 6.1: Update Staging Runbook

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Add Phase 68 staging canary rollout steps after the Phase 67
  runtime migration runbook.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Runbook starts with Phase 67 bootstrap verification.
  - Runbook runs deterministic eval gate verification.
  - Runbook runs mandatory live-provider readiness eval.
  - Runbook enables canary config for one tenant storefront staging scope.
  - Runbook documents recommended development staging thresholds.
  - Runbook documents operator-approved observation window instead of a fixed
    24-hour requirement.
  - Runbook documents observation summary command.
  - Runbook documents immediate rollback by disabling
    `:agentic_workflow_runtime_adoption`.
  - Runbook documents persisted assignment rollback to prior known-good version.
  - Runbook documents safe audit review.
  - Runbook forbids copying secrets, prompts, raw messages, provider payloads,
    tool payloads, token digests, authorization headers, screenshots with
    private data, or hidden reasoning.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 6.2: Add Staging Readiness Checklist

- **Location**:
  - `docs/agentic-workflow-production-rollout-canary-contract.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a checklist that operators must complete before marking
  assignment-backed execution production-ready for the current storefront
  workflow.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Checklist includes deterministic eval pass.
  - Checklist includes live-provider eval pass.
  - Checklist includes canary observation threshold.
  - Checklist includes no critical public contract regression.
  - Checklist includes no unsafe metadata findings.
  - Checklist includes rollback command tested or rehearsed.
  - Checklist includes kill-switch status.
  - Checklist includes public widget smoke or API smoke.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 6.3: Execute Local Verification Matrix

- **Location**:
  - Tests touched by Sprints 2 through 5
  - `docs/archive/phase-68-agentic-workflow-production-rollout-canary-plan.md`
- **Description**: Run the focused tests first, then project precommit.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Focused eval tests pass.
  - Focused runtime adoption/canary tests pass.
  - Focused chat facade tests pass.
  - Focused admin LiveView tests pass if UI changed.
  - `mix precommit` passes.
  - Live-provider staging eval is run only when staging provider credentials
    and tenant setup are intentionally available.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - `mix precommit`

## Sprint 7: Phase Closeout And Next-Phase Handoff

**Goal**: Close Phase 68 with clear evidence, remaining risks, and a concrete
handoff for the later default runtime migration phase.

**Commit**: `docs: close phase 68 workflow rollout plan`

**Demo/Validation**:

- Phase 68 plan has completion notes after implementation.
- Roadmap status is updated.
- Next phase handoff is explicit.
- Final validation status is recorded.

### Task 7.1: Add Completion Notes

- **Location**:
  - `docs/archive/phase-68-agentic-workflow-production-rollout-canary-plan.md`
- **Description**: After implementation, update this plan with completion
  notes, commits, validation status, browser QA status, live-provider evidence
  status, and residual risks.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Completion notes list implementation commits.
  - Completion notes describe live-provider readiness evidence without
    sensitive payloads.
  - Completion notes describe canary observation outcome.
  - Completion notes state whether broad default migration remains deferred.
  - Completion notes state whether browser QA was run, not applicable, or
    blocked.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 7.2: Update Roadmap Status And Handoff

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Update the roadmap after Phase 68 implementation with
  completed outputs and a handoff to the next phase.
- **Dependencies**: Task 7.1.
- **Recommended Next Handoff**:
  - tenant storefront assignment-backed default migration after Phase 68
    evidence is accepted
  - organization catalog live runtime migration remains separate
  - production environment enablement requires a production deployment plan
  - prompt editing, approvals, and side-effecting tools remain deferred
- **Acceptance Criteria**:
  - Roadmap accurately states what Phase 68 completed.
  - Roadmap does not imply that assignment-backed execution is globally
    default unless a later phase actually makes it so.
  - Roadmap identifies remaining deferred work.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 7.3: Final Review Gate

- **Location**:
  - Relevant changed code and docs
- **Description**: Perform a security and rollout review before handoff.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Runtime adoption remains trusted server-side.
  - Static default is preserved for unselected traffic.
  - Assignment-backed canary traffic fails closed.
  - Live-provider evidence is mandatory for canary readiness.
  - Observation and rollback outputs are safe and bounded.
  - No forbidden data classes appear in logs, audits, eval reports, LiveView
    assigns, rendered HTML, JSON responses, runbooks, or test fixtures.
  - Public widget/API contracts remain stable.
  - Rollback path is documented and rehearsable.
- **Validation**:
  - `mix precommit`
  - Targeted browser QA if rendered admin UI changed.
  - Manual diff review for security-sensitive metadata.

## Completion Notes

Phase 68 completed on 2026-07-03 as a staging production-readiness canary
implementation. It keeps the static `planned_tool_answer` runtime as the broad
default and validates assignment-backed execution only through trusted
server-side canary selection for tenant storefront staging scopes.

Implementation commits:

- `79f3d3e` - `docs: add phase 68 workflow rollout plan`
- `a056e3a` - `docs: define phase 68 workflow rollout contract`
- `1d35332` - `feat: add live provider workflow eval evidence`
- `abe6977` - `feat: add workflow runtime canary policy`
- `301d4c2` - `feat: add workflow rollout observation evidence`
- `8549279` - `feat: show workflow canary readiness status`
- `1b88900` - `refactor: extract workflow canary observations`
- `e6eca29` - `docs: add phase 68 canary rollout runbook`

Completed outputs:

- Phase 68 rollout contract at
  `docs/agentic-workflow-production-rollout-canary-contract.md`.
- Mandatory live-provider readiness eval suite and operator command:
  `mix agentic_assistant_platform_ve.phase68.live_eval`.
- Trusted canary policy using server-side runtime scope, environment, rollout
  scope, allowlist, cohort, or deterministic percentage selection.
- Fail-closed assignment-backed live resolver requiring compatible active
  assignment, valid version, deterministic gate, live-provider eval evidence,
  supported shape, and clear kill switch.
- Safe observation projection and rollback-trigger recommendation from existing
  assignment, eval, audit, workflow-step, and LLM-attempt evidence.
- Compact tenant workflow builder canary readiness panel.
- Safe observation command:
  `mix agentic_assistant_platform_ve.phase68.canary_observe`.
- Phase 68 desktop and phone browser QA harness under `.qa/web`.
- Staging runbook drill and readiness checklist in
  `docs/deployment/staging-runbook.md`.

Validation status:

- Focused Sprint 5 tests passed: 57 tests, 0 failures.
- Phase 68 browser smoke passed: 2 Playwright checks, desktop Chromium and
  phone viewport.
- Focused Sprint 6 matrix passed: 185 tests, 0 failures.
- Extraction regression tests passed: 32 tests, 0 failures.
- `mix quality.size` passed with 0 failures after extracting canary
  observations from `AgenticWorkflows`.
- `mix precommit` passed: 1439 tests, 0 failures.
- `mix format --check-formatted`, `git diff --check`, and cached diff checks
  passed during sprint commits.

Live-provider readiness evidence status:

- The live-provider eval path, safe report projection, seed helper, and Mix
  task are implemented and covered with deterministic local tests and safe
  fixtures.
- Real live LLM staging attempts remain mandatory before an operator can mark a
  staging canary `assignment_ready`.
- This local implementation batch did not run provider-backed staging evals
  because staging provider credentials and tenant setup must be intentionally
  supplied by the operator.
- Runbook evidence must record only public IDs, hashes, statuses, counts,
  bounded reason codes, and safe cost/token estimates when available.

Canary observation outcome:

- Local tests prove `assignment_observed` and `ready` outcomes when safe sample
  thresholds are met.
- Local admin/browser smoke intentionally showed a pre-threshold canary
  observation state (`hold` with `insufficient_canary_sample`) without exposing
  raw prompts, raw messages, provider payloads, tool payloads, token material,
  authorization headers, or hidden reasoning.
- Staging readiness remains pending until an operator runs the Phase 68 drill,
  captures real live-provider eval evidence, observes the configured minimum
  canary sample, and records a safe observation summary.

Deferred by design:

- Broad assignment-backed default migration remains deferred to a later phase.
- Production environment enablement remains unsupported until a production
  deployment plan exists.
- Organization catalog live runtime migration remains separate.
- Prompt-body editing, approval-decision persistence, side-effecting tools,
  cart, checkout, order mutation, product mutation, support handoff, admin CRUD,
  email, destructive actions, and money movement remain out of scope.

Residual risks:

- Staging live-provider validation still needs to be run by an operator with
  intentional provider credentials and tenant setup.
- Percentage/cohort canaries are implemented as deterministic policy options,
  but Phase 68 should use one trusted allowlisted staging tenant first.
- Observation is projected from existing records; if future rollout analysis
  needs immutable long-window aggregates, a later phase may need dedicated
  rollout evidence tables.
- Production readiness evidence from staging should not be reused as a
  production deployment plan.

## Testing Strategy

- Start with focused ExUnit tests for each changed module.
- Use Mox/fake provider boundaries for unit coverage of live-provider eval
  runner behavior.
- Keep real live LLM staging validation explicit, bounded, and opt-in.
- Run existing deterministic eval and runtime parity tests to prove no
  regression.
- Run chat facade tests to verify static default, selected canary, and
  fail-closed behavior.
- Run admin LiveView tests and targeted browser QA only if UI changes.
- Finish implementation with `mix precommit`.

Recommended focused commands:

```bash
mix test test/agentic_assistant_platform_ve/agentic_workflows/evals
mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime
mix test test/agentic_assistant_platform_ve/chat_response_test.exs
mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs
mix precommit
```

## Potential Risks And Gotchas

- **Default flip ambiguity**: Activation assignment and live runtime adoption
  are different concepts. A tenant can have an active persisted assignment
  while static runtime remains the broad default. Keep that distinction visible
  in docs, policy, tests, and UI.
- **Live eval data leakage**: Live-provider evals can accidentally persist raw
  private content. Store only safe public IDs, hashes, counts, bounded statuses,
  selected reason codes, token/cost estimates, and model route metadata.
- **Browser-controlled canary selection**: Widget data and browser params must
  never affect runtime adoption. Use trusted runtime scope and server config
  only.
- **Random per-request canary instability**: Percentage rollout must be
  deterministic by trusted tenant, assistant, or server-owned cohort key.
- **Observation sample too small**: Development staging should use an
  operator-approved shorter window, but still require a minimum sample count.
  Start with a configurable default such as 10 assignment-backed canary turns
  and raise it before any real production app exists.
- **Audit noise**: Do not emit per-turn observation audits for static default
  traffic. Emit selected/blocked adoption audits only where already intended,
  and explicit observation audit events only when an operator requests review.
- **Production naming confusion**: Phase 68 is production-readiness work, but
  the app has no production environment yet. Keep `environment: "staging"` as
  the supported live target in Phase 68.
- **Automatic rollback risk**: Fully automatic rollback can create surprising
  operator behavior. Phase 68 should recommend rollback and provide trigger
  evidence, while immediate rollback remains config disable or kill switch.
- **UI scope creep**: Existing builder pages are sufficient for most operator
  needs. Add only compact readiness/status projections if necessary.
- **New table temptation**: Existing eval, assignment, audit, attempt, step, and
  usage records should be tried first. Add rollout tables only if immutable
  observation evidence cannot be represented safely or queried efficiently.

## Rollback Plan

- Disable runtime adoption config:

```elixir
Application.delete_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption)

Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: false
)
```

- Set or preserve the activation kill switch for the affected tenant,
  assistant surface, environment, and rollout scope.
- Reassign the staging storefront assignment to a prior compatible known-good
  workflow version only when compatible passing eval evidence exists.
- Revert Phase 68 code if needed, after checking migration compatibility. The
  preferred Phase 68 plan avoids schema changes unless implementation proves
  they are required.
- Keep immutable workflow versions, eval runs, gate decisions, assignments, and
  audit events for incident review. Do not delete historical rows as rollback.

## Phase 69 Handoff Candidate

If Phase 68 completes successfully, the next phase should consider one of:

- tenant storefront assignment-backed default migration for staging, using
  Phase 68 evidence and rollback discipline
- production environment enablement only after a production deployment plan
  exists
- organization catalog live runtime migration as a separate scoped phase

Phase 69 should not mix organization migration, prompt editing, approvals,
side-effecting tools, and tenant default migration in one phase.
