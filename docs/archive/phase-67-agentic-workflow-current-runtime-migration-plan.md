# Plan: Phase 67 Agentic Workflow Current Runtime Migration Template

**Generated**: 2026-07-03
**Status**: Completed 2026-07-03
**Estimated Complexity**: High / Security-Sensitive Runtime Migration,
Eval-Gated Rollout, Tenant-Scoped Live Chat Adoption
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Completion Notes

Phase 67 completed the scoped tenant storefront staging migration slice. Default
and unmigrated traffic still uses the static planned workflow runtime.
Assignment-backed execution is selected only through trusted server-side
runtime adoption config, tenant/assistant allowlisting, active assignment
loading, compatible passing eval gate evidence, kill-switch checks, and
supported-shape validation.

Implementation commits before the Sprint 6 documentation closeout:

- `95bfa58` - `docs: define phase 67 workflow runtime migration contract`
- `48be082` - `feat: add phase 67 planned workflow bootstrap task`
- `3a876d3` - `feat: add agentic workflow runtime adoption resolver`
- `566bf5c` - `feat: execute planned workflow from persisted assignment`
- `d7b5587` - `feat: gate live chat through persisted workflow assignments`

Sprint 6 documents staging rollout and rollback in
`docs/deployment/staging-runbook.md`, updates the roadmap completion notes, and
keeps browser QA marked not applicable because Phase 67 did not add rendered UI.
The Sprint 6 commit is the documentation closeout commit that updates this
section.

## Overview

Phase 67 is the first Agentic Workflow Builder phase that may move the current
live storefront chat path toward persisted workflow assignments. Earlier phases
created the source-bundle contract, immutable workflow-version persistence,
schema routing, shadow runtime, tool grants, context/memory/retrieval policy,
admin builder, simulation, trace replay, eval gates, rollout metadata, and kill
switches. They deliberately kept live chat on the static
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` path.

This phase should express the current `planned_tool_answer` storefront workflow
as an app-managed builder template, bootstrap it into persisted workflow rows
for a controlled tenant storefront staging rollout, prove parity against the
current static runtime, and route only explicitly eligible traffic through an
assignment-backed runtime path. Default and unmigrated traffic must continue to
use the static runtime until the scoped migration is validated.

Implementation must complete and validate one sprint before moving to the next.
Each sprint below should end with a sprint-specific commit after validation.

## User Decisions Resolved For This Plan

The following decisions were accepted for Phase 67:

- First activation target: **tenant storefront staging only**.
- Default runtime behavior: **do not flip persisted assignments on globally**.
  Use explicit runtime adoption policy, environment, rollout scope, and owner
  allowlist controls.
- Parity definition: **behavioral and metadata parity** across deterministic
  fake-provider paths. Exact live LLM text is not a parity requirement.
- Bootstrap approach: **idempotent operator-controlled Mix task or seed
  function**, not automatic application startup seeding.
- Organization catalog live migration: **out of scope** for Phase 67.
- Runtime failure behavior: **static fallback for default/unmigrated traffic**;
  **fail closed** for traffic explicitly routed into the assignment-backed
  rollout.
- Eval evidence: **required before assignment-backed live execution**. Missing,
  failed, stale, wrong-scope, wrong-environment, wrong-rollout, or killed
  evidence must block adoption.
- UI scope: **minimal status only if needed**. Existing builder pages already
  own upload, preview, diff, activation, rollback, simulation, replay, and gate
  panels.
- Browser QA: **targeted smoke only if UI/admin status changes are included**.
- Rollback: **two paths**: disable runtime adoption policy immediately, and
  reassign to a prior known-good workflow version when persisted runtime is
  intentionally enabled.

## Current Context

Phase 66 completed:

- durable eval runs, per-case eval results, and gate decisions
- deterministic required eval runner for `planned_tool_answer`
- activation blocking for missing, failed, stale, wrong-scope,
  wrong-environment, wrong-rollout, and killed gates
- old/new comparison against active assignment evidence
- rollback only to compatible prior known-good evidence
- compact tenant and organization builder gate panels
- scoped builder activation kill switch with safe audit metadata

Phase 66 explicitly deferred:

- live chat migration to persisted workflow assignments
- production or staging bootstrap seed for `planned_tool_answer`
- live-provider evals as required gates
- full canary rollout with live routing, observation windows, rollback triggers,
  and production feedback comparisons
- prompt-body editing
- approval-decision persistence
- side-effecting tools

Relevant existing runtime boundaries:

- `AgenticAssistantPlatformVe.Chat` is the public chat facade.
- `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` is the current
  static live planned-answer workflow.
- `AgenticAssistantPlatformVe.Chat.run_planned_workflow/9` currently calls the
  static runtime directly.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader` can resolve and
  compile active persisted assignments, but is intentionally not wired into live
  chat yet.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
  is deterministic and shadow-oriented. It proves graph routing, policy, and
  trace behavior, but it does not execute live provider calls.
- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable workflow versions, assignments, activation, rollback, eval runs,
  gate decisions, kill switches, and active assignment resolution.
- `AgenticAssistantPlatformVe.Assistants.RuntimeScope` is the trusted runtime
  scope boundary for tenant and organization assignment loading.

Current canonical source-bundle fixtures:

- Mermaid source:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- Sidecar JSON:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- Compiled example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Validation report example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

Important behavior to preserve:

- `workflow_contract: "planned_tool_answer"` remains the public contract for
  widget, API, admin, LLM attempt metadata, workflow steps, snapshots, and
  audits.
- `planned_answer` still normalizes to `planned_tool_answer`.
- Existing static runtime behavior remains the default for unflagged traffic.
- Provider calls, prompt construction, native tool orchestration, final-answer
  strict output handling, workflow-step recording, workflow-state snapshots,
  usage records, cancellation handling, and progress notifications must remain
  behaviorally compatible.
- Tenant scope must be derived from trusted server context. Runtime assignment
  selection must never trust browser params, widget data attributes, or model
  output.

## Non-Goals

- No arbitrary workflow topology execution in live chat.
- No global production default flip.
- No organization catalog live migration.
- No prompt-body editing or browser-visible prompt bodies.
- No approval decision persistence or reviewer UI.
- No side-effecting tools, cart, checkout, order, product mutation, support
  handoff, admin CRUD, email, destructive actions, or money movement.
- No live-provider evals as required activation gates.
- No full percentage canary, cohort routing, observation windows, or production
  feedback comparison automation.
- No new frontend framework, graph editor, or Mermaid JavaScript renderer.
- No automatic startup seed that writes workflow data during application boot.

## Prerequisites

- Phases 57 through 66 are implemented and passing.
- The canonical `planned_tool_answer` source-bundle fixtures validate.
- Existing eval gate APIs can produce compatible passing evidence for
  owner/surface/environment/rollout scope.
- Existing activation APIs can activate workflow versions for tenant storefront
  surfaces.
- Existing runtime loader can resolve active tenant storefront assignments.
- Existing workflow builder pages can show activation/gate state.
- No new external dependency should be introduced unless implementation proves
  the local stack cannot safely satisfy a Phase 67 task.
- Keep raw prompts, raw customer messages, provider payloads, tool arguments,
  tool results, credentials, tokens, token digests, authorization headers, and
  hidden reasoning out of persisted artifacts, eval reports, traces, audit
  events, logs, telemetry, LiveView assigns, rendered HTML, and test fixtures.

## Sprint 1: Contract, Eligibility Policy, And Parity Matrix

**Goal**: Define the exact Phase 67 migration contract before changing runtime
behavior.

**Commit**: `docs: define phase 67 workflow runtime migration contract`

**Demo/Validation**:

- The contract describes how `planned_tool_answer` becomes an app-managed
  persisted template.
- Runtime adoption eligibility is explicit and fail-closed.
- Parity requirements are concrete enough to drive tests.
- Documentation-only validation passes.

### Task 1.1: Add Current Runtime Migration Contract

- **Location**:
  - `docs/agentic-workflow-current-runtime-migration-contract.md`
- **Description**: Add a contract document that defines Phase 67 bootstrap,
  assignment-backed runtime adoption, runtime eligibility, safe metadata,
  static fallback behavior, fail-closed behavior, parity proof, rollback, and
  out-of-scope items.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract states that Phase 67 targets tenant storefront staging first.
  - Contract states that default/unmigrated traffic keeps the static runtime.
  - Contract states that explicitly assignment-backed traffic fails closed when
    assignment loading, compilation, eligibility, eval evidence, or kill-switch
    checks fail.
  - Contract states that organization catalog live migration remains deferred.
  - Contract lists safe runtime metadata fields.
  - Contract lists forbidden data classes.
  - Contract states that exact live provider text is not a parity requirement.
