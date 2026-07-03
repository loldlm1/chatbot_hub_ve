# Plan: Phase 69 Agentic Workflow Staging Default Runtime Migration

**Generated**: 2026-07-03
**Estimated Complexity**: High

## Overview

Phase 69 migrates tenant storefront `planned_tool_answer` traffic in staging
from static `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` default
execution to assignment-backed workflow execution by default.

The phase uses the Phase 68 canary result as prerequisite evidence, but creates
a distinct default rollout scope: `assignment_default`. This avoids confusing
historical canary evidence with default-runtime acceptance. The first target is
the currently approved staging tenant. After that tenant passes the default
evidence gate, the implementation should provide an operator-safe way to
provision the same app-managed default workflow for future approved tenants.

Phase 69 also plans the static runtime cleanup requested for project context
health. That cleanup must be ordered after the default runtime is proven and
after the shared planned-tool-answer engine is extracted or renamed so
assignment-backed execution no longer depends on the deprecated static wrapper.

Execution must complete and validate one sprint before moving to the next.
Every sprint must end with a sprint-specific commit after validation.

## Clarified Decisions

- Use `assignment_default` as the Phase 69 staging default rollout scope.
- Start with one approved tenant storefront staging scope.
- Support future approved tenants through an explicit default provisioning path
  that can be changed, disabled, or removed.
- Assignment-selected default traffic fails closed when assignment, evidence,
  shape validation, kill switch, live eval, metadata safety, or runtime config
  checks fail.
- Keep production environment enablement out of scope.
- Keep organization catalog live migration out of scope.
- Keep prompt editing, approval persistence, side-effecting tools, cart,
  checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement out of scope.
- Require real staging LLM attempts and real widget/API smoke before and after
  the default flip.
- Retire deprecated static `PlannedWorkflow` only after assignment-backed
  default execution is accepted and the shared engine no longer depends on the
  static wrapper.

## Prerequisites

- Phase 68 is complete and accepted for the approved staging tenant.
- Phase 68 canary evidence is safe and operator-reviewed:
  - deterministic gate passed
  - live-provider readiness eval passed
  - canary observation threshold met
  - rollback recommendation is `ready`
  - activation kill switch is clear
  - public widget/API smoke passed
  - safe audit review passed
- Staging provider credentials are intentionally available for live eval and
  widget smoke windows.
- The existing app-managed `planned_tool_answer` workflow template remains the
  only live-supported workflow shape.
- Default config is disabled unless explicitly enabled through trusted
  server-side runtime config.
- Raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs, and
  hidden reasoning are forbidden in docs, logs, audit metadata, test fixtures,
  LiveView assigns, rendered HTML, JSON responses, runbooks, screenshots, and
  command output.

## Why Phase 69 Is Next

The roadmap Phase 68 handoff states that Phase 69 should plan tenant storefront
assignment-backed default migration for staging only after Phase 68 evidence is
accepted. It also requires a separate production deployment plan before any
production environment is enabled and keeps organization catalog migration,
prompt editing, approval persistence, side-effecting tools, and commerce
mutations deferred.

Phase 68 established canary routing and readiness evidence, but explicitly did
not make assignment-backed execution the broad default. Phase 69 closes that
gap for staging tenant storefront traffic.

## Sprint 1: Phase 69 Contract And Default Vocabulary

**Goal**: Define the Phase 69 contract, vocabulary, acceptance gates, and
forbidden scope before runtime code changes.

**Commit**: `docs: add phase 69 staging default workflow contract`

**Demo/Validation**:

- Contract explains how `assignment_default` differs from
  `assignment_canary`.
- Contract states that staging is the source of truth before future production.
- Contract documents change/remove behavior for default assignments.
- Contract forbids static runtime deletion until assignment-backed default
  evidence is accepted and the shared engine is extracted.

### Task 1.1: Add Phase 69 Contract

- **Location**:
  - `docs/agentic-workflow-staging-default-runtime-migration-contract.md`
