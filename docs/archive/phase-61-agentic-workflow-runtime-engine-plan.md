# Plan: Phase 61 Agentic Workflow Runtime Compiler And Executable Engine

**Generated**: 2026-07-01
**Estimated Complexity**: High / Runtime Contracts, Graph Execution, Tenant
Safety, And Parity Testing
**Status**: Planned
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 61 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, completed Phase 58 source-bundle/compiler
contract, completed Phase 59 persistence/versioning/assignment model, and
completed Phase 60 schema-routing validation work.

This phase should introduce the first executable workflow engine for compiled
agentic workflow contracts. It should compile already-validated
`compiled_workflow_json` into typed internal runtime structs, execute the
current `planned_tool_answer` graph shape in shadow parity tests, evaluate
schema-aware edge conditions against validated outputs and server-owned state,
enforce hard workflow limits, and emit safe graph-node and graph-edge trace
metadata.

Phase 61 must preserve the existing production chat runtime behavior. The
current storefront `planned_tool_answer` runtime remains the live path until a
later migration phase explicitly flips adoption. Phase 61 proves that the
current workflow can be represented and executed through compiled workflow
semantics without exposing prompts, raw messages, provider payloads, tool
payloads, credentials, tokens, token digests, authorization headers, or hidden
reasoning.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

The following decisions were confirmed on 2026-07-01 and are the Phase 61
implementation boundary:

- Adoption scope: **Shadow parity**. Build the executable workflow engine and
  prove parity through focused tests, but keep production chat on the existing
  static `planned_tool_answer` runtime until Phase 67 or a later explicit
  migration plan.
- Compiler input: **Compiled JSON first**. Compile persisted, already-validated
  `compiled_workflow_json` into typed internal runtime structs. Mermaid
  parsing, authoring import/export, and admin upload packaging remain later
  phases, especially Phase 64.
- Runtime strategy: **Adapter engine**. Create generic graph execution, state,
  edge, and trace primitives, but delegate the current template's actual
  planner, tool, and final-answer work to the existing chat runtime phase
  modules.
- Persistence wiring: **Optional resolver, test-proven**. Add a loader that can
  resolve an active workflow assignment for a runtime scope and compile the
  assigned version, but do not make live chat depend on it by default.
- Trace storage: **Safe metadata only**. Emit safe node/edge/terminal metadata
  through existing workflow step and attempt metadata paths. Do not add new
  audit tables in Phase 61.
- Unsupported graph behavior: **Fail closed**. Unsupported node kinds, agent
  types, operation types, edge operators, missing loop caps, invalid terminals,
  invalid schema refs, unsafe artifacts, and example-only artifacts must fail
  before execution.
- Demo target: **Fake-provider parity**. The primary demo is a fake-provider
  `planned_tool_answer` turn proving selected node trace, selected edge trace,
  routing, loop caps, and terminal behavior.
- Phase size: **Runtime MVP**. Keep Phase 61 limited to executable runtime and
  parity foundations. Tool registry, grants, approvals, context/memory policy
  expansion, admin UX, simulation UI, eval gates, rollout, and final migration
  remain Phases 62-67.

## Why Phase 61 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phases 57-60 as
complete and defines Phase 61 as the runtime compiler and executable engine.

Phase 61 is now the right next phase because:

- Phase 58 defined compiled workflow JSON as the future backend execution
  artifact, but only as a contract, schema, and fixture.
- Phase 59 persisted workflow definitions, immutable workflow versions, source
  artifacts, compiled artifacts, validation reports, and active assignments.
- Phase 60 validates custom JSON schemas, edge predicates, context mappings,
  and safe validation reports, but intentionally does not execute workflows.
- Later phases need an executable foundation before tool registry expansion,
  admin authoring, simulation, trace replay, eval gates, rollout gates, and
  current-runtime migration can be planned safely.

## Phase 57 To Phase 60 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent type remains limited to `text`, `json`, and `tools`.
- Custom names such as `planner`, `tool_orchestrator`, and `final_answer` are
  workflow-authored identifiers, not platform roles.
- Backend operations such as context assembly, memory reads, tool execution,
  validation, audit projection, retry, fallback, approval, and budget guards
  are not agents.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is human-readable topology and safe audit context.
- Compiled workflow JSON is the backend execution artifact for this phase.
- Runtime audit must reference immutable workflow versions, never mutable
  workflow rows.
- Workflow versions may be persisted as `pending`, `valid`, or `invalid`, but
  execution and activation must require `valid`.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, and
  hidden reasoning must not be stored in runtime state, trace metadata, tests,
  fixtures, logs, LiveView assigns, browser payloads, validation reports, or
  workflow artifacts.