- **Validation**:
  - Proofread contract.
  - `mix format --check-formatted`
  - `git diff --check`

### Task 1.2: Define Runtime Adoption Eligibility Policy

- **Location**:
  - `docs/agentic-workflow-current-runtime-migration-contract.md`
  - `docs/agentic-workflow-evals-rollout-gates-contract.md`
- **Description**: Document the server-side checks required before live chat may
  use a persisted workflow assignment.
- **Dependencies**: Task 1.1.
- **Recommended Eligibility Rules**:
  - workflow contract is `planned_tool_answer`
  - owner scope is tenant
  - assistant surface is `storefront`
  - environment is `staging`
  - rollout scope is explicit, for example `assignment_live` or
    `staging_assignment_live`
  - runtime adoption config is enabled
  - tenant or assistant is allowlisted by trusted config or operator command
  - active assignment resolves through `AgenticWorkflows.Runtime.Loader`
  - assigned workflow version is valid and compiles
  - compiled workflow key matches workflow row key
  - required eval gate evidence is compatible and passing for the same owner,
    surface, environment, and rollout scope
  - activation kill switch is not active
  - compiled workflow shape is the supported `planned_tool_answer` template
- **Acceptance Criteria**:
  - Policy distinguishes default static traffic from explicit
    assignment-backed rollout traffic.
  - Policy does not rely on request params, browser state, model output, or
    user-provided workflow IDs for authorization.
  - Policy states that model output cannot authorize runtime adoption.
- **Validation**:
  - Proofread contract.
  - `git diff --check`

### Task 1.3: Define Parity Matrix

- **Location**:
  - `docs/agentic-workflow-current-runtime-migration-contract.md`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Define the fake-provider paths and metadata that must match
  before live assignment-backed execution can be enabled.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Matrix covers fast answer, final answer, clarification, capability gap,
    tool assessment, native tool orchestration, planner review, schema failure,
    unauthorized tool call, provider failure, cancellation, and retried
    final-answer resume behavior where existing tests cover the static path.
  - Matrix asserts phase names, attempt counts, `phase_call_index`, workflow
    step lifecycle, workflow-state snapshots, terminal states, selected
    safe trace metadata, and public-safe failure behavior.
  - Matrix explicitly excludes exact live LLM text as a parity requirement.
- **Validation**:
  - Proofread contract.
  - Confirm matrix maps to existing test files or new test files.

### Task 1.4: Update Roadmap And Context Map References

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/agent-context.md`
- **Description**: Add links to the Phase 67 contract and plan without marking
  implementation complete.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Roadmap still identifies Phase 67 as planned or in progress during
    implementation.
  - Agent context map includes the Phase 67 contract and archive plan.
  - No completed-output claims are added until implementation is complete.
- **Validation**:
  - `git diff --check`

## Sprint 2: App-Managed Template Bootstrap And Operator Task

**Goal**: Add an idempotent way to seed and optionally activate the canonical
`planned_tool_answer` workflow for a controlled tenant storefront staging
rollout.

**Commit**: `feat: add phase 67 planned workflow bootstrap task`

**Demo/Validation**:

- An operator can run one Mix task to create or verify the app-managed
  `planned_tool_answer` workflow, immutable version, eval evidence, gate
  decision, and staging storefront assignment for a tenant.
- Re-running the task is idempotent and does not duplicate workflows,
  versions, assignments, or unsafe metadata.

### Task 2.1: Add App-Managed Template Loader

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/templates/planned_tool_answer.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/templates/planned_tool_answer_test.exs`
- **Description**: Add a module that loads the canonical Mermaid, sidecar JSON,
  compiled workflow JSON, and validation-report fixture from the existing docs
  fixtures and exposes bounded metadata for seeding.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Loader returns source bundle fields needed by
    `AgenticWorkflows.validate_and_create_version/3`.
  - Loader verifies expected workflow key `planned_tool_answer`.
  - Loader verifies fixture metadata is safe through existing artifact safety
    checks.
  - Loader does not expose prompt bodies, credentials, tokens, raw provider
    payloads, raw customer messages, or raw tool payloads.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/templates/planned_tool_answer_test.exs`

### Task 2.2: Add Idempotent Seed Context Function

- **Location**:
  - `lib/agentic_assistant_platform_ve/seeds.ex`
  - `test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`
- **Description**: Add `Seeds.phase67_workflow_bootstrap/1` that creates or
  verifies the tenant-scoped workflow, creates a new valid version only when
  the canonical artifact hashes changed, runs or verifies required deterministic
  eval evidence, evaluates the activation gate, and optionally activates the
  staging storefront assignment.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Function accepts trusted tenant identity input, environment, rollout scope,
    and activation option.
  - Function defaults to `environment: "staging"` and explicit rollout scope
    such as `assignment_live`.
  - Function does not run for organization scopes.
  - Function creates at most one active assignment for the same tenant,
    storefront surface, environment, and rollout scope.
  - Function records safe summary metadata only.
  - Function returns a safe summary with workflow public ID, version public ID,
    assignment public ID, eval run public ID, gate decision public ID, graph
    hash, and activation status.
  - Function does not print or persist secrets.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`

