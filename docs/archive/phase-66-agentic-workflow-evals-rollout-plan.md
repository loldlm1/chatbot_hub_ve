# Plan: Phase 66 Agentic Workflow Evals, Rollout Gates, And Regression Discipline

**Generated**: 2026-07-02
**Estimated Complexity**: High

## Overview

Phase 66 turns the workflow builder from "operators can inspect and activate any
valid workflow version" into "operators can activate only workflow versions that
have required, durable, safe eval evidence for the target owner, assistant
surface, environment, and rollout scope."

This phase must build on the completed Phase 65 simulation and trace replay
work. Phase 65 made deterministic simulation diagnostic only. Phase 66 owns the
policy that promotes app-managed golden tasks into activation evidence,
persists workflow-version eval reports, compares candidate versions against the
currently active assignment, blocks activation when required eval gates are
missing or failed, keeps rollback possible for prior known-good versions, and
adds scoped rollout and kill-switch metadata without migrating live chat to
persisted assignments.

Confirmed product and engineering defaults:

- Eval execution boundary: deterministic, app-managed golden tasks using the
  shadow workflow runtime are required for Phase 66 activation. Live-provider
  evals remain out of the required gate and may be planned later as opt-in.
- Eval persistence: add durable owner-scoped workflow eval report and gate
  decision tables linked to immutable workflow versions, assignments, assistant
  surfaces, environments, and rollout scopes.
- Activation enforcement: block activation when required evals are missing or
  failed. Permit rollback only to prior active known-good versions.
- Rollout scope: use existing `environment` and `rollout_scope` fields plus
  safe gate and kill-switch metadata. Do not implement real traffic canaries in
  Phase 66.
- Golden task source: app-managed tasks derived from the Phase 65 scenario
  catalog. Do not accept operator-provided freeform messages, prompt text, raw
  customer transcripts, or arbitrary tool payloads as eval input.
- Baseline comparison: compare a candidate version against the currently active
  assignment for the same owner, surface, environment, and rollout scope. If no
  assignment exists, use absolute pass/fail thresholds only.
- Admin UI scope: add a compact gate panel to the existing workflow builder
  pages. Do not build a full eval dashboard in Phase 66.
- Existing assistant eval subsystem: reuse safe report conventions and scoring
  vocabulary where useful, but do not make the live widget evaluation runner
  the required Phase 66 gate.

Implementation must complete and validate one sprint before moving to the next.
Each sprint below should end with a sprint-specific commit after validation.

## Current Context

Phase 65 completed:

- deterministic fake-provider workflow simulation from tenant and organization
  builder pages
- app-managed `planned_tool_answer` simulation scenarios
- safe graph overlays, trace replay projections, policy/tool summaries, loop
  counters, and approximate budget estimates
- safe `admin.agentic_workflow.simulate` and
  `admin.agentic_workflow.trace_replay` audit metadata

Phase 65 explicitly deferred:

- eval gates
- rollout gates
- canary controls
- kill switches
- activation blocking based on simulation evidence
- prompt-body editing
- approval-decision persistence
- side-effecting tools
- default live chat migration to persisted workflow assignments

Relevant existing implementation boundaries:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable versions, assignments, activation, rollback, simulation, and active
  assignment resolution.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Simulation` owns deterministic
  shadow simulation and safe projections.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime` owns compiled workflow
  loading and shadow engine execution.
- `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.TenantLive` and
  `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.OrganizationLive` own
  the current builder screens, but business decisions must remain in the
  context/domain layer.
- `AgenticAssistantPlatformVe.Operations.AssistantEvaluation.Report` provides
  safe report shape conventions for aggregate counts, usage, failure labels,
  route diagnostics, attempt-runtime review, and prompt-context review.

Important current behavior to preserve until Phase 66 changes it deliberately:

- Workflow versions are immutable snapshots.
- Assignments activate versions by owner, assistant surface, environment, and
  rollout scope.
- Activation currently requires an active owner, active assistant, active
  workflow, and a `valid` workflow version.