- **Description**: Add the Phase 69 contract covering staging default runtime
  semantics, `assignment_default`, default provisioning, readiness seal,
  revocation, static-runtime retirement gates, rollback paths, and forbidden
  data classes.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract says Phase 69 is tenant storefront and staging only.
  - Contract says production enablement requires a later production deployment
    plan.
  - Contract defines `assignment_default`, `default_ready`,
    `default_enabled`, `default_blocked`, `default_revoked`, and
    `static_retired`.
  - Contract states that model output, browser params, widget attributes,
    localStorage, sessionStorage, postMessage payloads, and user-supplied
    workflow IDs must not authorize runtime adoption.
  - Contract documents that future approved tenants can receive the default
    workflow through a trusted server-side provisioner, not by browser or model
    input.
- **Validation**:
  - Proofread changed doc.
  - `mix format --check-formatted`
  - `git diff --check`

### Task 1.2: Record Phase 69 Scope In The Roadmap

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Add a Phase 69 entry as planned/in-progress once
  implementation starts. Do not mark it complete until closeout.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Roadmap links to this plan and the Phase 69 contract.
  - Roadmap states that Phase 69 starts with the approved staging tenant.
  - Roadmap does not imply production readiness or organization catalog
    migration.
- **Validation**:
  - Proofread changed roadmap.
  - `git diff --check`

### Task 1.3: Define Default Evidence Reuse Rules

- **Location**:
  - `docs/agentic-workflow-staging-default-runtime-migration-contract.md`
- **Description**: Document which Phase 68 evidence may be used as
  prerequisite evidence and which Phase 69 evidence must be regenerated for
  `assignment_default`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Phase 68 `assignment_canary` evidence is prerequisite context only.
  - Phase 69 requires compatible deterministic gate evidence for
    `assignment_default`.
  - Phase 69 requires live-provider readiness evidence for
    `assignment_default`.
  - Phase 69 requires post-flip default observation and widget/API smoke.
- **Validation**:
  - Proofread changed doc.
  - `git diff --check`

## Sprint 2: Default Assignment Provisioning And Revocation Model

**Goal**: Make the app-managed `planned_tool_answer` default provisionable,
changeable, and removable for approved tenant storefront scopes.

**Commit**: `feat: add staging default workflow assignment provisioning`

**Demo/Validation**:

- An operator can ensure the approved staging tenant has an
  `assignment_default` active assignment.
- The same mechanism can later be called from tenant onboarding for new
  approved tenants.
- The default assignment can be replaced or disabled without deleting immutable
  workflow versions.

### Task 2.1: Extend Bootstrap For `assignment_default`

- **Location**:
  - `lib/agentic_assistant_platform_ve/seeds.ex`
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap.ex`
  - `test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap_test.exs`
- **Description**: Reuse the existing Phase 67 bootstrap path for
  `--rollout-scope assignment_default`, ensuring workflow, version,
  deterministic eval, gate decision, and active assignment are created or
  verified safely.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Verify-only reports missing default pieces without creating them.
  - Activate creates an active tenant storefront assignment for
    `staging.assignment_default`.
  - Output contains only public IDs, hashes, status values, counts, and bounded
    reason codes.
  - The task refuses production environment usage.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap_test.exs`

### Task 2.2: Add Default Provisioning Facade

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/default_storefront_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/default_storefront_workflow_test.exs`
- **Description**: Add a context-facing facade that ensures the app-managed
  tenant storefront default for one trusted tenant scope. This should be
  callable by operator tasks now and by future tenant onboarding later.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Function accepts only trusted tenant/runtime scope structs, not raw browser
    params.
  - Function creates or verifies only `planned_tool_answer`,
    `storefront`, `staging`, `assignment_default`.
  - Function returns safe summary fields only.
  - Function does not run automatically during app startup.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/default_storefront_workflow_test.exs`

### Task 2.3: Add Assignment Disable/Revocation API

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/assignment.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- **Description**: Add an owner-scoped API to disable the current active
  assignment for an owner/surface/environment/rollout scope. Use existing
  `status: "disabled"` and `deactivated_at` fields; preserve assignment
  history.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Disabling requires a verified runtime scope and matching owner.
  - Disabling records safe metadata and timestamp.
  - Disabled assignments are not resolved as active.
  - Cross-tenant disable attempts fail closed.
  - Immutable workflow versions are not deleted.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