### Task 2.3: Add Operator Mix Task

- **Location**:
  - `lib/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap.ex`
  - `test/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap_test.exs`
- **Description**: Add an explicit Mix task that calls the seed function.
- **Dependencies**: Task 2.2.
- **Recommended Command Shape**:
  - `mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id TENANT --environment staging --rollout-scope assignment_live`
  - `mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id TENANT --activate`
  - `mix agentic_assistant_platform_ve.phase67.workflow_bootstrap --tenant-public-id TENANT --verify-only`
- **Acceptance Criteria**:
  - Task starts the app explicitly with `Mix.Task.run("app.start")`.
  - Invalid options fail with `Mix.raise/1`.
  - Default command does not activate unless the plan chooses activation as the
    operator default during implementation; recommended default is
    verify/create only.
  - `--activate` requires passing eval gate evidence.
  - Output is a compact safe summary.
- **Validation**:
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap_test.exs`

### Task 2.4: Cover Bootstrap Cross-Scope And Re-Run Safety

- **Location**:
  - `test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`
- **Description**: Add tests for tenant isolation, organization rejection,
  repeated runs, artifact changes, failed eval gates, active kill switch,
  invalid tenant, and unsafe artifact regression.
- **Dependencies**: Tasks 2.1 through 2.3.
- **Acceptance Criteria**:
  - Re-running with unchanged canonical artifacts reuses the valid version.
  - Re-running with changed hashes creates a new immutable version.
  - Cross-tenant input cannot load or activate another tenant's workflow.
  - Organization scope input returns a safe unsupported result.
  - Failed or missing gate evidence blocks activation.
  - Kill switch blocks activation and assignment-backed adoption.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`

## Sprint 3: Runtime Adoption Policy And Assignment Resolver

**Goal**: Add a fail-closed runtime resolver that can decide whether one chat
turn is eligible for assignment-backed `planned_tool_answer` execution.

**Commit**: `feat: add agentic workflow runtime adoption resolver`

**Demo/Validation**:

- Static runtime remains selected by default.
- An explicitly eligible staging tenant storefront turn resolves an active
  persisted assignment and compiled workflow.
- Explicit assignment-backed traffic fails closed when required runtime checks
  fail.

### Task 3.1: Add Runtime Adoption Policy Module

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`
- **Description**: Add a pure policy module that evaluates config, owner scope,
  surface, environment, rollout scope, workflow contract, and allowlist before
  assignment loading.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Default policy returns `:static_runtime`.
  - Tenant storefront staging plus explicit rollout scope can return
    `:assignment_runtime_candidate`.
  - Organization catalog returns `:static_runtime` or unsupported for Phase 67.
  - Production returns `:static_runtime` unless future implementation adds an
    explicit production allowlist after this phase.
  - Policy accepts only trusted server-side inputs.
  - Policy is deterministic and easy to unit test.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_policy_test.exs`