- Live chat still uses the static
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` path. Phase 67 owns
  any migration to persisted assignment execution.

## Prerequisites

- Phase 65 implementation and tests are passing.
- The repository remains on Phoenix 1.8.x, LiveView 1.1.x, Ecto SQL 3.13.x,
  PostgreSQL, Oban, and the existing `jsv` JSON Schema validator.
- No new external dependency should be introduced unless the implementation
  proves the local stack cannot safely satisfy a required Phase 66 task.
- Use `mix ecto.gen.migration migration_name_using_underscores` for new
  migrations.
- Use app-managed deterministic golden tasks in code and fixtures first.
- Use existing fixtures in `test/support/fixtures/agentic_workflows_fixtures.ex`
  where possible.
- Keep raw prompts, raw customer messages, provider payloads, tool arguments,
  tool results, credentials, tokens, token digests, authorization headers, and
  hidden reasoning out of tables, reports, audit events, LiveView assigns, logs,
  telemetry, and rendered HTML.

## Sprint 1: Phase 66 Contract, Policy Shape, And Fixtures

**Goal**: Define the Phase 66 contract before adding persistence or behavior,
including eval gate policy semantics, rollout metadata, kill-switch semantics,
and safe report boundaries.

**Commit**: `docs: define phase 66 workflow eval gate contract`

**Demo/Validation**:

- The contract explains what evidence is required before activation.
- The canonical source-bundle fixtures show a strict, safe eval gate policy.
- The roadmap remains consistent with Phase 66 as planned or in progress, but
  does not mark implementation complete.
- Documentation-only validation passes.

### Task 1.1: Add Phase 66 Contract Document

- **Location**:
  - `docs/agentic-workflow-evals-rollout-gates-contract.md`
- **Description**: Add a contract document that defines workflow eval runs,
  golden task suites, gate decisions, old/new comparisons, activation blocking,
  rollback exceptions, scoped rollout metadata, kill-switch metadata, audit
  metadata, and non-goals.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract states that deterministic shadow-runtime golden tasks are the
    required Phase 66 gate.
  - Contract states that live-provider evals are not required in Phase 66.
  - Contract states that simulation evidence remains diagnostic unless it is
    executed through the Phase 66 eval runner and persisted as an eval report.
  - Contract states that live chat migration remains Phase 67.
  - Contract lists safe fields allowed in eval reports and gate decisions.
  - Contract lists forbidden data classes.
- **Validation**:
  - Proofread contract.
  - `mix format --check-formatted`
  - `git diff --check`

### Task 1.2: Tighten Eval Gate Policy Schema

- **Location**:
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Define strict Phase 66 eval gate policy fields for source
  bundles and compiled workflows.
- **Dependencies**: Task 1.1.
- **Recommended Policy Shape**:
  - `required_before_activation`: boolean
  - `minimum_scope`: enum or safe ref, initially
    `golden_tasks_for_owner_surface`
  - `suite_ref`: safe ref, initially
    `workflow_eval.planned_tool_answer.required_v1`
  - `runner`: enum, initially `deterministic_shadow`
  - `baseline_strategy`: enum, initially `active_assignment_or_thresholds`
  - `failure_policy`: enum, initially `block_activation`
  - `rollback_policy`: enum, initially `prior_known_good_only`
  - `stale_report_policy`: enum, initially `block_activation`
  - `rollout_gate`: object with `environment`, `rollout_scope`, and
    `gate_mode`
  - `kill_switch`: object with `supported`, `default_state`, and safe reason
    metadata fields
- **Acceptance Criteria**:
  - Sidecar schema stops treating `eval_gate` as an unbounded metadata bucket.
  - Compiled workflow schema carries normalized eval gate policy or a clear
    compiler-owned projection of it.
  - Issue codes are documented for invalid eval policy, unknown suite refs,
    unsupported runner, unsupported rollout gate, unsafe gate metadata, and
    unsafe kill-switch metadata.
- **Validation**:
  - JSON schema files remain valid JSON.
  - Existing fixture validation expectations are updated in tests planned in
    Sprint 3.

### Task 1.3: Update Canonical Fixtures

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- **Description**: Update canonical fixtures to include the Phase 66 eval gate
  policy in source, compiled example, validation report, and Mermaid audit
  label where safe.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Fixtures show required deterministic golden eval policy.
  - Mermaid labels expose only safe metadata such as suite ref, gate mode, and
    required-before-activation flag.
  - Fixtures do not include raw prompts, raw messages, raw provider payloads,
    raw tool payloads, credentials, tokens, or hidden reasoning.
- **Validation**:
  - JSON fixtures parse.
  - Mermaid remains readable.
  - `git diff --check`

### Task 1.4: Document Existing Assistant Eval Reuse Boundary

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/agentic-workflow-evals-rollout-gates-contract.md`
- **Description**: Document that Phase 66 workflow evals reuse safe report
  conventions from `Operations.AssistantEvaluation.Report`, but do not depend
  on the live widget-turn runner as a required gate.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Existing assistant eval reports remain about live/widget assistant quality.
  - New workflow eval reports are version-gate evidence for immutable workflow
    versions.
  - The plan avoids conflating provider runtime failures with workflow builder
    contract failures.
- **Validation**:
  - Proofread docs.
  - `git diff --check`

## Sprint 2: Additive Persistence And Safe Schemas

**Goal**: Add durable, owner-scoped eval report and gate decision persistence
without changing activation behavior yet.

**Commit**: `feat: add workflow eval gate persistence`

**Demo/Validation**:

- New tables migrate cleanly.
- Schemas reject unsafe artifacts and invalid owner scope combinations.
- Context read/write functions can create and load safe eval reports under
  tenant and organization scopes.
- Activation behavior is unchanged until Sprint 5.

### Task 2.1: Generate Additive Migration

- **Location**:
  - `priv/repo/migrations/*_create_agentic_workflow_eval_gates.exs`