Current canonical source-bundle fixture:

- Mermaid source:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- Sidecar JSON:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- Compiled example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Validation report example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

Important Phase 61 caveat:

- The Phase 58 compiled fixture is explicitly marked as an example and
  `not_runtime_artifact`. Phase 61 must either produce a runtime-safe compiled
  artifact in tests or normalize a copied test fixture with those flags removed
  and with compiler metadata that represents the Phase 61 runtime compiler.
  Runtime code must reject artifacts still marked as examples.

## Current Project Context

Existing builder context:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable workflow versions, activation, active assignment resolution, and
  rollback.
- `AgenticWorkflows.validate_and_create_version/3` validates source-bundle
  artifacts before creating valid or invalid workflow-version snapshots.
- `AgenticWorkflows.resolve_active_version/4` resolves the active assignment
  for a trusted `Assistants.RuntimeScope`, assistant surface, environment, and
  rollout scope.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator` validates
  metadata only. Its module boundary explicitly does not execute workflow
  nodes, invoke LLM providers, run tools, or authorize data access.
- `AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate` already validates
  predicate shape and schema-aware predicate paths.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping` already
  validates safe producer-to-consumer context mappings.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SchemaRegistry` exposes
  app-managed definitions for `assistant_turn_plan` and `assistant_answer`.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator` wraps the `jsv`
  dependency selected in Phase 60.

Existing chat runtime:

- `AgenticAssistantPlatformVe.Chat.Workflow` still normalizes workflow
  contracts to `planned_tool_answer`.
- `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` is the current
  static production-like coordinator. It composes planner, optional native tool
  orchestration, evidence review or terminal decision, and final-answer phases.
- `AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState` owns server-side
  counters, planner stages, allowed next actions, tool round limits, planner
  attempt limits, compact chain metadata, and sanitized snapshots.
- `AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhase` owns planner LLM
  phase execution, strict response validation, workflow-step metadata, and
  planner structured-output audits.
- `AgenticAssistantPlatformVe.Chat.Runtime.NativeToolOrchestratorPhase` owns
  current backend-controlled read-only native tool orchestration behavior.
- `AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhase` owns final-answer
  prompt execution, strict JSON output handling, and answer persistence.
- `AgenticAssistantPlatformVe.Chat.Runtime.ChatAttemptRuntimeAdapter` keeps
  chat phases on `AgenticAssistantPlatformVe.LLM.AttemptRuntime` and preserves
  route fallback, retry, capacity, attempt persistence, and structured-output
  audit behavior.
- `AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots` persists sanitized
  compact workflow snapshots for retry/resume and debugging.

Existing test surface:

- Builder validation and persistence tests live under
  `test/agentic_assistant_platform_ve/agentic_workflows/` and
  `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`.
- Current runtime characterization tests live under
  `test/agentic_assistant_platform_ve/chat/runtime/`.
- Attempt runtime tests live under
  `test/agentic_assistant_platform_ve/llm/attempt_runtime*.exs`.

## Accepted Design Decisions For Phase 61

- Add runtime modules under the `AgenticWorkflows` bounded context for compiled
  workflow contracts and generic graph execution semantics.
- Keep chat-specific provider calls, prompts, persistence, and final response
  effects in the existing `Chat.Runtime` phase modules.
- Introduce adapter modules at the boundary between generic graph execution and
  the current `planned_tool_answer` chat phases.
- Do not expand `Chat.Workflow` into builder persistence or source-bundle
  validation.
- Do not replace `Chat.Runtime.PlannedWorkflow.run/1` as the default live
  production path.
- Do not add a new dependency unless the implementation discovers a hard need.
- Do not add a new database table. Reuse workflow versions, assignments,
  workflow steps, attempts, and workflow state snapshots for this phase.
- Do not add admin UI, browser routes, public APIs, LiveViews, or widget
  contract changes.
- Do not execute graph-authored arbitrary code.
- Do not let model output authorize tools, data access, tenant scope,
  organization scope, side effects, or privileged actions.
- Keep `tools` agent execution backend-owned and limited to the current
  read-only storefront catalog behavior for parity. Full tool registry and
  approval semantics are Phase 62.
- Keep context, AgentMemory, retrieval, compaction, and knowledge-scope policy
  expansion out of Phase 61 except where the current runtime already uses them.
  Graph-visible policy expansion is Phase 63.
- Keep eval gates, rollout gates, kill switches, and activation blocking out of
  Phase 61. Those belong to Phase 66.