### Task 2.4: Add Operator Task For Default Provision/Disable

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_workflow.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase69.default_workflow_test.exs`
- **Description**: Add a safe operator task for verifying, provisioning,
  activating, and disabling `assignment_default` for a tenant storefront
  staging scope.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Supports `--tenant-public-id`, `--verify-only`, `--activate`, and
    `--disable`.
  - Defaults to `environment staging` and `rollout-scope assignment_default`.
  - Refuses production.
  - Does not print tokens, credentials, raw prompts, raw messages, provider
    payloads, tool payloads, or hidden reasoning.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase69.default_workflow_test.exs`

## Sprint 3: Runtime Config And Default Selection Policy

**Goal**: Add trusted server-side runtime config for default assignment-backed
execution while keeping default disabled until explicitly enabled.

**Commit**: `feat: add staging default workflow runtime policy`

**Demo/Validation**:

- Runtime config can select `assignment_default` for approved tenant
  storefront staging traffic.
- Unapproved or unassigned traffic remains static before static retirement.
- Selected default traffic fails closed when evidence or assignment checks fail.

### Task 3.1: Add Runtime Config Parsing

- **Location**:
  - `config/runtime.exs`
  - `config/config.exs`
  - `.env.example` if present
  - `docs/agentic-workflow-staging-default-runtime-migration-contract.md`
- **Description**: Add environment-backed config for Phase 69 default
  adoption, with disabled defaults and staging-only values.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Config defaults to disabled.
  - Config supports `mode: "default"`, `environment: "staging"`,
    `rollout_scope: "assignment_default"`, `tenant_public_ids`,
    `assistant_public_ids`, and `min_live_eval_required: true`.
  - Invalid production config fails closed or is ignored with safe bounded
    reason codes.
  - No secrets are read or logged.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`
  - `mix compile --warnings-as-errors`

### Task 3.2: Generalize Canary Policy Into Runtime Selection Policy

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy_test.exs`
- **Description**: Refactor the Phase 68 canary selection policy into a
  general runtime selection policy that supports both `canary` and `default`
  modes without trusting browser or model input.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Existing canary tests continue to pass.
  - Default mode selects only trusted server-side tenant or assistant scopes.
  - Default mode requires `workflow_contract: "planned_tool_answer"`,
    tenant owner scope, `surface: "storefront"`, `environment: "staging"`,
    and `rollout_scope: "assignment_default"`.
  - Metadata records `default_strategy` or an equivalent safe mode marker
    without exposing private data.
  - Unsupported strategies and unsupported scopes fail closed.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_policy_test.exs`

### Task 3.3: Enforce Default Evidence In Live Assignment Resolver

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
- **Description**: Ensure selected default assignment-backed traffic requires
  compatible deterministic gate evidence, compatible live-provider readiness
  eval evidence, valid active assignment, supported shape, clear kill switch,
  and safe metadata before any provider call.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Missing default assignment returns fail-closed metadata.
  - Stale canary evidence cannot satisfy `assignment_default`.
  - Wrong rollout scope, wrong hashes, failed live eval, missing live eval,
    active kill switch, invalid version, and unsupported shape block execution.
  - Safe metadata includes public IDs, hashes, environment, rollout scope,
    adoption decision, default mode marker, and bounded reason codes only.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`

### Task 3.4: Preserve Static Behavior For Non-Target Traffic Before Retirement

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`
- **Description**: Before static runtime retirement, keep unselected,
  unapproved, unmigrated, and disabled-default traffic on the existing static
  runtime. Selected Phase 69 default traffic must fail closed.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Approved default tenant traffic resolves assignment-backed.
  - Unapproved tenant traffic stays static before Sprint 6.
  - Selected default traffic with bad evidence fails closed before provider
    calls.
  - No request param, widget attribute, storage, postMessage, or model output
    affects default selection.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`

## Sprint 4: Default Readiness Seal, Observation, And Minimal Admin UI

**Goal**: Give operators a safe readiness record and a compact UI/command
surface for default migration decisions.

**Commit**: `feat: add workflow default readiness evidence`

**Demo/Validation**:

- Operator can verify default readiness for the approved tenant.
- Readiness output includes only safe public IDs, hashes, status values,
  counts, and bounded reason codes.
- Existing tenant builder page shows default readiness without sensitive data.