- **Description**: Use `mix ecto.gen.migration create_agentic_workflow_eval_gates`
  and add tables for eval runs, eval case results, and gate decisions.
- **Dependencies**: Sprint 1.
- **Recommended Tables**:
  - `agentic_workflow_eval_runs`
  - `agentic_workflow_eval_case_results`
  - `agentic_workflow_gate_decisions`
- **Acceptance Criteria**:
  - Migration is additive and reversible through `change/0` where practical.
  - No existing table is rewritten or locked for a backfill.
  - Foreign keys point to workflow, version, assignment, assistant, tenant,
    organization, and operator/user records as appropriate.
  - Owner scope check constraints enforce tenant or organization ownership, not
    both.
  - Status and conclusion fields have check constraints.
  - Safe query indexes exist for owner/version/surface/environment/rollout
    lookups and latest-run/gate-decision queries.
- **Validation**:
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`

### Task 2.2: Define Eval Run Schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/eval_run.ex`
- **Description**: Add an Ecto schema and changesets for durable workflow eval
  run summaries.
- **Dependencies**: Task 2.1.
- **Recommended Fields**:
  - `public_id`
  - `owner_scope_type`, `tenant_id`, `organization_id`
  - `assistant_id`
  - `agentic_workflow_id`
  - `agentic_workflow_version_id`
  - optional `baseline_assignment_id`
  - optional `baseline_workflow_version_id`
  - `assistant_surface`
  - `environment`
  - `rollout_scope`
  - `suite_ref`
  - `suite_version`
  - `runner`
  - `runner_version`
  - `status`
  - `conclusion`
  - required/optional case counts
  - pass/fail/block counts
  - candidate graph, sidecar, compiled, schema, prompt, tool, context, and
    policy hashes where available
  - `started_at`, `completed_at`, `generated_by_id`
  - `report_json`
  - `report_hash`
  - `metadata`
- **Acceptance Criteria**:
  - Changeset enforces required fields, owner shape, allowed statuses, allowed
    conclusions, safe rollout scope, safe maps, and artifact safety.
  - Public IDs use a stable prefix such as `wfe_`.
  - Unsafe report JSON is rejected.
- **Validation**:
  - Focused schema tests in
    `test/agentic_assistant_platform_ve/agentic_workflows/evals/eval_run_test.exs`

### Task 2.3: Define Eval Case Result Schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/eval_case_result.ex`
- **Description**: Add an Ecto schema and changesets for per-case safe results
  linked to an eval run.
- **Dependencies**: Task 2.2.
- **Recommended Fields**:
  - `agentic_workflow_eval_run_id`
  - `case_id`
  - `case_ref`
  - `case_version`
  - `required`
  - `category`
  - `status`
  - `reason_code`
  - `terminal_status`
  - `terminal_node_id`
  - `selected_node_count`
  - `selected_edge_count`
  - `trace_event_count`
  - `failure_labels`
  - `budget_summary`
  - `safe_result_json`
  - `metadata`
- **Acceptance Criteria**:
  - Per-case rows store only bounded safe projections.
  - Unique constraint prevents duplicate case IDs per run.
  - No raw simulation context is persisted.
- **Validation**:
  - Focused schema tests in
    `test/agentic_assistant_platform_ve/agentic_workflows/evals/eval_case_result_test.exs`

### Task 2.4: Define Gate Decision Schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/gate_decision.ex`
- **Description**: Add an Ecto schema and changesets for durable activation gate
  decisions.
- **Dependencies**: Task 2.2.
- **Recommended Fields**:
  - `public_id`
  - `owner_scope_type`, `tenant_id`, `organization_id`
  - `assistant_id`
  - `agentic_workflow_id`
  - `agentic_workflow_version_id`
  - optional `agentic_workflow_eval_run_id`
  - optional `baseline_assignment_id`
  - `assistant_surface`
  - `environment`
  - `rollout_scope`
  - `gate_policy_ref`
  - `gate_mode`
  - `status`
  - `decision`
  - `reason_codes`
  - `stale`
  - `decided_at`
  - `decided_by_id`
  - `metadata`
- **Acceptance Criteria**:
  - Gate decisions can represent `passed`, `failed`, `missing_eval`,
    `stale_eval`, `disabled`, `blocked_by_kill_switch`, and
    `rollback_allowed`.
  - The schema rejects unsafe metadata and owner-scope mismatches.
  - Latest gate decision can be queried by owner, version, surface,
    environment, and rollout scope.
- **Validation**:
  - Focused schema tests in
    `test/agentic_assistant_platform_ve/agentic_workflows/evals/gate_decision_test.exs`

### Task 2.5: Add Fixtures And Context Persistence APIs