- Keep current workflow migration and production seeding out of Phase 61.
  Phase 67 owns rollout and retirement of hidden static assumptions.

## Prerequisites

Read and preserve:

- `AGENTS.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `docs/agentic-workflow-schema-routing-contract.md`
- `docs/security.md`
- `docs/organization-tenant-model.md`
- `docs/db-architecture-v1.md`
- `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
- `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`
- `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`
- `docs/archive/phase-60-agentic-workflow-schema-routing-plan.md`

Inspect before implementation:

- `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/*.ex`
- `lib/agentic_assistant_platform_ve/chat/workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/workflow_state.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planner_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/final_answer_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/chat_attempt_runtime_adapter.ex`
- `test/agentic_assistant_platform_ve/agentic_workflows*/`
- `test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
- `test/agentic_assistant_platform_ve/chat/runtime/workflow_state_test.exs`

No external documentation retrieval is expected for Phase 61 unless the
implementation introduces a new dependency or uses version-sensitive framework
APIs not already exercised by the project.

## Proposed Runtime Architecture

Add a small runtime layer inside the existing builder context:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Edge`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`

The exact module split can change during implementation if nearby code shows a
smaller cleaner shape, but the responsibilities should stay separate:

- `Compiler` converts safe `compiled_workflow_json` into structs and rejects
  unsupported or unsafe runtime artifacts.
- `CompiledWorkflow`, `Node`, `Edge`, and `Condition` hold normalized runtime
  graph data.
- `State` holds server-owned execution state for generic graph decisions:
  selected outputs, validation statuses, loop counters, terminal status,
  deadline/cancellation hints, and safe metadata.
- `Trace` builds bounded safe node/edge events.
- `Engine` walks the graph, invokes node handlers, evaluates edges, enforces
  limits, and returns success, terminal, or failure results.
- `Loader` optionally resolves active persisted workflow assignments and
  compiles valid versions for test and later adoption paths.
- `PlannedToolAnswerAdapter` maps the canonical current graph nodes to existing
  chat runtime phases without duplicating provider, retry, or persistence
  logic.

## Supported Phase 61 Runtime Subset

Phase 61 should support only the subset required for the current
`planned_tool_answer` parity graph:

Supported node kinds:

- `terminal`
- `operation`
- `agent`

Supported terminal types:

- `start`
- `respond`
- `respond_fast_path`
- `needs_clarification`
- `failed_public_safe`

Supported operation types:

- `assemble_context`
- `execute_tools`

Supported agent types:

- `json`
- `tools`

Supported agent refs or adapter targets:

- `agent.planner`
- `agent.tool_orchestrator`
- `agent.final_answer`

Supported planner stages:

- `initial_plan`
- `evidence_review`
- `terminal_decision`

Supported predicate groups and operators:

- `all`
- `any`
- `eq`
- `neq`
- `in`
- `not_in`
- `gt`
- `gte`
- `lt`
- `lte`
- `exists`

Supported predicate data sources:

- validated JSON agent output fields
- JSON agent validation status fields
- tools-agent tool-call status fields
- server-owned workflow state fields
- safe operation output status fields that are explicitly defined in code

Anything outside this subset should return a safe compile-time or pre-execute
error. Do not add best-effort execution.

## Out Of Scope

Phase 61 does not own:

- admin builder UI, upload UI, diff UI, preview screens, or browser routes
- Mermaid parsing as a runtime source of truth
- import/export packaging such as zip bundles
- full prompt registry, prompt editing, or prompt-body storage
- full system tool registry, grant builder, approval gates, or side-effect
  classification beyond the current read-only parity adapter
- side-effecting tools, cart mutation, checkout, order mutation, product
  mutation, support handoff, admin CRUD, or destructive actions
- arbitrary graph topology beyond the current template subset
- workflow simulation playground, trace replay UI, or graph overlay UI
- eval gates, rollout gates, canary logic, kill switches, or activation
  blockers
- production seeding or live assignment-based migration of the storefront
  assistant
- new audit tables or browser-visible workflow APIs

## Sprint 1: Compile Runtime Contracts And Fail Closed

**Goal**: Convert valid `compiled_workflow_json` into typed runtime structs and
reject unsupported or unsafe artifacts before execution.
**Commit**: `feat(agentic_workflows): compile executable workflow contracts`
**Demo/Validation**:

- Compile a runtime-safe copy of the current `planned_tool_answer` compiled
  contract fixture.
- Reject the Phase 58 example fixture when it still has `example: true` or
  `not_runtime_artifact: true`.
- Reject unsupported node kinds, unsupported agent types, missing hard limits,
  missing start node, invalid terminals, duplicate node IDs, unknown edge node
  refs, invalid schema refs, and unsafe audit projection content.
- Run focused compiler tests before committing.

### Task 1.1: Add Runtime Structs

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/`
- **Description**: Add small structs for compiled runtime graph data:
  `CompiledWorkflow`, `Node`, `Edge`, `Condition`, and compile errors. Keep
  fields explicit and safe: workflow key, version identifiers, compiler
  metadata, start node ID, terminal node IDs, hard limits, nodes, edges,
  schema definitions or schema refs, context mappings, and audit projection.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Runtime structs are plain Elixir data with no process ownership.
  - Structs do not store raw prompts, raw messages, raw provider payloads, raw
    tool payloads, credentials, token digests, authorization headers, or hidden
    reasoning.
  - Struct field names align with Phase 58 and Phase 60 contract vocabulary.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 1.2: Implement Compiled JSON Compiler

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
- **Description**: Implement `compile/1` and `compile!/1` for
  `compiled_workflow_json`. Normalize maps into runtime structs and fail
  closed on unsupported runtime artifacts.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Rejects `example: true`, `not_runtime_artifact: true`, placeholder-only
    runtime artifacts, and missing compiler metadata.
  - Requires `kind` to be a runtime-accepted compiled workflow kind, not the
    Phase 58 example-only kind.
  - Requires `execution.start_node_id`, `execution.terminal_node_ids`, and hard
    limits including `max_llm_attempts_per_turn`, `max_tool_rounds`, and
    `max_planner_attempts`.
  - Requires all edge endpoints to reference known nodes.
  - Requires graph cycles to be covered by hard limits for the current subset.
  - Returns safe error tuples with stable codes and concise messages.