### Task 4.1: Add Default Readiness Seal

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/default_readiness.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/default_readiness_test.exs`
- **Description**: Add a readiness service that verifies all Phase 69
  prerequisites and records a safe audit event or assignment metadata seal for
  `default_ready`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Seal requires compatible deterministic gate evidence.
  - Seal requires compatible live-provider readiness eval evidence.
  - Seal requires active `assignment_default` assignment.
  - Seal requires clear kill switch and supported compiled shape.
  - Seal records safe metadata only.
  - Seal is invalidated by workflow version/hash changes.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/default_readiness_test.exs`

### Task 4.2: Add Default Observation Summary

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/canary_observations.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`
- **Description**: Extend safe observation projection to support
  `assignment_default` after the default flip while preserving Phase 68 canary
  behavior.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Default observation counts only assignment-backed records for
    `staging.assignment_default`.
  - Summary includes default turn count, failure counts, provider cap breaches,
    unsupported shape findings, unsafe metadata findings, and rollback
    recommendation.
  - Existing canary observation tests still pass.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/observation_projection_test.exs`

### Task 4.3: Add Phase 69 Operator Readiness Task

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_ready.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase69.default_ready_test.exs`
- **Description**: Add a task to verify or record the Phase 69 default
  readiness seal for one approved tenant.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Supports verify-only by default.
  - Supports `--seal` to record the readiness seal after checks pass.
  - Defaults to `staging.assignment_default`.
  - Refuses production.
  - Prints safe output only.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase69.default_ready_test.exs`

### Task 4.4: Extend Tenant Builder Readiness Panel

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: Add a compact default readiness view next to or below the
  existing canary readiness panel. Keep it factual and operational; do not add
  marketing-style UI.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Panel shows default scope, assignment status, deterministic gate, live eval,
    readiness seal, observation status, rollback recommendation, and public IDs.
  - Panel does not render secrets, raw prompts, raw messages, provider payloads,
    tool payloads, token digests, or hidden reasoning.
  - Existing canary readiness panel remains intact.
  - UI copy clearly distinguishes canary evidence from default evidence.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`

## Sprint 5: Staging Default Flip, Live Widget Smoke, And Runbook

**Goal**: Define and validate the operational path for flipping the approved
staging tenant to assignment-backed default execution.

**Commit**: `docs: add phase 69 staging default runbook`

**Demo/Validation**:

- Operator can run a pre-flip static or canary widget smoke.
- Operator can enable default runtime config for `assignment_default`.
- Operator can run post-flip real widget LLM smoke and verify assignment
  metadata.
- Operator can disable default runtime adoption immediately.

### Task 5.1: Add Runtime Default Enablement Runbook

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Add Phase 69 staging default migration steps:
  bootstrap/verify `assignment_default`, run live eval, seal readiness, perform
  pre-flip smoke, enable config, perform post-flip smoke, observe default
  traffic, review safe audit metadata, disable or rollback if needed.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Runbook uses `assignment_default`.
  - Runbook includes release commands for staging.
  - Runbook documents immediate disable via runtime config.
  - Runbook documents assignment revocation and assignment rollback.
  - Runbook tells operators not to paste tokens, credentials, raw messages,
    raw prompts, provider payloads, tool payloads, or private screenshots.
- **Validation**:
  - Proofread changed doc.
  - `git diff --check`

### Task 5.2: Add Default Runtime Smoke Checklist

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `.qa/web/tests/staging-widget.spec.mjs` if smoke behavior needs a new
    assertion
- **Description**: Require a real widget LLM attempt before the flip and a
  real widget LLM attempt after the flip, with safe verification that post-flip
  attempts have assignment-backed runtime metadata.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Pre-flip smoke confirms current public widget/API contract.
  - Post-flip smoke confirms public widget/API contract remains stable.
  - Post-flip audit/attempt/workflow-step metadata includes
    `workflow_runtime_source: "assignment"` and
    `rollout_scope: "assignment_default"`.
  - Smoke output does not expose raw private payloads.
- **Validation**:
  - `npm --prefix .qa/web exec playwright test tests/staging-widget.spec.mjs --project=chromium --reporter=dot`
  - If staging is unavailable, document the exact blocked command and reason.

### Task 5.3: Add Default Observation Command

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase69.default_observe.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase69.default_observe_test.exs`
  - `lib/agentic_assistant_platform_ve/seeds.ex`