- **Location**:
  - `test/support/fixtures/agentic_workflows_fixtures.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Add fixture helpers and context functions for creating safe
  eval runs, case results, and gate decisions under tenant and organization
  scopes.
- **Dependencies**: Tasks 2.2, 2.3, 2.4.
- **Acceptance Criteria**:
  - Context APIs enforce owner scope instead of trusting raw IDs.
  - Cross-owner reads and writes fail closed.
  - Tests can create valid reports without duplicating unsafe setup.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - Focused eval persistence tests.

## Sprint 3: Golden Task Registry And Deterministic Eval Runner

**Goal**: Promote the Phase 65 deterministic scenario catalog into an
app-managed golden task suite and produce safe workflow-version eval reports.

**Commit**: `feat: add deterministic workflow eval runner`

**Demo/Validation**:

- A valid `planned_tool_answer` workflow version can run required golden tasks.
- The eval runner persists a safe report and per-case results.
- The runner never calls live providers, live tools, RAG, external HTTP,
  memory writes, Oban jobs, e-commerce mutations, approval handlers, or live
  chat runtime entrypoints.

### Task 3.1: Add Golden Task Structs And Suite Registry

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/golden_task.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/suite.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/suite_registry.ex`
- **Description**: Define app-managed golden task suites backed by safe,
  bounded deterministic scenarios.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Initial suite ref is
    `workflow_eval.planned_tool_answer.required_v1`.
  - Suite contains required cases derived from Phase 65 scenarios:
    `fast_answer`, `needs_clarification`, `tool_assessment_success`,
    `unauthorized_tool_call`, `capability_gap`, and `schema_failure`.
  - Each task declares expected result status, terminal status or reason code,
    required/optional flag, category, and safe failure labels.
  - Unknown suite refs fail closed.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/suite_registry_test.exs`

### Task 3.2: Add Eval Runner

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/runner.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/case_evaluator.ex`
- **Description**: Execute each golden task through the deterministic shadow
  simulation boundary and evaluate expected safe outcomes.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Runner accepts owner scope, workflow, version, suite ref, surface,
    environment, rollout scope, and operator ID.
  - Runner verifies owner scope, active workflow, valid immutable version, and
    supported deterministic runner.
  - Runner fails closed for invalid, unsafe, cross-owner, inactive, unsupported,
    or missing inputs.
  - Runner stores only safe projections from
    `AgenticWorkflows.Simulation.Projection.audit_metadata/1` plus bounded
    case summaries.
  - Runner executes outside long database transactions and persists completed
    results with short `Ecto.Multi` operations.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/runner_test.exs`

### Task 3.3: Add Safe Report Builder

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/report.ex`
- **Description**: Build safe workflow-version eval report JSON from run and
  case results.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Report includes generated time, owner scope type, safe owner public IDs,
    workflow/version public IDs, surface, environment, rollout scope, suite ref,
    runner, candidate hashes, baseline version summary, counts, failure labels,
    budget summaries, and per-case safe summaries.
  - Report includes old/new comparison when an active assignment exists.
  - Report does not contain raw prompts, raw messages, provider payloads, tool
    args/results, tokens, credentials, auth headers, hidden reasoning, or raw
    simulation context.
  - Report passes `ArtifactSafety.safe?/1` before persistence.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/report_test.exs`

### Task 3.4: Add Context API For Running Workflow Evals

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Add public context functions for running deterministic evals
  and loading latest eval reports.
- **Dependencies**: Tasks 3.2, 3.3.
- **Recommended Functions**:
  - `eval_suites_for_version(owner_scope, workflow, version, opts \\ [])`
  - `run_eval_suite(owner_scope, workflow, version, suite_ref, opts \\ [])`
  - `latest_eval_run(owner_scope, workflow, version, opts \\ [])`
  - `list_eval_runs(owner_scope, workflow, version, opts \\ [])`
- **Acceptance Criteria**:
  - Functions enforce tenant and organization ownership in the context.
  - Cross-owner calls return safe generic errors.
  - Functions normalize `surface`, `environment`, and `rollout_scope`.
  - Functions do not accept arbitrary operator prompt or transcript input.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/runner_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

### Task 3.5: Update Source Bundle Validation For Eval Policy

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Validate strict eval gate policy in source bundles and
  compiled examples.
- **Dependencies**: Sprint 1, Task 3.1.
- **Acceptance Criteria**:
  - Unknown suite refs produce stable issue code.
  - Unsupported runner produces stable issue code.
  - Unsafe rollout or kill-switch metadata produces stable issue code.
  - Existing valid canonical fixture remains valid after updates.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`

## Sprint 4: Gate Evaluation And Old/New Comparison

**Goal**: Add context-owned gate decision logic that determines whether a
candidate version is activatable for a specific owner, surface, environment,
and rollout scope.

**Commit**: `feat: evaluate workflow activation gates`

**Demo/Validation**:

- A candidate version with a passing current suite gets a `passed` gate
  decision.
- A candidate version with no report, stale report, failed report, wrong
  surface, wrong environment, wrong rollout scope, or wrong suite gets a
  blocking gate decision.
- Gate logic compares candidate and active versions safely.