### Task 3.2: Add Live Assignment Resolver

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
- **Description**: Add a resolver that derives a trusted tenant runtime scope,
  calls `AgenticWorkflows.Runtime.Loader.load_active/4`, verifies eval gate and
  kill-switch state, verifies supported compiled workflow shape, and returns a
  safe runtime decision.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Resolver returns `{:static, metadata}` for default/unmigrated traffic.
  - Resolver returns `{:assignment, loaded, metadata}` only when all
    eligibility checks pass.
  - Resolver returns `{:error, public_safe_reason, metadata}` for explicitly
    assignment-backed rollout traffic when checks fail.
  - Resolver does not leak internal owner IDs, prompts, messages, tool
    arguments, provider payloads, or credentials.
  - Resolver uses `RuntimeScope.from_tenant/1` or an equivalent trusted
    server-side conversion. It never trusts params for tenant identity.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`

### Task 3.3: Add Safe Runtime Adoption Metadata Projection

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`
- **Description**: Add a bounded projection for chat attempts, workflow steps,
  audit events, and diagnostics.
- **Dependencies**: Task 3.2.
- **Safe Fields**:
  - `workflow_runtime_source`
  - `workflow_key`
  - `workflow_public_id`
  - `workflow_version_public_id`
  - `assignment_public_id`
  - `environment`
  - `rollout_scope`
  - `gate_decision_public_id`
  - `eval_run_public_id`
  - `graph_hash`
  - `compiler_version`
  - `adoption_decision`
  - `blocked_reason`
- **Forbidden Fields**:
  - raw prompt bodies
  - raw customer messages
  - provider request or response payloads
  - tool arguments or results
  - credentials
  - tokens or token digests
  - authorization headers
  - hidden reasoning
  - raw retrieved content
- **Acceptance Criteria**:
  - Projection is bounded and safe for logs, audit metadata, LiveView assigns,
    and attempt metadata.
  - Projection redacts or rejects unsafe values.
  - Tests include unsafe payload regression cases.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/adoption_metadata_test.exs`

### Task 3.4: Add Audit Event For Explicit Runtime Adoption Decisions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/audit.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
- **Description**: Emit safe audit metadata when explicit assignment-backed
  rollout traffic is selected, blocked, or fail-closed. Avoid auditing every
  default static turn.
- **Dependencies**: Tasks 3.2 and 3.3.
- **Acceptance Criteria**:
  - Audit event uses bounded metadata projection.
  - Audit event distinguishes selected, blocked, killed, missing assignment,
    invalid compiled contract, failed gate, and unsupported shape.
  - Default static traffic does not create noisy adoption audit events unless a
    debug option is explicitly enabled.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`

## Sprint 4: Assignment-Backed Planned Tool Answer Runtime Adapter

**Goal**: Add a live adapter for the supported `planned_tool_answer` template
that uses the persisted compiled workflow as the runtime contract while reusing
the existing live chat phase modules for provider calls and persistence.

**Commit**: `feat: execute planned workflow from persisted assignment`

**Demo/Validation**:

- The adapter can execute the current `planned_tool_answer` workflow through
  the existing planner, native tool orchestrator, and final-answer phase
  modules.
- The adapter rejects unsupported graph shapes and unsafe policy expansion
  before provider calls.
- Static runtime remains available and unchanged.

### Task 4.1: Define Supported Live Template Shape

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_shape.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_shape_test.exs`
- **Description**: Add a validator for the exact compiled `planned_tool_answer`
  shape that Phase 67 supports in live chat.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Validator requires expected node IDs, edge IDs, terminal nodes, schema refs,
    tool grants, loop caps, context policy refs, memory policy, retrieval
    policy, eval gate policy, and prompt manifest refs.
  - Validator rejects arbitrary new nodes, side-effecting tools, approval-gated
    tools, executable memory writes, global tenant search, missing loop caps,
    unsupported surfaces, and example-only artifacts.
  - Validator returns bounded issue codes.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_shape_test.exs`

### Task 4.2: Add Live Adapter Boundary

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`
- **Description**: Add an adapter that accepts the same inputs as
  `PlannedWorkflow.run/1` plus resolved assignment metadata and compiled
  workflow. It should map the supported compiled template to the existing
  planner, native tool orchestrator, final-answer, workflow-step, snapshot,
  and response persistence modules.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Adapter uses existing `PromptBuilder`, `PlannerPhase`,
    `NativeToolOrchestratorPhase`, `FinalAnswerPhase`,
    `WorkflowStepRecorder`, `WorkflowStateSnapshots`, and attempt runtime
    modules where practical.
  - Adapter does not introduce a second LLM provider path.
  - Adapter does not execute arbitrary graph operation handlers.
  - Adapter checks supported compiled template shape before provider calls.
  - Adapter annotates attempts and workflow steps with safe assignment metadata.
  - Adapter preserves cancellation and public-safe error behavior.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`