- **Description**: Add an operator command that prints safe post-flip default
  observation and rollback recommendation for `assignment_default`.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Defaults to `staging.assignment_default`.
  - Refuses production.
  - Supports configurable minimum default turn count.
  - Can optionally record a safe audit event.
  - Prints public IDs, hashes, statuses, counts, and bounded trigger codes only.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase69.default_observe_test.exs`

### Task 5.4: Validate Default Flip Locally

- **Location**:
  - `test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
- **Description**: Add integration coverage for default-enabled tenant
  storefront traffic using assignment-backed execution by default.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Default-enabled approved tenant resolves assignment-backed execution.
  - Default-disabled tenant remains static before Sprint 6.
  - Disabled/revoked assignment blocks selected default traffic.
  - Missing readiness seal or stale live eval blocks selected default traffic.
  - Provider calls are not made after fail-closed preflight failures.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`

## Sprint 6: Static PlannedWorkflow Retirement

**Goal**: Remove the deprecated static `PlannedWorkflow` wrapper and relative
includes only after assignment-backed default execution is accepted.

**Commit**: `refactor: retire static planned workflow runtime`

**Demo/Validation**:

- Assignment-backed default execution remains functional without
  `Chat.Runtime.PlannedWorkflow` as a static runtime path.
- Shared planned-tool-answer engine code remains available under a non-static
  name.
- No code path falls back to static planned workflow after default selection.

### Task 6.1: Gate Static Retirement On Accepted Default Evidence

- **Location**:
  - `docs/agentic-workflow-staging-default-runtime-migration-contract.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add an explicit stop condition: do not delete static runtime
  code unless Phase 69 default readiness, post-flip live widget smoke, default
  observation, safe audit review, and rollback rehearsal have passed.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Static deletion is blocked if any default evidence is missing or failed.
  - The rollback path after static deletion is assignment disable/revocation,
    assignment rollback to known-good, or runtime config disable with bounded
    service-unavailable behavior; it is no longer static fallback.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 6.2: Extract Or Rename The Shared Engine

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
  - `test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`
- **Description**: Move the reusable planner/tool/final-answer coordinator out
  of the deprecated static runtime wrapper into a clearly named shared module,
  such as `Chat.Runtime.PlannedToolAnswerEngine`.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `AssignmentBackedPlannedWorkflow` delegates to the new shared engine, not
    the deprecated static `PlannedWorkflow` module.
  - Existing behavior tests are preserved or moved with the engine.
  - Module docs explain that the engine is execution logic, not a runtime
    adoption source.
  - No public widget/API contract changes.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`

### Task 6.3: Remove Static Runtime Selection

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`
- **Description**: Remove the static `PlannedWorkflow.run/1` runtime selection
  branch after the shared engine extraction. For tenant storefront planned
  workflow traffic, runtime adoption must either resolve assignment-backed
  execution or fail closed when selected/required.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Static `PlannedWorkflow` module is deleted or reduced to a temporary
    compatibility alias only if needed for one commit.
  - `Chat` no longer aliases or calls static `PlannedWorkflow`.
  - Default-disabled behavior after static retirement is explicitly defined in
    the contract and tests.
  - Failures remain public-safe and bounded.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/assignment_backed_runtime_integration_test.exs`

### Task 6.4: Remove Relative Static Includes And Tests

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/`
  - `test/agentic_assistant_platform_ve/chat/runtime/`
  - `docs/`
- **Description**: Remove or rename remaining static-runtime-only references,
  tests, docs, and comments after the new engine and default runtime tests pass.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - `rg "PlannedWorkflow"` returns only historical docs or intentionally
    retained migration notes.
  - Test module names match the new engine/runtime names.
  - Docs no longer describe static runtime as current default after Phase 69
    closeout.
- **Validation**:
  - `rg "PlannedWorkflow" lib test docs`
  - `mix test test/agentic_assistant_platform_ve/chat`

## Sprint 7: Closeout, Roadmap, And Next Handoff

**Goal**: Close Phase 69 with clear evidence, updated docs, and a constrained
handoff for future production and organization-catalog phases.

**Commit**: `docs: close phase 69 default workflow migration`

**Demo/Validation**:

- Roadmap lists Phase 69 completed outputs.
- Staging runbook reflects the new default and rollback path.
- Remaining deferred work is explicit.
- Final `mix precommit` passes.

### Task 7.1: Add Completion Notes

- **Location**:
  - `docs/archive/phase-69-agentic-workflow-staging-default-runtime-migration-plan.md`