### Task 4.1: Add Gate Policy Normalizer

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/gate_policy.ex`
- **Description**: Normalize eval gate policy from compiled workflow JSON and
  version metadata.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Missing policy fails closed when `required_before_activation` is expected.
  - Default policy maps to deterministic required golden tasks.
  - Policy normalization returns only safe metadata.
  - Policy detects unsupported future runners, live-provider gates, arbitrary
    task input, custom operator-authored cases, and unsupported canary modes.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/gate_policy_test.exs`

### Task 4.2: Add Gate Decision Evaluator

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/gate_evaluator.ex`
- **Description**: Evaluate the latest compatible eval run against the candidate
  version, gate policy, active assignment baseline, and rollout scope.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Gate decision is `passed` only when the latest compatible required eval run
    concluded successfully for the same version, suite, surface, environment,
    rollout scope, runner version, and candidate hashes.
  - Gate decision is `missing_eval` when no compatible eval exists.
  - Gate decision is `failed` when required cases failed.
  - Gate decision is `stale_eval` when hashes, suite version, runner version,
    or policy metadata no longer match.
  - Gate decision includes safe reason codes and safe comparison summary.
  - Gate decision persists to `agentic_workflow_gate_decisions`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/gate_evaluator_test.exs`

### Task 4.3: Add Old/New Comparison Projection

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/comparison.ex`
  - optionally reuse `lib/agentic_assistant_platform_ve/agentic_workflows/version_diff.ex`
- **Description**: Compare candidate eval results with the active assignment's
  workflow version when a baseline exists.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Comparison includes activation-relevant version diff summary, changed graph
    hash, changed schema refs, prompt refs, model route policy, retrieval
    policy, tool grants, and eval pass/fail trends.
  - If no active assignment exists, comparison explicitly says thresholds-only.
  - Comparison does not inspect raw prompts, raw messages, raw provider
    payloads, or raw tool payloads.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/comparison_test.exs`

### Task 4.4: Add Context Gate APIs

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Add public context functions for gate decisions and latest
  gate status.
- **Dependencies**: Tasks 4.1, 4.2, 4.3.
- **Recommended Functions**:
  - `evaluate_activation_gate(runtime_scope, version, surface, opts \\ [])`
  - `latest_gate_decision(owner_scope, workflow, version, opts \\ [])`
  - `gate_summary(owner_scope, workflow, version, opts \\ [])`
- **Acceptance Criteria**:
  - APIs enforce owner scope in the context.
  - APIs normalize `environment` and `rollout_scope`.
  - APIs return safe projections suitable for LiveView assigns.
  - Cross-owner calls fail closed.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - Focused eval gate tests.

## Sprint 5: Activation Blocking And Rollback Criteria

**Goal**: Enforce eval gates in assignment activation while preserving safe
rollback to prior known-good versions.

**Commit**: `feat: block workflow activation without passing eval gates`

**Demo/Validation**:

- Activation without a passing required eval returns a safe error and does not
  replace the active assignment.
- Activation with a passing compatible eval succeeds and links safe report/gate
  metadata.
- Rollback to a prior known-good version succeeds.
- Rollback to an unknown or failed version is blocked unless it has compatible
  passing evidence.

### Task 5.1: Integrate Gate Check Into Activation Transaction

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Extend `activate_version/4` and `do_activate_version/5` so
  activation checks a passing gate before replacing the current assignment.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Gate check happens inside the same activation flow that locks/replaces the
    current assignment.
  - Missing, failed, stale, wrong-scope, or killed gates block activation.
  - The active assignment is unchanged when activation is blocked.
  - Returned errors are stable atoms or safe tuples such as
    `{:error, :eval_gate_required}` or `{:error, {:activation_gate_failed, projection}}`.
  - No raw eval report JSON is placed in error messages.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