- **Validation**:
  - Compiler tests for success and each failure class.

### Task 1.3: Reuse Schema, Predicate, And Mapping Validation

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/edge_predicate.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/context_mapping.ex`
- **Description**: Ensure runtime compilation calls the existing Phase 60
  validators, or a shared wrapper around them, so runtime execution cannot run
  a graph that would fail schema, edge, or mapping validation.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - JSON-agent schema refs resolve before compile success.
  - Edge predicates are validated against schema definitions before compile
    success.
  - Context mappings are validated before compile success.
  - Existing Phase 60 tests remain valid.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/edge_predicate_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/context_mapping_test.exs`
  - Runtime compiler tests.

### Task 1.4: Add Runtime-Safe Fixture Helpers

- **Location**:
  - `test/support/fixtures/agentic_workflows_fixtures.ex`
  - `test/fixtures/agentic_workflows/` if a new test-only fixture directory is
    clearer
- **Description**: Add fixture helpers that produce a runtime-safe
  `planned_tool_answer` compiled contract for tests without mutating the Phase
  58 example fixture in place.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - The original docs fixture remains explicitly example-only.
  - Test helpers can generate a runtime-safe compiled contract with concrete
    runtime `kind`, compiler metadata, safe hashes or accepted test hash status,
    and no example flags.
  - Unsafe fields in fixtures remain rejected by artifact safety checks.
- **Validation**:
  - Runtime compiler tests use the helper.
  - Existing source-bundle validator tests still prove docs fixture behavior.

## Sprint 2: Edge Evaluation, Runtime State, And Safe Trace Metadata

**Goal**: Add generic runtime state, predicate evaluation, and bounded safe
node/edge trace collection without invoking LLMs or tools yet.
**Commit**: `feat(agentic_workflows): evaluate workflow edges safely`
**Demo/Validation**:

- Evaluate current graph edge conditions against simulated node outputs and
  workflow state.
- Show a bounded trace containing selected node IDs, edge IDs, condition
  results, loop counts, and terminal status only.
- Prove raw prompts, raw messages, provider payloads, tool payloads, secrets,
  and hidden reasoning are stripped or rejected.