- **Description**: Add completion notes after implementation, including
  commits, validation, browser QA, staging live eval/smoke status, static
  retirement decision, and residual risks.
- **Dependencies**: Sprint 6 or a documented stop before Sprint 6 if default
  evidence is not accepted.
- **Acceptance Criteria**:
  - Completion notes list implementation commits.
  - Completion notes state whether static runtime was retired or intentionally
    retained.
  - Completion notes include safe IDs/hashes/statuses only.
  - Completion notes list skipped checks and why.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 7.2: Update Roadmap Status

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Update Phase 69 roadmap status and add the next-phase
  handoff.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Roadmap states that staging tenant storefront default migration is complete
    only if evidence passed.
  - Roadmap states whether static `PlannedWorkflow` was retired.
  - Roadmap keeps production deployment, organization catalog runtime
    migration, prompt editing, approval persistence, and side-effecting tools
    deferred.
- **Validation**:
  - Proofread changed roadmap.
  - `git diff --check`

### Task 7.3: Final Review Gate

- **Location**:
  - All changed code and docs
- **Description**: Perform a final review gate before handoff.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Runtime adoption remains trusted server-side.
  - Tenant scoping is enforced inside contexts and runtime loaders.
  - Selected default traffic fails closed.
  - Future approved tenant default provisioning is explicit, changeable, and
    removable.
  - Live-provider evidence remains mandatory for default readiness.
  - Public widget/API contracts remain stable.
  - No forbidden data classes appear in code, docs, fixtures, logs, audit
    metadata, LiveView assigns, rendered HTML, JSON responses, screenshots, or
    task output.
  - Static runtime is either retired after gates pass or explicitly retained
    with a Phase 70 cleanup handoff.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
  - `mix test test/agentic_assistant_platform_ve/chat`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - `mix precommit`
  - Targeted browser QA for the tenant builder readiness panel if UI changed.

## Testing Strategy

- Run focused tests after each sprint before broad checks.
- Use runtime policy tests for trusted server-side selection, default mode,
  fail-closed behavior, wrong scope, wrong environment, wrong rollout, and
  unsupported workflow shape.
- Use assignment/context tests for provision, replace, disable, rollback,
  tenant ownership, and cross-tenant failures.
- Use seed and Mix task tests for safe operator output and production refusal.
- Use chat integration tests for default-enabled assignment-backed execution,
  stale evidence failures, missing assignment failures, and no provider calls
  after preflight failure.
- Use LiveView tests for the minimal default readiness panel.
- Use real staging widget smoke before and after default enablement when
  staging credentials and Rails storefront fixture are intentionally available.
- Run `mix precommit` before closeout.

## Potential Risks And Gotchas

- Static runtime deletion can break assignment-backed execution because the
  current assignment-backed adapter delegates to `PlannedWorkflow.run/1`.
  Mitigation: extract or rename the shared engine before deleting the static
  runtime wrapper.
- Reusing canary evidence for default scope can create false confidence.
  Mitigation: treat Phase 68 canary evidence as prerequisite context only and
  require compatible `assignment_default` gate/live-eval/readiness evidence.
- Making the default apply to all tenants too early can break unapproved or
  unconfigured tenants. Mitigation: provision defaults only for trusted
  approved tenant scopes and require active assignment plus readiness evidence.
- Disabling runtime config after static retirement will no longer mean “fall
  back to static.” Mitigation: document the new behavior before Sprint 6 and
  rehearse assignment rollback/revocation.
- Future tenant onboarding may accidentally auto-provision before catalog or
  widget setup is ready. Mitigation: default provisioner must require an active
  tenant/runtime scope and operator/onboarding call, not app startup.
- Live widget smoke may spend real provider attempts. Mitigation: keep smoke
  bounded, operator-approved, and free of raw private payload output.
- UI readiness panels can leak sensitive metadata if raw summaries are rendered.
  Mitigation: project through safe metadata only and assert forbidden strings
  are absent in LiveView tests.

## Rollback Plan

- Before Sprint 6 static retirement:
  - Disable `:agentic_workflow_runtime_adoption`.
  - Remove tenant or assistant from default runtime config.
  - Disable the `assignment_default` assignment through the Phase 69 task.
  - Set activation kill switch for the tenant storefront default scope.
  - Roll back assignment to a prior compatible known-good workflow version only
    when compatible passing eval evidence exists.