### Task 5.2: Store Safe Gate Link On Successful Assignment

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/assignment.ex`
- **Description**: Add safe assignment metadata linking successful activation to
  eval run and gate decision public IDs.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Assignment metadata includes source, eval run public ID, gate decision public
    ID, suite ref, gate status, and safe reason code summary.
  - Assignment metadata still passes `ArtifactSafety`.
  - Assignment metadata does not duplicate full reports or case results.
- **Validation**:
  - Focused assignment metadata tests.

### Task 5.3: Implement Prior Known-Good Rollback Policy

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/rollback_policy.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Allow rollback only when the target version has passing
  compatible evidence or is linked from a prior active assignment with safe
  passing gate metadata.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - `rollback_to_version/4` can reassign to a prior known-good version.
  - Rollback does not require rerunning evals when safe prior passing evidence
    is still compatible.
  - Rollback blocks unknown, failed, stale, cross-owner, inactive, or invalid
    target versions.
  - Rollback writes a safe gate decision such as `rollback_allowed`.
- **Validation**:
  - Context tests for rollback allowed and rollback blocked cases.

### Task 5.4: Preserve Development Escape Hatch Only For Tests/Fixtures

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/support/fixtures/agentic_workflows_fixtures.ex`
- **Description**: If existing tests need direct assignment setup, provide test
  fixture helpers that create passing gate evidence instead of bypassing the
  production context.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Production activation path has no silent bypass.
  - Test setup remains ergonomic through fixture helpers.
  - Existing tests that activate versions are updated intentionally.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`

## Sprint 6: Admin Builder Gate Panel And Audit

**Goal**: Expose eval gate status and actions in the existing tenant and
organization workflow builder pages without moving business rules into
LiveViews.

**Commit**: `feat: show workflow eval gates in admin builder`

**Demo/Validation**:

- Builder pages show latest eval/gate status for the selected version.
- Operators can run the deterministic required eval suite.
- Activation buttons are disabled or blocked with safe reason copy when gates
  fail.
- Successful activation and rollback audit metadata include safe eval/gate
  linkage.

### Task 6.1: Add Safe Gate Projection For LiveViews

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/projection.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Provide a compact browser-safe projection for gate panel
  assigns.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Projection includes status, decision, suite ref, latest run public ID, gate
    decision public ID, required case counts, failed case counts, reason codes,
    baseline summary, and safe timestamps.
  - Projection excludes full report JSON by default.
  - Projection passes `ArtifactSafety.safe?/1`.
- **Validation**:
  - Projection tests.

### Task 6.2: Add Gate Panel Component

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add a compact admin panel for eval gate status.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Panel displays latest eval status, gate decision, required suite, case
    counts, baseline mode, and safe blocked reason.
  - Panel includes a "Run required eval" action.
  - Panel visually distinguishes passed, failed, missing, stale, disabled, and
    killed states.
  - Panel uses existing admin styling, semantic markup, and accessible labels.
  - Panel does not render raw artifacts or report JSON.
- **Validation**:
  - Component assertions through LiveView tests in Task 6.4.

### Task 6.3: Wire Tenant And Organization Builder Events

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
- **Description**: Load gate summary on builder load and selected-version
  changes. Add `run_required_eval` event that calls the context eval runner.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - LiveViews call context APIs only; they do not decide gate pass/fail.
  - Event handles success, failed eval, missing suite, unsupported version, and
    cross-owner errors with safe flash copy.
  - Running eval refreshes latest gate status and keeps URL-backed selection
    stable.
  - Organization builder includes bounded allowed-tenant count where already
    used by simulation.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`

### Task 6.4: Update Activation UI Availability

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Make activation confirmation reflect gate status while still
  relying on context enforcement.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - Activation cannot appear available when the latest gate projection is
    blocking.
  - Race conditions still fail safely through context enforcement.
  - Rollback copy distinguishes known-good rollback from ordinary activation.
  - Blocked activation shows bounded reason codes, not raw reports.
- **Validation**:
  - LiveView tests for missing eval, failed eval, passing eval, stale eval, and
    rollback states.

### Task 6.5: Add Audit Events

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
  - existing admin audit helpers
- **Description**: Record safe operator audit events for eval run, gate decision,
  blocked activation, activation, rollback, and kill-switch changes.
- **Dependencies**: Tasks 6.3, 6.4.
- **Recommended Events**:
  - `admin.agentic_workflow.eval_run`
  - `admin.agentic_workflow.eval_gate`
  - `admin.agentic_workflow.activation_blocked`
  - `admin.agentic_workflow.kill_switch`
- **Acceptance Criteria**:
  - Metadata includes owner scope type, workflow public ID, version public ID,
    suite ref, eval run public ID, gate decision public ID, status, decision,
    safe reason codes, surface, environment, and rollout scope.
  - Metadata excludes raw report JSON and forbidden data classes.
- **Validation**:
  - LiveView or context tests assert safe audit metadata.

## Sprint 7: Rollout Gate Metadata And Kill Switch

**Goal**: Add scoped rollout gate metadata and a kill-switch/gate-disabled state
without implementing real traffic canaries or live chat assignment migration.

**Commit**: `feat: add workflow rollout gate metadata`

**Demo/Validation**:

- Operators can see and record safe rollout gate mode for a version/scope.
- A kill switch can block activation for a specific owner/surface/environment/
  rollout scope.
- Existing active assignment resolution remains compatible.
- No live traffic canary selection is introduced.

### Task 7.1: Add Rollout Gate Policy Module

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/rollout_gate.ex`
- **Description**: Normalize supported Phase 66 rollout gate metadata.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Supported modes include `default_scope`, `metadata_only`, and
    `disabled_by_kill_switch`.
  - Unsupported future canary or percentage rollout modes fail closed.
  - Normalized metadata is safe and bounded.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals/rollout_gate_test.exs`