### Task 2.1: Add Runtime State

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/state.ex`
- **Description**: Add a generic runtime state struct for node outputs,
  validation statuses, safe operation outputs, server-owned counters, terminal
  status, cancellation/deadline hints, and metadata.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - State tracks `llm_attempts_used`, `tool_rounds_used`,
    `planner_attempts_used`, and computed remaining counters.
  - State stores only validated node outputs and safe projections.
  - State can ingest selected fields from
    `Chat.Runtime.WorkflowState` for the adapter path.
  - State has a safe serialization or metadata projection function.
- **Validation**:
  - Runtime state unit tests cover counters, projections, and safety rejection.

### Task 2.2: Implement Condition Evaluation

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/condition.ex`
- **Description**: Evaluate already-compiled conditions against runtime state.
  Keep evaluation pure and deterministic.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Supports `all`, `any`, `eq`, `neq`, `in`, `not_in`, `gt`, `gte`, `lt`,
    `lte`, and `exists`.
  - Resolves allowed paths only through compiled node outputs, validation
    statuses, tools-agent statuses, operation outputs, and server-owned
    workflow state.
  - Returns safe structured errors for unknown paths or type mismatches.
  - Does not execute code, regexes, dynamic expressions, or function refs from
    artifacts.
- **Validation**:
  - Predicate evaluator tests cover each supported operator and failure class.

### Task 2.3: Add Trace Builder

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
- **Description**: Add bounded safe trace events for node entry, node result,
  edge evaluation, selected edge, terminal state, and failure.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Trace events include workflow version public ID when available, node ID,
    node kind, agent ref, agent type, schema ref, tool grant ref, edge ID,
    condition result, loop counters, and safe status.
  - Trace events exclude raw prompts, messages, provider payloads, tool
    payloads, credentials, tokens, token digests, authorization headers, and
    hidden reasoning.
  - Trace length and string fields are bounded.
  - Trace projection is suitable for existing workflow-step and attempt
    metadata.
- **Validation**:
  - Trace tests cover bounds, redaction/rejection, and expected current graph
    events.

### Task 2.4: Add Pure Engine Walk For Simulated Nodes

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/engine.ex`
- **Description**: Implement a pure graph walk that accepts compiled workflow,
  initial state, and injected node handlers. Use simulated handlers in tests.
- **Dependencies**: Tasks 2.1-2.3.
- **Acceptance Criteria**:
  - Starts from `execution.start_node_id`.
  - Calls a node handler for executable nodes.
  - Evaluates outgoing edges in deterministic order.
  - Selects exactly one next edge or fails closed if routing is ambiguous.
  - Stops at terminal nodes.
  - Enforces hard limits and deadlines/cancellation hints.
  - Returns result with final state and safe trace.
- **Validation**:
  - Engine tests cover fast response, clarification, tool loop, terminal
    decision, failed public-safe terminal, missing edge, ambiguous edge, and
    limit exhaustion.

## Sprint 3: Planned Tool Answer Adapter And Fake-Provider Parity

**Goal**: Execute the current `planned_tool_answer` graph through the new
engine by delegating real phase work to existing chat runtime modules, proving
shadow parity with fake-provider tests.
**Commit**: `feat(agentic_workflows): run planned workflow through adapter engine`
**Demo/Validation**:

- Run a fake-provider `planned_tool_answer` turn through the adapter engine in
  tests.
- Confirm the existing static runtime remains the default live path.
- Confirm graph trace shows the selected nodes and edges for fast answer,
  tool-assessment, final-answer, clarification, and public-safe failure cases.

### Task 3.1: Define Node Handler Behaviour Or Protocol

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/`
- **Description**: Define the internal handler contract used by `Engine` for
  executable nodes. Keep it lightweight: a function map, behaviour, or module
  callback is acceptable if it matches local style.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Handler inputs include compiled node, runtime state, and execution context.
  - Handler outputs include updated runtime state, safe node result metadata,
    and optional terminal response data.
  - Handler cannot bypass engine limit checks or edge evaluation.
- **Validation**:
  - Handler contract tests through simulated handlers.

### Task 3.2: Add Planned Tool Answer Adapter

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_adapter.ex`
- **Description**: Map current graph node IDs to existing chat runtime phase
  calls and state transitions. Delegate planner/final-answer/provider behavior
  to existing modules instead of reimplementing LLM orchestration.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `assemble_context` maps to existing recent-message/context preparation
    behavior or a thin wrapper around it.
  - `planner_initial`, `planner_review`, and `planner_terminal` delegate to
    `Chat.Runtime.PlannerPhase` through the existing prompt-building path.
  - `tool_orchestrator` and `execute_tools` preserve backend-owned read-only
    native tool orchestration semantics.
  - `final_answer` delegates to `Chat.Runtime.FinalAnswerPhase`.
  - Existing retry/resume behavior is preserved or explicitly documented as
    not used by the shadow parity path.
  - Adapter stores only safe node outputs in runtime state.
- **Validation**:
  - Focused adapter tests with fake provider and existing fixtures.
  - Existing `Chat.Runtime.PlannedWorkflow` tests continue passing.

### Task 3.3: Add Shadow Runtime Entrypoint

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime.ex`
  - or `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/engine.ex`