### Task 4.3: Preserve Static Runtime Phase Semantics

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
- **Description**: Add parity assertions for phase sequencing and metadata
  against current static runtime behavior.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Fast answer path has equivalent assistant message result and phase metadata.
  - Final-answer path has equivalent planner/final phase sequence.
  - Native tool path has equivalent planner/tool/planner/final phase sequence.
  - `phase_call_index`, `native_tool_round`, `structured_outputs_sent`,
    workflow step status, and workflow-state snapshot semantics are preserved.
  - Provider request counts remain within `Chat.Workflow.max_provider_requests_per_turn/1`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`

### Task 4.4: Add Fail-Closed Runtime Error Handling

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow.ex`
  - `test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`
- **Description**: Ensure explicitly assignment-backed traffic fails with a
  bounded public-safe error when persisted runtime checks fail after selection.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Missing assignment, invalid version, compile failure, unsupported graph
    shape, failed gate, active kill switch, unsafe metadata, and unauthorized
    tool grant all fail closed for explicit assignment-backed rollout traffic.
  - Failure metadata is safe and bounded.
  - No provider calls occur after a fail-closed preflight failure.
  - Default static traffic is unaffected.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/assignment_backed_planned_workflow_test.exs`

## Sprint 5: Chat Facade Integration And Scoped Staging Rollout

**Goal**: Wire the resolver and adapter into the public chat path without
changing default traffic.

**Commit**: `feat: gate live chat through persisted workflow assignments`

**Demo/Validation**:

- `Chat.respond_to_user_message/4` keeps static runtime behavior by default.
- A controlled staging tenant storefront path uses the persisted assignment
  runtime when policy, assignment, eval gate, and kill-switch checks pass.
- Widget and non-streaming paths preserve public contracts.

### Task 5.1: Route Planned Workflow Through Runtime Resolver

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
- **Description**: Replace the direct `PlannedWorkflow.run/1` call inside
  `run_planned_workflow/9` with a small resolver branch.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Static branch calls `PlannedWorkflow.run/1` exactly as before.
  - Assignment branch calls `AssignmentBackedPlannedWorkflow.run/1`.
  - Explicit assignment-backed resolver error returns bounded public-safe
    failure behavior.
  - Branch selection is based on trusted server-side policy only.
  - Existing public API response shapes remain stable.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`

### Task 5.2: Preserve Widget Turn And Streaming Contracts

- **Location**:
  - `lib/agentic_assistant_platform_ve/chat.ex`
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve_web/controllers/widget_v1_controller_test.exs`
- **Description**: Verify the widget turn path and any streaming entry points
  still use the same public payload shape, progress events, cancellation
  behavior, and storage keys.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - `/widget/v1` public contracts remain unchanged.
  - Widget token and origin validation remain unchanged.
  - Progress events do not expose assignment internals beyond safe metadata
    already allowed for server-side audit.
  - Session, turn, message, and attempt persistence remains tenant scoped.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/controllers/widget_v1_controller_test.exs`
  - Relevant `chat_response_test.exs` widget tests