### Task 7.2: Add Kill-Switch Context API

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/evals/kill_switch.ex`
- **Description**: Add context functions to set or clear a gate-level kill
  switch for an owner/surface/environment/rollout scope.
- **Dependencies**: Task 7.1.
- **Recommended Functions**:
  - `set_activation_kill_switch(owner_scope, surface, environment, opts \\ [])`
  - `clear_activation_kill_switch(owner_scope, surface, environment, opts \\ [])`
  - `activation_kill_switch_status(owner_scope, surface, environment, opts \\ [])`
- **Acceptance Criteria**:
  - Kill switch blocks future activation gate decisions for the matching scope.
  - Kill switch metadata stores operator ID, safe reason code, timestamps, and
    bounded note hash if notes are supported later.
  - Kill switch does not store raw operator notes in Phase 66.
  - Kill switch does not affect live chat until Phase 67 adopts persisted
    assignments.
- **Validation**:
  - Context tests for tenant and organization kill switch behavior.

### Task 7.3: Add Minimal Builder UI For Kill Switch State

- **Location**:
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
  - `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
- **Description**: Show kill-switch state and provide safe set/clear controls if
  product scope allows operator action in Phase 66.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - UI makes clear that this blocks builder activation gates, not live chat
    traffic yet.
  - Controls require explicit confirmation.
  - Audit event is recorded for set/clear.
  - If action controls are deferred, UI still displays kill-switch status from
    context and documents the deferred control.
- **Validation**:
  - LiveView tests for display and action/confirmation behavior.

### Task 7.4: Document Future Canary Boundary

- **Location**:
  - `docs/agentic-workflow-evals-rollout-gates-contract.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Document that Phase 66 uses rollout metadata only and that
  real traffic canaries require a later plan after live runtime migration.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Docs explicitly state no percentage routing, cohort routing, or live
    traffic canary behavior in Phase 66.
  - Docs define what later canary work must add: runtime routing, observation
    windows, rollback triggers, and production feedback comparisons.
- **Validation**:
  - Proofread docs.
  - `git diff --check`

## Sprint 8: Regression Coverage, Browser QA, And Roadmap Handoff

**Goal**: Complete focused regression coverage, run the project quality gates,
prove the admin browser flow, and update roadmap status/handoff docs.

**Commit**: `docs: mark phase 66 eval gates complete`

**Demo/Validation**:

- Phase 66 has passing focused tests and `mix precommit`.
- Browser-facing workflow builder changes have deterministic browser proof.
- Roadmap status lists completed output and remaining deferred work.
- Phase 67 handoff is explicit.

### Task 8.1: Complete Focused Test Matrix

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/evals/*_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: Ensure tests cover persistence, runner, report, gate
  evaluator, activation, rollback, kill switch, tenant/organization boundaries,
  safe artifacts, and admin UI.
- **Dependencies**: Sprints 2 through 7.
- **Acceptance Criteria**:
  - Tenant and organization evals both pass under correct scope.
  - Cross-owner eval, gate, activation, rollback, and kill-switch calls fail
    closed.
  - Missing, failed, stale, wrong-scope, wrong-environment, wrong-rollout, and
    killed gates block activation.
  - Passing compatible gate permits activation.
  - Rollback is allowed only for prior known-good evidence.
  - Unsafe report, case result, gate metadata, and audit metadata are rejected.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`

### Task 8.2: Run Full Project Quality Gate

- **Location**:
  - whole repository
- **Description**: Run the project quality gate after focused tests pass.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Formatting, compile warnings, xref, module size, and full test suite pass.
  - If failures are pre-existing, document exact evidence and keep Phase 66
    focused tests passing.
- **Validation**:
  - `mix precommit`

### Task 8.3: Run Browser QA For Builder Gate Flow

- **Location**:
  - existing admin workflow builder routes
  - browser QA artifacts under `tmp/` or existing QA artifact path
- **Description**: Use deterministic browser QA for the changed builder flow.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Tenant builder page loads with gate panel.
  - Organization builder page loads with gate panel.
  - Missing eval state renders safely.
  - Running required eval updates panel.
  - Failed gate blocks activation with safe copy.
  - Passing gate allows activation confirmation.
  - Desktop and mobile widths do not clip or overlap gate controls.
  - Console and network sweeps show no new errors.
- **Validation**:
  - Existing project browser QA command if present, otherwise token-efficient
    Playwright smoke against local Phoenix.
  - Record concise pass/fail summary and artifact paths.

### Task 8.4: Update Roadmap And Phase 66 Handoff

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/agentic-workflow-evals-rollout-gates-contract.md`
  - optionally `docs/agent-context.md`
- **Description**: Mark Phase 66 complete after implementation and document
  Phase 67 handoff.
- **Dependencies**: Tasks 8.1, 8.2, 8.3.
- **Acceptance Criteria**:
  - Roadmap Phase 66 status lists completed output.
  - Still-deferred items remain explicit: live chat migration, production or
    staging bootstrap seed, live-provider evals as required gates, full canary
    rollout, prompt-body editing, approval-decision persistence, and
    side-effecting tools.
  - Phase 67 handoff states it may now require persisted assignment activation
    only when a passing eval gate exists.
- **Validation**:
  - Proofread docs.
  - `git diff --check`

### Task 8.5: Final Review Gate

- **Location**:
  - whole diff
- **Description**: Perform final engineering review before handoff.
- **Dependencies**: Tasks 8.1 through 8.4.
- **Acceptance Criteria**:
  - Context boundaries are respected.
  - Migrations are additive and indexed for new queries.
  - Activation enforcement cannot be bypassed from LiveViews.
  - Tenant and organization scopes are enforced in contexts and queries.
  - Safe report and audit metadata are bounded and artifact-safe.
  - Browser-visible data excludes secrets and raw artifacts.
  - Phase 67 compatibility is preserved.
- **Validation**:
  - Manual diff review.
  - Review Gate PASS/FAIL summary in final handoff.

## Testing Strategy

Focused tests first:

- `mix test test/agentic_assistant_platform_ve/agentic_workflows/evals`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`