- **Description**: Add an explicit non-default entrypoint for executing a
  compiled workflow in shadow parity tests. The API should make it hard to
  accidentally use in production chat without an explicit later migration.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Entrypoint accepts trusted runtime execution context and a compiled
    workflow struct.
  - Entrypoint is not wired as the default `Chat` path.
  - Entrypoint returns the same high-level success/error shape needed by tests
    to compare against current runtime behavior.
  - Entrypoint emits safe trace metadata.
- **Validation**:
  - Shadow entrypoint tests prove default chat path is unchanged.

### Task 3.4: Prove Fake-Provider Parity

- **Location**:
  `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Add parity tests for fake-provider turns that exercise the
  adapter engine through current graph paths.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Fast native answer path reaches `respond_fast_path -> respond`.
  - Clarification path reaches `needs_clarification -> respond`.
  - Tool-assessment path reaches tool orchestration, evidence review or
    terminal decision, final answer, and `respond`.
  - Capability gap reaches final answer or public-safe terminal according to
    current behavior.
  - Failed schema or unsupported edge conditions fail safely.
  - Trace contains selected node IDs and edge IDs without sensitive payloads.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - Existing `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`

## Sprint 4: Optional Assignment Loader And Safe Metadata Integration

**Goal**: Add an optional assignment-based loader and integrate safe runtime
trace metadata with existing workflow-step/attempt metadata without changing
the live chat runtime default.
**Commit**: `feat(agentic_workflows): load active executable workflow versions`
**Demo/Validation**:

- Resolve an active valid workflow version for a runtime scope and compile it.
- Reject missing, invalid, cross-owner, inactive, or unsafe assigned versions.
- Persist safe graph trace metadata through existing workflow-step or attempt
  metadata in shadow tests.

### Task 4.1: Add Runtime Loader

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/loader.ex`
- **Description**: Add a loader that calls `AgenticWorkflows.resolve_active_version/4`,
  verifies the assigned workflow version is valid, compiles
  `compiled_workflow_json`, and returns `{assignment, compiled_workflow}`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Requires trusted `Assistants.RuntimeScope`.
  - Enforces tenant or organization scope through existing context APIs.
  - Accepts explicit surface, environment, and rollout scope inputs.
  - Returns generic not-found or invalid errors without cross-owner leaks.
  - Rejects invalid workflow versions and example-only runtime artifacts.
- **Validation**:
  - Loader tests for tenant scope, organization scope, cross-owner rejection,
    invalid version rejection, missing assignment, and successful compile.

### Task 4.2: Add Safe Metadata Projection

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
  - existing chat runtime metadata integration points as needed
- **Description**: Convert runtime trace into bounded safe metadata suitable
  for workflow steps, attempts, and workflow state snapshots.
- **Dependencies**: Sprint 2 and Task 4.1.
- **Acceptance Criteria**:
  - Metadata includes workflow version public ID, workflow key, graph hash or
    compiled hash when available, selected nodes, selected edges, condition
    results, loop counts, and terminal status.
  - Metadata excludes all sensitive payload classes.
  - Metadata is bounded to avoid oversized attempt or workflow-step metadata.
- **Validation**:
  - Metadata projection tests and adapter parity tests.

### Task 4.3: Document Live Adoption Guard