### Task 5.3: Add Minimal Admin Runtime Eligibility Status

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/*.ex`
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: If implementation needs operator visibility, add a compact
  status row to the existing builder gate/assignment panel showing whether the
  selected active tenant storefront assignment is live-runtime eligible.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - No new route is added.
  - Status shows static, eligible, blocked, killed, unsupported surface, or
    missing gate using safe metadata.
  - Status does not expose raw prompts, messages, provider payloads, tool
    payloads, internal IDs, credentials, tokens, or hidden reasoning.
  - Organization catalog page clearly remains not live-migrated in Phase 67.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - Browser QA in Sprint 6 if this task changes rendered UI.

### Task 5.4: Add Runtime Adoption Audit And Step Metadata Assertions

- **Location**:
  - `test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `test/agentic_assistant_platform_ve_web/live/admin/chat_audit_live_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/live_assignment_resolver_test.exs`
- **Description**: Assert that assignment-backed turns carry safe workflow
  version, assignment, gate, and runtime source metadata through internal audit
  surfaces without exposing sensitive payloads.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Static turns remain compatible with current audit views.
  - Assignment-backed turns identify workflow version and assignment by public
    IDs only.
  - Chat audit pages do not render unsafe metadata.
  - Unsafe metadata regression tests fail if raw prompts/messages/tool payloads
    are introduced.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/chat_audit_live_test.exs`
  - Relevant `chat_response_test.exs` tests

## Sprint 6: Validation, Staging Runbook, And Handoff

**Goal**: Validate the full Phase 67 slice, document rollout and rollback, and
prepare the next phase handoff.

**Commit**: `docs: document phase 67 rollout validation`

**Demo/Validation**:

- The implementation has focused unit/context/runtime/LiveView coverage.
- `mix precommit` passes.
- Browser QA passes if UI changed.
- Operators have a clear staging bootstrap, rollout, verification, and rollback
  runbook.

### Task 6.1: Add Staging Runtime Migration Runbook

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/agentic-workflow-current-runtime-migration-contract.md`
- **Description**: Document the exact staging commands and validation sequence
  for Phase 67.
- **Dependencies**: Sprints 2 through 5.
- **Acceptance Criteria**:
  - Runbook shows the Phase 67 Mix task command.
  - Runbook shows how to verify workflow, version, eval run, gate decision,
    assignment, and runtime eligibility.
  - Runbook shows how to enable runtime adoption policy for one tenant
    storefront staging scope.
  - Runbook shows how to disable runtime adoption policy.
  - Runbook shows how to rollback assignment to a prior known-good version.
  - Runbook includes log/audit checks using bounded metadata only.
- **Validation**:
  - Proofread runbook.
  - `git diff --check`

### Task 6.2: Run Focused Runtime And Chat Tests

- **Location**:
  - Tests added or changed in Sprints 2 through 5.
- **Description**: Run focused validation before the full project gate.
- **Dependencies**: Sprints 2 through 5.
- **Validation Commands**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime`
  - `mix test test/agentic_assistant_platform_ve/chat_response_test.exs`
  - `mix test test/agentic_assistant_platform_ve/seeds/phase67_workflow_bootstrap_test.exs`
  - `mix test test/mix/tasks/agentic_assistant_platform_ve.phase67.workflow_bootstrap_test.exs`

### Task 6.3: Run Admin And Widget Tests

- **Location**:
  - Admin and widget tests touched by Sprint 5.
- **Description**: Validate user-visible and public widget contracts.
- **Dependencies**: Sprint 5.
- **Validation Commands**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/chat_audit_live_test.exs`
  - `mix test test/agentic_assistant_platform_ve_web/controllers/widget_v1_controller_test.exs`

### Task 6.4: Run Full Quality Gate

- **Location**:
  - Whole repo.
- **Description**: Run the project quality gate after focused checks pass.
- **Dependencies**: Tasks 6.2 and 6.3.
- **Validation**:
  - `mix precommit`
  - If `mix precommit` is unavailable or blocked, run and report:
    - `mix format --check-formatted`
    - `mix compile --warnings-as-errors`
    - `mix test`

### Task 6.5: Run Browser QA If UI Changed

- **Location**:
  - `.qa/web/` or existing browser QA scripts
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: If Sprint 5 adds or changes rendered admin status, run a
  targeted browser smoke against the tenant builder page.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Tenant workflow builder page renders gate and live-runtime eligibility
    status without layout overlap.
  - Activation, rollback, simulation, and eligibility status remain visible and
    safe.
  - No prompt bodies, raw messages, provider payloads, tool payloads, tokens, or
    credentials appear in browser-visible HTML.
- **Validation**:
  - Use the existing token-efficient browser QA workflow.
  - Record compact pass/fail output and artifact paths.

### Task 6.6: Update Roadmap Completion Notes After Implementation

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/agent-context.md`
- **Description**: After implementation and validation are complete, update
  Phase 67 status and handoff notes.
- **Dependencies**: Tasks 6.1 through 6.5.
- **Acceptance Criteria**:
  - Roadmap lists completed outputs accurately.
  - Deferred items remain explicit.
  - Phase 68 handoff is concrete.
  - Archive plan status is updated only after implementation is actually
    complete.
- **Validation**:
  - `git diff --check`

## Testing Strategy

- Start with pure policy and metadata tests:
  - adoption policy
  - adoption metadata projection
  - supported template shape validation
- Add context and resolver tests:
  - tenant storefront eligible
  - default static
  - organization unsupported
  - missing assignment
  - invalid version
  - compile failure
  - failed/stale/wrong-scope eval gate
  - active kill switch
  - cross-tenant rejection
- Add bootstrap tests:
  - create workflow
  - create valid version
  - run or verify eval evidence
  - activate staging assignment
  - idempotent re-run
  - artifact hash change creates new immutable version
- Add static-vs-assignment parity tests:
  - fast answer
  - final answer
  - clarification
  - capability gap
  - tool assessment
  - planner review
  - native tool loop
  - schema failure
  - unauthorized tool call
  - provider failure
  - cancellation
  - retried final-answer resume
- Add public contract tests:
  - widget response shape
  - streaming/progress behavior where present
  - chat audit rendering
  - builder status rendering if UI changes
- Run focused tests first, then `mix precommit`.
- Run targeted browser QA only if rendered admin UI changes.

## Potential Risks And Gotchas

- **False parity**: Shadow runtime parity alone is not enough. Phase 67 must
  prove live adapter parity through existing chat runtime tests with
  deterministic providers.
- **Silent fallback masking broken assignments**: Explicit assignment-backed
  rollout traffic must fail closed instead of falling back to static runtime.
  Only default/unmigrated traffic should use static fallback.
- **Runtime config drift**: Adoption policy should be explicit and testable.
  Avoid hidden environment assumptions that make staging and production differ
  in surprising ways.
- **Per-turn DB and compile overhead**: Correctness comes first for staging.
  Do not add caching unless implementation proves it is needed. If caching is
  added, cache invalidation on assignment changes and kill switches must be
  part of the same sprint.
- **Unsafe metadata leaks**: Assignment and eval metadata is useful, but must
  stay bounded to public IDs, hashes, reason codes, and safe status fields.
- **Prompt manifest confusion**: Prompt bodies remain app-managed and out of
  builder editing scope. Phase 67 should not add prompt-body persistence.
- **Unsupported graph shape promotion**: Admin activation of a valid workflow
  does not mean it is live-runtime supported. Phase 67 needs a separate live
  shape validator.
- **Tenant scope confusion**: Runtime assignment resolution must use trusted
  tenant/session/server scope. Do not accept tenant IDs or workflow IDs from
  browser params for live execution.
- **Kill switch semantics**: Activation kill switches from Phase 66 must block
  assignment-backed live adoption. Static default traffic should remain
  unaffected unless explicitly designed otherwise.
- **Widget contract drift**: Widget payloads, postMessage events, storage keys,
  and public error codes must not change unless a separate widget contract plan
  approves it.

## Rollback Plan

- Immediate operational rollback:
  - disable runtime adoption config or remove the tenant/surface/environment
    allowlist
  - assignment-backed live traffic stops and default static runtime remains
    available
- Persisted workflow rollback:
  - use existing `AgenticWorkflows.rollback_assignment/5` behavior to reassign
    the staging storefront surface to a prior compatible known-good workflow
    version
  - require compatible passing eval evidence for the rollback target
- Code rollback:
  - revert Phase 67 runtime integration while keeping additive workflow rows in
    the database
  - static runtime continues to serve default traffic
- Data cleanup if needed:
  - deactivate the Phase 67 staging assignment rather than deleting historical
    assignment rows
  - keep immutable workflow versions and eval evidence for audit unless a
    separate data-retention task authorizes cleanup

## Phase 68 Handoff

Phase 68 may consider one of these next steps after Phase 67 is complete:

- production-readiness rollout for assignment-backed `planned_tool_answer`
  with observation windows and rollback triggers
- live-provider evals as optional or required evidence
- percentage or cohort canary routing for persisted assignments
- organization catalog live runtime migration
- workflow library/template copy UX
- broader graph topology support beyond the current `planned_tool_answer`
  template

Phase 68 must not assume production default assignment-backed execution until
Phase 67 has completed staging validation, parity proof, and rollback
documentation.