- After Sprint 6 static retirement:
  - Disable default runtime config to stop assignment-backed execution for the
    affected scope with bounded public failure behavior.
  - Disable or replace the `assignment_default` assignment.
  - Use assignment rollback to a prior compatible known-good workflow version
    with passing eval evidence.
  - Revert the static-retirement commit only if the shared engine extraction or
    default runtime path has a code regression that cannot be fixed forward
    safely.

## Deferred Work

- Production deployment and production default enablement.
- Organization catalog live runtime migration.
- Prompt-body editing.
- Approval decision persistence.
- Side-effecting tools.
- Cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement.
- Arbitrary live graph topology execution beyond the supported
  `planned_tool_answer` template.

## Completion Notes

**Date**: 2026-07-03

Phase 69 local implementation is closed through the staging default runtime
runbook and static-retirement stop gate. Staging default acceptance is not
complete because the required post-flip live widget evidence was not accepted
in this execution window. Static `PlannedWorkflow` runtime code remains
intentionally retained.

Implementation commits:

- `fbbaf11` - `docs: add phase 69 staging default runtime plan`
- `3854007` - `docs: add phase 69 staging default contract`
- `c86860f` - `feat: add staging default workflow assignment provisioning`
- `1f91bc9` - `feat: add staging default workflow runtime policy`
- `9351f0b` - `feat: add workflow default readiness evidence`
- `4debbd8` - `docs: add phase 69 staging default runbook`
- `1ddf5a8` - `docs: document phase 69 static retirement gate`

Completed local outputs:

- Phase 69 contract and roadmap entry.
- Trusted `assignment_default` provisioning, activation, disable, and
  revocation path for tenant storefront staging scopes.
- Trusted server-side default adoption config for
  `staging.assignment_default`, with production out of scope.
- Default resolver checks for active assignment, deterministic gate,
  live-provider readiness eval, clear kill switch, supported shape, safe
  metadata, and default readiness seal.
- Default readiness summary and audit-backed readiness seal.
- Default observation summary, optional safe audit event, and operator Mix
  task.
- Minimal admin default-readiness panel with safe metadata only.
- Staging runbook for pre-flip checks, runtime config flip, post-flip smoke,
  observation, audit review, rollback, and static-retirement stop gate.

Validation completed locally:

- Focused Sprint 4 default readiness, observation projection, default-ready
  task, and admin LiveView tests passed.
- Focused Sprint 5 default observation, resolver, default readiness, default
  ready task, chat integration, and chat response tests passed.
- `mix compile --warnings-as-errors` passed.
- `mix quality.size` passed with warnings only.
- `mix format --check-formatted` passed.
- `git diff --check` passed.
- `mix precommit` passed after Sprint 5 with 1478 tests and 0 failures.

Browser QA status:

- Staging widget shell smoke against the older Rails root URL was blocked
  because the page returned no widget embed script.
- The active Next.js storefront URL rendered the widget, but the current smoke
  failed before Phase 69 default evidence could be accepted:
  - widget close click was intercepted by the storefront sticky header
  - storefront clearance selector did not match the older smoke assertion
- No raw tokens, credentials, prompt bodies, customer messages, provider
  payloads, tool payloads, authorization headers, screenshots, or hidden
  reasoning are recorded in this completion note.

Skipped or blocked checks:

- Real staging default config flip was not performed.
- Pre-flip and post-flip real widget LLM attempts were not accepted.
- Post-flip `assignment_default` observation threshold was not accepted.
- Safe audit review of post-flip default traffic was not accepted.
- Rollback rehearsal for the flipped default runtime was not performed.
- Static planned workflow retirement was not performed.

Static runtime decision:

- Static `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` remains
  retained.
- The shared planned-tool-answer engine was not extracted or renamed in Phase
  69 because the static-retirement evidence gate was not satisfied.
- Phase 70 should first restore or update deterministic staging widget smoke
  for the active storefront, then run the full default flip evidence window,
  and only then extract the shared engine and retire the static wrapper.

Deferred work remains unchanged:

- Production deployment and production default enablement.
- Organization catalog live runtime migration.
- Prompt-body editing.
- Approval decision persistence.
- Side-effecting tools.
- Cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement.