- **Location**:
  - `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
  - `docs/agentic-workflow-schema-routing-contract.md`
  - or a new concise Phase 61 runtime contract if implementation discovers a
    need
- **Description**: Document that Phase 61 loader and engine are available for
  shadow parity and tests, but not the default live chat path.
- **Dependencies**: Tasks 4.1-4.2.
- **Acceptance Criteria**:
  - Documentation states the default live path remains static
    `Chat.Runtime.PlannedWorkflow`.
  - Documentation names the later migration phase that may flip adoption.
  - Documentation states production seeding and rollout remain deferred.
- **Validation**:
  - Documentation proofread and `git diff --check`.

## Sprint 5: Hardening, Review Gate, And Handoff

**Goal**: Ensure the runtime engine is safe, documented, test-covered, and
ready for Phase 62 and later migration work.
**Commit**: `test(agentic_workflows): harden executable workflow runtime`
**Demo/Validation**:

- Run focused runtime, builder, chat runtime, and attempt runtime tests.
- Run `mix precommit`.
- Review all new trace and metadata paths for sensitive payload leakage.

### Task 5.1: Add Unsupported Graph Shape Tests

- **Location**:
  `test/agentic_assistant_platform_ve/agentic_workflows/runtime/`
- **Description**: Add explicit fail-closed tests for unsupported graph
  constructs and malformed runtime artifacts.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Unsupported node kind fails before execution.
  - Unsupported agent type fails before execution.
  - Unsupported operation type fails before execution.
  - Missing loop caps fail before execution.
  - Unknown schema refs fail before execution.
  - Unknown predicate paths fail before execution.
  - Ambiguous routing fails closed.
  - Example-only artifacts fail before execution.
  - Unsafe audit projection or unsafe metadata fails before execution.
- **Validation**:
  - Runtime compiler and engine negative tests.

### Task 5.2: Add Tenant And Organization Boundary Tests

- **Location**:
  `test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`
- **Description**: Ensure optional assignment loading preserves Phase 59
  tenant and organization isolation rules.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Tenant runtime scope cannot load another tenant's assignment.
  - Organization runtime scope cannot load another organization's assignment.
  - Tenant storefront surface and organization catalog surface validation match
    existing assignment rules.
  - Errors do not reveal cross-owner existence.
- **Validation**:
  - Loader boundary tests.

### Task 5.3: Run Focused Checks

- **Location**: Project root.
- **Description**: Run the narrowest meaningful checks first.
- **Dependencies**: Tasks 5.1-5.2.
- **Acceptance Criteria**:
  - Runtime tests pass.
  - Existing builder validation tests pass.
  - Current chat runtime tests pass.
  - Attempt runtime tests pass if touched or if adapter integration depends on
    attempt runtime behavior.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/workflow_state_test.exs`
  - `mix test test/agentic_assistant_platform_ve/llm/attempt_runtime_test.exs`

### Task 5.4: Run Full Phase Gate

- **Location**: Project root.
- **Description**: Run the project quality gate after focused tests pass.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - `mix precommit` passes, or any failure is documented with exact cause and
    remediation.
  - `git diff --check` passes.
  - Review gate confirms security, tenant scoping, metadata safety, behavior
    preservation, and no browser QA requirement.
- **Validation**:
  - `mix precommit`
  - `git diff --check`

### Task 5.5: Update Roadmap And Handoff Docs After Implementation

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - this plan file
  - any Phase 61 runtime contract document added during implementation
- **Description**: After implementation and validation, mark Phase 61
  complete in the roadmap and add completed-output bullets.
- **Dependencies**: Task 5.4.
- **Acceptance Criteria**:
  - Roadmap names implemented modules, tests, and docs.
  - Deferred work remains assigned to Phases 62-67.
  - No claim is made that live chat has migrated to persisted assignments.
- **Validation**:
  - Documentation proofread.
  - `git diff --check`.

## Testing Strategy

Focused tests should be added in this order:

1. Runtime compiler unit tests.
2. Runtime condition evaluator tests.
3. Runtime state and trace tests.
4. Pure engine graph-walk tests with simulated handlers.
5. Planned tool answer adapter tests with fake provider.
6. Optional assignment loader tenant/organization boundary tests.
7. Current static runtime characterization tests to ensure no default live-path
   regression.

Minimum focused commands:

```bash
mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime
mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs
mix test test/agentic_assistant_platform_ve/agentic_workflows
mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs
mix test test/agentic_assistant_platform_ve/chat/runtime/workflow_state_test.exs
```

Run `mix precommit` before final handoff.

Browser QA is not required for Phase 61 because this phase does not add or
change LiveView, template, CSS, JS, widget, or browser-visible behavior.

## Security And Privacy Requirements

Phase 61 implementation must preserve these invariants:

- Tenant and organization scoping must be enforced inside context/runtime
  loader calls, not only at controller or caller boundaries.
- Runtime execution must require a trusted runtime scope when loading assigned
  workflow versions.
- Runtime must reject invalid, inactive, cross-owner, and example-only
  workflow versions.
- Runtime trace must be useful without storing raw prompts, raw customer
  messages, raw provider payloads, raw tool payloads, credentials, tokens,
  token digests, authorization headers, or hidden reasoning.
- Model outputs must be schema-validated before they can drive routing.
- Model outputs must not authorize tool grants, private data access, tenant
  boundaries, organization boundaries, side effects, or privileged operations.
- Tool execution remains backend-owned.
- Unsupported graph shapes must fail closed before execution.
- Trace and metadata string/list sizes must be bounded.
- Errors returned to callers must avoid cross-owner existence leaks.

## Potential Risks And Gotchas