Migration checks:

- `mix ecto.migrate`
- `mix ecto.rollback --step 1`
- `mix ecto.migrate`

Full project gate:

- `mix precommit`

Browser QA:

- Run deterministic browser smoke for tenant and organization workflow builder
  pages after LiveView changes.
- Prefer existing repo QA if present. Otherwise use the token-efficient
  Playwright harness against local Phoenix.
- Report pass/fail counts, failed test names, first useful error line, and
  artifact paths only.

Security and privacy checks:

- Assert `ArtifactSafety.safe?/1` for eval reports, case results, gate
  decisions, assignment metadata, and audit metadata.
- Assert forbidden strings/classes are rejected from report and metadata fields.
- Assert cross-owner access fails closed for tenant and organization paths.
- Assert LiveView assigns and rendered HTML do not expose raw artifacts.

## Potential Risks And Gotchas

- **Activation lock race**: A passing gate could become stale between UI display
  and activation. Mitigation: context re-evaluates the gate inside the
  activation flow and does not trust LiveView assigns.
- **Stale report ambiguity**: Workflow versions are immutable, but app-managed
  suite versions and runner versions can change. Mitigation: eval runs store
  suite ref/version, runner/version, and candidate hashes; mismatches block
  activation.
- **Metadata bloat**: Reports can become too large if full projections are
  copied into rows. Mitigation: store aggregate report JSON and bounded case
  summaries only; link to rows by public ID.
- **Unsafe eval input drift**: Future contributors may try to add arbitrary
  operator-authored eval messages. Mitigation: suite registry remains
  app-managed in Phase 66 and validation rejects arbitrary prompt/transcript
  input.
- **Confusing simulation versus eval**: Phase 65 simulations are diagnostic,
  while Phase 66 eval runs are activation evidence. Mitigation: UI copy,
  contract docs, audit event names, and context APIs use distinct terms.
- **Rollback loophole**: Rollback could bypass gates if any old version is
  allowed. Mitigation: allow rollback only to prior known-good versions with
  compatible passing evidence or safe assignment metadata.
- **Kill switch expectations**: Operators may assume kill switch affects live
  chat. Mitigation: Phase 66 copy and docs state it blocks builder activation
  gates only until Phase 67 adopts persisted assignments.
- **Live provider pressure**: Product may want realism from live evals. Phase 66
  intentionally avoids live-provider required gates to prevent cost and
  flakiness. Future live evals need separate caps, Oban jobs, retry policy, and
  incident handling.
- **PostgreSQL write amplification**: Per-case result rows add writes. Mitigation:
  initial deterministic suite is small and indexed by run/version. Avoid broad
  indexes not tied to query paths.
- **Admin UI size creep**: A full eval dashboard would bloat Phase 66. Mitigation:
  add only a compact builder panel and defer dashboards to V1.0.

## Rollback Plan

Before production data exists:

- Revert code changes.
- Run `mix ecto.rollback --step 1` for the Phase 66 migration.
- Revert docs and fixtures if the implementation is not shipped.

After production data exists:

- Disable activation through admin builder by clearing or setting gate policy to
  block new activations while keeping historical eval rows for audit.
- Do not drop eval tables until retention/export expectations are decided.
- Roll back application code only if old code ignores new tables and assignment
  metadata safely.
- If a gate bug blocks needed rollback, use a narrowly reviewed emergency patch
  that permits rollback only to the last known active assignment with safe
  passing metadata, then restore normal enforcement.

## Review Gate Checklist

- **Code patterns and efficiency**: Eval logic lives in `AgenticWorkflows` domain
  modules; LiveViews stay thin; no unnecessary processes or dependencies.
- **Behavior and goal alignment**: Missing/failed/stale gates block activation;
  passing gates allow activation; prior known-good rollback works.
- **Tests context**: Context, schema, runner, gate, LiveView, and safety tests
  cover tenant and organization paths.
- **Database and data safety**: Migration is additive; constraints and indexes
  match query paths; no destructive backfill exists.
- **Security and privacy**: Reports, assignments, audit events, LiveView assigns,
  and logs exclude forbidden data classes.
- **Browser QA**: Builder gate flow is smoke-tested after UI changes.
- **Deployment and observability**: Activation behavior is fail-closed; safe
  audit metadata identifies eval run and gate decision public IDs; Phase 67
  compatibility remains explicit.