- **Risk: The engine accidentally becomes the live chat path.**
  Mitigation: keep an explicit shadow runtime entrypoint and tests proving
  `Chat.Runtime.PlannedWorkflow.run/1` remains the default path.

- **Risk: The compiled example fixture is treated as a runtime artifact.**
  Mitigation: compiler must reject `example: true` and
  `not_runtime_artifact: true`; tests must build a runtime-safe copy.

- **Risk: Generic graph execution duplicates existing chat phase behavior.**
  Mitigation: use an adapter that delegates planner, native tool, and final
  answer work to existing modules.

- **Risk: Edge routing trusts prompt prose or unvalidated model output.**
  Mitigation: evaluate only structured predicates over schema-validated
  outputs and server-owned state.

- **Risk: Trace metadata leaks sensitive content.**
  Mitigation: centralize safe trace projection, reuse artifact safety patterns,
  add negative tests for forbidden keys, and keep metadata bounded.

- **Risk: Runtime graph loops become unbounded.**
  Mitigation: compile-time hard limit checks and engine-level counters for LLM
  attempts, tool rounds, and planner attempts.

- **Risk: Optional assignment loader leaks cross-owner information.**
  Mitigation: call existing `AgenticWorkflows.resolve_active_version/4` and
  return generic not-found or invalid errors.

- **Risk: Shadow parity tests are too fake to catch runtime drift.**
  Mitigation: compare trace and high-level result shapes against current
  `Chat.Runtime.PlannedWorkflow` behavior for representative fake-provider
  paths.

- **Risk: Phase 61 grows into Phase 62-67 scope.**
  Mitigation: reject requests to add full tool registry, admin UI, eval gates,
  rollout, simulation UI, or live migration unless this plan is explicitly
  revised.

## Rollback Plan

Phase 61 should be additive. If implementation causes issues:

- Remove the new `AgenticWorkflows.Runtime` modules and tests.
- Remove any shadow-only entrypoint.
- Remove optional loader code.
- Revert documentation updates that mark Phase 61 complete.
- Keep Phase 57-60 contracts and persistence intact.
- Because live chat remains on the existing static runtime, rollback should
  not require data migration or production assignment changes.

## Definition Of Done

Phase 61 is complete when:

- `compiled_workflow_json` can be compiled into typed runtime structs.
- Unsupported or unsafe runtime artifacts fail closed before execution.
- A pure engine can walk the current graph shape with simulated handlers.
- The adapter engine can execute representative fake-provider
  `planned_tool_answer` paths through existing chat phase modules.
- Safe trace metadata records selected nodes, selected edges, condition
  results, loop counts, workflow version identity, and terminal status.
- Trace metadata excludes all sensitive payload classes.
- Optional active-assignment loader is tenant/org scoped and test-covered.
- Existing static chat runtime remains the default live path.
- Focused tests and `mix precommit` pass.
- Roadmap and handoff docs are updated after implementation.

## Implementation Handoff

Completed on July 1, 2026 as a shadow/runtime MVP. The implementation keeps
the default live chat path on
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow`; the Phase 61 runtime
is available through explicit non-default runtime entrypoints and tests.

Implemented modules:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Edge`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Condition`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime`

Implemented test coverage:

- compiler success and fail-closed runtime artifact checks
- unsupported node kind, unsupported agent type, unsupported operation type,
  missing loop caps, unknown schema refs, unknown predicate paths, unsafe
  audit projection, and example-only artifacts
- runtime state, condition evaluation, bounded trace projection, and unsafe
  metadata rejection
- pure graph walking, ambiguous routing, missing routing, and limit failures
- fake-provider shadow parity for fast answer, clarification, tool-assessment,
  capability-gap, schema-exhaustion, and invalid-tool-call paths
- optional assignment loader success and failure paths for tenant and
  organization scopes, cross-owner rejection, unsupported surfaces, invalid
  active versions, key mismatch, and example-only assigned artifacts
- static chat runtime characterization confirming Phase 61 did not flip the
  live execution path

Validation completed:

- `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows`
- `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
- `mix test test/agentic_assistant_platform_ve/chat/runtime/workflow_state_test.exs`
- `mix test test/agentic_assistant_platform_ve/llm/attempt_runtime_test.exs`
- `mix precommit`
- `git diff --check`

Deferred to later phases:

- Phase 62: full tool registry, grants, approvals, and side-effect classes.
- Phase 64: admin workflow upload, preview, diff, activation, rollback, and
  simulation UI.
- Phase 66: eval and rollout gates.
- Phase 67: live chat migration to persisted assignments and any production or
  staging bootstrap seed for `planned_tool_answer`.
