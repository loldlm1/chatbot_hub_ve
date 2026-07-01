# Plan: Phase 57 Agentic Workflow Builder Research Contract

**Generated**: 2026-07-01
**Estimated Complexity**: High / Architecture And Agent Runtime Contract
**Status**: Completed 2026-07-01
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 57 turns the Agentic Workflow Builder roadmap into an executable
architecture contract for later implementation phases. It is a research and
contract phase, not the compiler, persistence, runtime engine, or admin builder
implementation.

The phase should produce stable context for future agents by mapping the current
static `planned_tool_answer` runtime into the new workflow-builder vocabulary,
creating current-runtime graph/source-bundle fixtures, and capturing exact
open-source pattern references from the cloned Langflow, LangGraph, and
Pydantic AI repositories.

The most important outcome is clarity:

- `Agent` means one LLM attempt definition.
- Agent type is mandatory and limited to `text`, `json`, or `tools`.
- Names such as `planner` are workflow-authored custom agent names only, not
  platform roles or global types.
- Backend operations such as tool execution, memory, context assembly, guards,
  validation, audit, retries, and approvals are not agents.
- Mermaid plus sidecar JSON is the authoring source bundle.
- Compiled workflow JSON is the backend execution artifact.
- Prompt-body editing is out of MVP scope.

Each sprint must be completed, validated, and committed before starting the next
sprint.

## Accepted Product Decisions

- Phase 57 may include small discovery artifacts generated from the current
  runtime, such as Mermaid diagrams and source-bundle fixtures.
- The first mapped workflow is only the current `planned_tool_answer`
  storefront assistant workflow.
- The mapped workflow must be owner-neutral so it can later be assigned to
  tenants or organizations.
- The long-term contract should support fully custom graph topology.
- Later MVP implementation may still prove the current workflow template first,
  but Phase 57 must not reduce the platform goal to template-only workflows.
- Backend and frontend concerns should be separated clearly so later phase plans
  can be precise.
- Prompt-body editing is a future feature and must stay out of MVP.
- Open-source research should be refreshed from local cloned repositories and
  recorded with exact file references.
- Agent-engineer-friendly artifacts are a required outcome.
- The roadmap may be updated if Phase 57 research finds that the phase sequence
  needs correction.
- Validation should include docs checks, path checks, child-plan sequence
  checks, and `git diff --check`.

## Non-Goals

- No database migrations.
- No runtime compiler.
- No persisted workflow schema implementation.
- No admin graph-builder UI implementation.
- No LiveView authoring surface.
- No provider/model upgrade.
- No new dependency.
- No side-effecting admin tools.
- No prompt-body editor.
- No storage of raw prompts, raw messages, raw provider payloads, raw tool
  payloads, credentials, tokens, or hidden reasoning.
- No attempt to generalize every future workflow before the current
  `planned_tool_answer` workflow is mapped accurately.

## Current Baseline

Current static workflow facts to verify during Sprint 1:

- `AgenticAssistantPlatformVe.Chat.Workflow` normalizes all workflow contracts
  to `planned_tool_answer`.
- Current runtime shape is structured planner, optional native read-only tool
  orchestration, evidence review or terminal decision, and strict final answer.
- Planner output is strict JSON from
  `AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0`.
- Final answer output is strict JSON from
  `AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0`.
- Tool attempts use provider-native tool calls and backend-owned execution,
  rather than strict JSON response format in the same request.
- `WorkflowState` owns planner stages, allowed next actions, planner attempt
  counters, tool-round counters, compact state, and sanitized snapshots.
- Tools are currently server-owned in `AgenticAssistantPlatformVe.LLM.Tools`.
- Prompt contracts are server-owned in
  `AgenticAssistantPlatformVe.Chat.Prompts.Contracts`.
- AgentMemory and context assembly are read-only inputs to planner/final phases;
  planner output must not write durable memory.

## Planning References

Project references:

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/agent-context.md`
- `docs/organization-tenant-model.md`
- `docs/db-architecture-v1.md`
- `docs/llm-provider-evaluation.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-47-planned-tool-answer-evidence-review-and-xml-audit-plan.md`
- `docs/archive/phase-48-honcho-agent-memory-architecture-plan.md`
- `docs/archive/phase-49-unified-llm-attempt-runtime-plan.md`
- `docs/archive/phase-50-llm-prompt-runtime-architecture-plan.md`
- `docs/archive/phase-54-agentic-assistant-platform-organization-architecture-plan.md`

Current runtime references:

- `lib/agentic_assistant_platform_ve/chat/workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/workflow_state.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planner_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/final_answer_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/planner_decision.ex`
- `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex`
- `lib/agentic_assistant_platform_ve/chat/prompts/contracts.ex`
- `lib/agentic_assistant_platform_ve/llm/tools.ex`

Local open-source references:

- Langflow repo: `/home/loldlm/python_projects/langflow`
- LangGraph repo: `/home/loldlm/python_projects/langgraph`
- Pydantic AI repo: `/home/loldlm/python_projects/pydantic-ai`

Specific open-source files to inspect and cite:

- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/graph/base.py`
- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/edge/base.py`
- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/vertex/base.py`
- `/home/loldlm/python_projects/langflow/src/backend/base/langflow/services/database/models/flow/model.py`
- `/home/loldlm/python_projects/langflow/src/backend/base/langflow/services/database/models/flow_version/model.py`
- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/graph/state.py`
- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/pregel/main.py`
- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/types.py`
- `/home/loldlm/python_projects/langgraph/libs/prebuilt/langgraph/prebuilt/tool_node.py`
- `/home/loldlm/python_projects/langgraph/libs/prebuilt/langgraph/prebuilt/tool_validator.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/agent/spec.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/_output.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/tools.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_graph/pydantic_graph/graph_builder.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_evals/pydantic_evals/evaluators/_base.py`

## Planned Outputs

Phase 57 should create or update:

- `docs/agentic-workflow-builder-contract.md`
- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `docs/agentic-workflow-builder-open-source-patterns.md`
- `docs/agent-context.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`, only if research changes
  the planned sequence or phase boundaries

The fixture files are contract examples for future phases. They are not runtime
execution artifacts until Phase 58 or later validates the compiler contract.

## Sprint 1: Baseline Vocabulary And Current Runtime Inventory

**Goal**: Freeze the vocabulary and current-runtime facts before creating graph
or source-bundle fixtures.

**Commit**: `docs: capture phase 57 workflow builder baseline`

**Demo/Validation**:

- A reader can explain the difference between an agent, an agent type, a custom
  agent name, an operation, a policy, a workflow version, an assignment, a
  schema, and a tool grant.
- Current `planned_tool_answer` modules are mapped to those terms.
- No runtime code behavior changes are made.

### Task 1.1: Create the builder contract document shell

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
- **Description**: Create the main architecture contract with sections for
  vocabulary, source bundle, compiled workflow, backend execution boundary,
  frontend builder boundary, tenant/organization ownership, versioning,
  auditability, and MVP non-goals.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - States `Agent = one LLM attempt definition`.
  - States agent type is only `text`, `json`, or `tools`.
  - States `planner` is only a custom agent name when used.
  - Separates backend operations from agents.
  - States prompt-body editing is out of MVP.
- **Validation**:
  - Proofread the document.
  - `rg -n "planner.*role|role.*planner" docs/agentic-workflow-builder-contract.md`
    and review any matches to confirm they do not define `planner` as a
    platform role.

### Task 1.2: Inventory the current static workflow

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
  - current runtime reference files listed above
- **Description**: Map the current `planned_tool_answer` runtime into the new
  vocabulary without changing code.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Identifies current LLM attempts:
    - custom agent name `planner`, type `json`
    - custom agent name `catalog_tool_selector` or equivalent, type `tools`
    - custom agent name `final_answer`, type `json`
  - Identifies backend-owned operations:
    - context assembly
    - AgentMemory selection
    - tool execution
    - workflow-state counters
    - strict validation
    - prompt manifests
    - audit snapshots
    - route fallback and retry
  - Identifies current routing fields, especially `turn_action`,
    `planner_stage`, `allowed_next_actions`, `tool_rounds_used`, and
    `planner_attempts_used`.
- **Validation**:
  - Confirm every mapped item points to at least one local source file.
  - No raw prompt bodies, raw messages, provider payloads, or tool payloads are
    copied into the document.

### Task 1.3: Define MVP and V1.0 contract boundaries

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
- **Description**: Record the contract-level target for fully custom topology
  while allowing later implementation phases to prove the current workflow
  template first.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - MVP contract supports tenant and organization workflow ownership.
  - MVP contract supports custom JSON schemas and schema-driven routing.
  - MVP contract keeps prompt-body editing out of scope.
  - V1.0 target includes full custom graph topology, richer builder UX, trace
    replay, reusable schemas, and approval-gated admin workflows.
  - The document states that template-only implementation is acceptable only as
    a parity step, not the final platform goal.
- **Validation**:
  - Proofread for consistency with
    `docs/plans/agentic-workflow-builder-roadmap.md`.

## Sprint 2: Current Workflow Graph And Source-Bundle Fixtures

**Goal**: Produce agent-engineer-friendly Mermaid and JSON fixtures for the
current `planned_tool_answer` workflow.

**Commit**: `docs: add planned tool answer workflow fixtures`

**Demo/Validation**:

- The current workflow can be reviewed as a Mermaid graph.
- The same workflow has a sidecar JSON metadata example.
- The compiled example JSON shows the intended backend execution shape without
  becoming production code.

### Task 2.1: Create the Mermaid graph fixture

- **Location**:
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- **Description**: Create a Mermaid graph for the current
  `planned_tool_answer` flow using current runtime names and graph-visible
  policies.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Shows `turn.start`.
  - Shows context and memory policy before first LLM attempt.
  - Shows `planner` as a custom agent name with type `json`.
  - Shows `catalog_tool_selector` or equivalent as a custom agent name with
    type `tools`.
  - Shows backend-owned tool execution as an operation, not an agent.
  - Shows `final_answer` as a custom agent name with type `json`.
  - Shows schema/prompt refs as names and versions only.
  - Shows edge labels for `turn_action` values.
  - Shows loop cap as `round 1..3` or the current cap from runtime code.
- **Validation**:
  - Render or preview the Mermaid if a local renderer exists.
  - If no renderer exists, validate by manual syntax review and document that
    renderer validation was not available.

### Task 2.2: Create the sidecar JSON fixture

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- **Description**: Create a sidecar metadata example for the Mermaid graph.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Includes owner scope placeholders for `tenant` and `organization`.
  - Includes assistant surface examples for `storefront` and
    `organization_catalog`.
  - Defines agents with custom names and mandatory types.
  - Defines schema refs for planner and final answer.
  - Defines prompt refs as names, versions, and hashes/placeholders only.
  - Defines tool grants for read-only catalog/live-facts tools.
  - Defines context, memory, retrieval, loop, retry, timeout, audit, and eval
    policies.
  - Includes no prompt bodies, customer text, provider payloads, tool payloads,
    credentials, tokens, or hidden reasoning.
- **Validation**:
  - Validate JSON with `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`.
  - Review for forbidden sensitive fields.

### Task 2.3: Create the compiled workflow example fixture

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- **Description**: Create an illustrative compiled backend contract example
  derived from the Mermaid plus sidecar fixtures.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Represents executable nodes, operation nodes, conditional edges, loop caps,
    terminal states, and audit-safe metadata projections.
  - Makes schema-driven routing explicit.
  - Separates LLM attempt nodes from backend operation nodes.
  - Marks the file as an example contract, not runtime-produced truth.
- **Validation**:
  - Validate JSON with `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`.
  - Compare node and edge counts against the Mermaid graph.

## Sprint 3: Open-Source Pattern Evidence

**Goal**: Re-read the three cloned repositories and capture precise,
verifiable patterns that later phases may borrow.

**Commit**: `docs: record workflow builder open source patterns`

**Demo/Validation**:

- Future agents can inspect exact local files for each borrowed pattern.
- The document says what to borrow and what not to copy.
- The recommendations are separated by builder UX, runtime semantics, and typed
  agent/schema/eval contracts.

### Task 3.1: Capture Langflow builder patterns

- **Location**:
  - `docs/agentic-workflow-builder-open-source-patterns.md`
  - `/home/loldlm/python_projects/langflow`
- **Description**: Inspect Langflow graph, vertex, edge, flow, version, and API
  files and summarize patterns relevant to visual graph authoring.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Cites exact local file paths.
  - Captures persisted node/edge JSON, handle/type validation, flow versions,
    playground-style execution, and import/export lessons.
  - States not to copy arbitrary component execution freedom.
- **Validation**:
  - Verify cited paths exist with `test -e`.
  - Proofread the pattern notes.

### Task 3.2: Capture LangGraph runtime patterns

- **Location**:
  - `docs/agentic-workflow-builder-open-source-patterns.md`
  - `/home/loldlm/python_projects/langgraph`
- **Description**: Inspect LangGraph state graph, Pregel runtime, types, tool
  node, and tool validator files.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Cites exact local file paths.
  - Captures compile-before-run, typed shared state, conditional routing,
    checkpoint/resume, node policy, retry/error semantics, tool execution
    separation, and validation-before-tool-execution.
  - Translates the pattern into Elixir/Phoenix modular-monolith boundaries.
- **Validation**:
  - Verify cited paths exist with `test -e`.
  - Proofread the pattern notes.

### Task 3.3: Capture Pydantic AI agent/schema/eval patterns

- **Location**:
  - `docs/agentic-workflow-builder-open-source-patterns.md`
  - `/home/loldlm/python_projects/pydantic-ai`
- **Description**: Inspect Pydantic AI agent spec, output schema, tool, graph,
  and eval files.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Cites exact local file paths.
  - Captures typed agent attempt definitions, output schemas, declarative specs,
    tool metadata, approval-required concepts, Mermaid rendering, and eval
    discipline.
  - States the Elixir implementation should use local structs, changesets,
    JSON Schema validation, explicit contexts, and existing attempt runtime
    boundaries.
- **Validation**:
  - Verify cited paths exist with `test -e`.
  - Proofread the pattern notes.

## Sprint 4: Backend And Frontend Contract Split

**Goal**: Define what later backend phases and frontend phases each own so the
next plans stay precise.

**Commit**: `docs: split workflow builder backend frontend contracts`

**Demo/Validation**:

- A backend implementer can see which contracts belong to persistence,
  compiler, runtime, schemas, tool grants, and audits.
- A frontend implementer can see which contracts belong to Mermaid authoring,
  sidecar editing/upload, preview, validation errors, diffs, and activation UX.
- Shared source-bundle fields are named once.

### Task 4.1: Define backend contract responsibilities

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
- **Description**: Add the backend contract section for compiler, persistence,
  assignments, schema routing, runtime operations, safe audit, eval gates, and
  rollout.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Defines compiled workflow responsibilities.
  - Defines immutable workflow version responsibilities.
  - Defines tenant/organization assignment resolution.
  - Defines schema-driven edge routing.
  - Defines server-owned tool execution and approval gates.
  - Defines safe audit metadata only.
- **Validation**:
  - Proofread for tenant/organization scoping.
  - Verify it does not allow model output to authorize privileged actions.

### Task 4.2: Define frontend builder responsibilities

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
- **Description**: Add the frontend builder contract section for authoring,
  upload, preview, validation, diff, activation, and trace/audit presentation.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Mermaid graph and sidecar JSON editing/upload are clearly described.
  - Validation errors are structured and field-addressable.
  - Prompt refs, schema refs, and tool grants are visible as metadata only.
  - Prompt bodies are not part of MVP builder UI.
  - Browser-visible data excludes secrets, raw prompts, raw customer messages,
    raw provider payloads, and raw tool payloads.
- **Validation**:
  - Proofread for browser secrecy and LiveView assignment risks.

### Task 4.3: Define agent-engineer artifact requirements

- **Location**:
  - `docs/agentic-workflow-builder-contract.md`
  - `docs/fixtures/agentic-workflow-builder/`
- **Description**: Define conventions that make artifacts easy for Codex and
  future agents to read, modify, validate, and compare.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Defines stable file naming for Mermaid, sidecar JSON, and compiled examples.
  - Defines deterministic IDs for example nodes and edges.
  - Defines JSON key ordering expectations where practical.
  - Defines validation error shape at a conceptual level.
  - Defines import/export expectations for later phases.
- **Validation**:
  - Manual review against the created fixture files.

## Sprint 5: Roadmap Alignment And Phase 58 Handoff

**Goal**: Ensure this research phase leaves the next child plans clearer than
the roadmap alone.

**Commit**: `docs: align workflow builder roadmap handoff`

**Demo/Validation**:

- Phase 58 has clear inputs from Phase 57.
- If research changed assumptions, the roadmap reflects those changes.
- Agent context points to the new contract and pattern docs.

### Task 5.1: Update the roadmap if research changes the sequence

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Update only the portions of the roadmap that are proven
  inaccurate by Phase 57 research.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Phase numbering remains continuous.
  - Future child plans remain under `docs/archive/`.
  - Backend and frontend work remains separated when useful.
  - The current `planned_tool_answer` fixture remains the first parity target.
- **Validation**:
  - Proofread changed roadmap sections.
  - Confirm future child plan paths still match the phase sequence.

### Task 5.2: Update the agent context map

- **Location**:
  - `docs/agent-context.md`
- **Description**: Add the workflow-builder contract, roadmap, pattern notes,
  diagram, and fixture locations to the compact context map.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Future agents can find Phase 57 outputs without broad `rg`.
  - The context map distinguishes roadmap, contract, pattern notes, diagrams,
    and fixtures.
- **Validation**:
  - Proofread changed context map.
  - Verify every linked path exists.

### Task 5.3: Add Phase 57 completion notes

- **Location**:
  - `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
- **Description**: After executing all prior sprints, append concise completion
  notes with outputs, validation commands, and any deferred decisions.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - Lists created docs and fixtures.
  - Lists checks run.
  - Lists explicit handoff inputs for Phase 58.
  - Lists unresolved decisions without blocking Phase 58.
- **Validation**:
  - Proofread completion notes.

## Testing And Validation Strategy

Because Phase 57 is docs and fixture focused, use lightweight but explicit
validation:

- Proofread changed docs.
- Verify all referenced local paths exist:
  - `docs/agentic-workflow-builder-contract.md`
  - `docs/agentic-workflow-builder-open-source-patterns.md`
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - every cited open-source file path
- Validate JSON fixtures:
  - `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Check for accidental sensitive content:
  - `rg -n "raw_prompt|provider_request|provider_response|authorization|token|secret|credential|customer_message" docs/agentic-workflow-builder-contract.md docs/agentic-workflow-builder-open-source-patterns.md docs/fixtures/agentic-workflow-builder`
- Check for misleading planner role wording:
  - `rg -n "planner.*role|role.*planner" docs/agentic-workflow-builder-contract.md docs/plans/agentic-workflow-builder-roadmap.md`
    and review any matches to confirm they do not define `planner` as a
    platform role.
- Check phase sequence:
  - verify Phase 57 outputs point to Phase 58 source-bundle/compiler work
  - verify future archive paths remain `phase-58` through `phase-67`
- Run docs whitespace checks:
  - `rg -n "[ \t]$" docs/agentic-workflow-builder-contract.md docs/agentic-workflow-builder-open-source-patterns.md docs/diagrams/agentic-workflow-builder docs/fixtures/agentic-workflow-builder`
  - `git diff --check`

No `mix test` or `mix precommit` is required unless Phase 57 execution adds
Elixir code. If an implementation batch adds a discovery Mix task or other code,
that sprint must run focused tests and `mix precommit`.

## Potential Risks And Gotchas

- The phase may become too broad. Keep it to contracts and fixtures; move
  compiler, persistence, runtime, and UI implementation to later phases.
- The current workflow may be mapped too literally. Preserve parity, but name
  template-specific details separately from platform-level contracts.
- The phrase `planner` may accidentally become a platform role. Treat it only
  as a custom agent name in examples.
- Mermaid may be too lossy for execution metadata. Keep execution metadata in
  sidecar JSON and compiled example JSON.
- Prompt refs may tempt authors to expose prompt bodies. MVP must use prompt
  metadata only.
- Tool-call agents may be confused with tool execution. Tool-call LLM attempts
  are agents; backend tool execution remains an operation.
- Organization workflows may accidentally imply global tenant search. Any
  organization assignment must still resolve retrieval through explicit
  knowledge scopes.
- Open-source patterns may be over-copied. Borrow builder, runtime, schema, and
  eval concepts; keep Elixir/Phoenix modular-monolith boundaries.
- Fixtures may drift from runtime code. Each fixture must cite source files and
  be labeled as an example until later compiler validation exists.

## Rollback Plan

Phase 57 should not alter runtime behavior. Rollback is documentation-only:

- Revert the Phase 57 docs and fixture changes.
- Restore `docs/agent-context.md` and
  `docs/plans/agentic-workflow-builder-roadmap.md` to their previous versions
  if they were updated.
- No migrations, runtime state, prompts, provider configuration, tenant data,
  organization data, or workflow assignments should require rollback.

## Phase 58 Handoff Criteria

Phase 58 can start when:

- The main builder contract exists and is linked from `docs/agent-context.md`.
- The current `planned_tool_answer` Mermaid fixture exists.
- The sidecar JSON and compiled example JSON fixtures are valid JSON.
- Open-source pattern notes cite exact local repo files.
- Backend and frontend ownership boundaries are explicit.
- Prompt-body editing is explicitly out of MVP.
- The roadmap either remains confirmed or is updated with documented reasons.

## Completion Notes

Completed on 2026-07-01.

Created Phase 57 outputs:

- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-builder-open-source-patterns.md`
- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`

Updated handoff docs:

- `docs/agent-context.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`

Sprint commits:

- Baseline roadmap and Phase 57 plan:
  `docs: plan agentic workflow builder`
- Sprint 1:
  `docs: capture phase 57 workflow builder baseline`
- Sprint 2:
  `docs: add planned tool answer workflow fixtures`
- Sprint 3:
  `docs: record workflow builder open source patterns`
- Sprint 4:
  `docs: split workflow builder backend frontend contracts`

Validation completed during execution:

- Verified referenced project/runtime/open-source paths exist.
- Validated fixture JSON with `jq`.
- Reviewed the Mermaid fixture manually; local `mmdc` was not installed.
- Reviewed sensitive-term matches as deny-list or policy wording only.
- Checked misleading `planner` wording and confirmed it is treated as a custom
  agent name only, not a platform type.
- Ran trailing-whitespace checks on changed docs and fixtures.
- Ran `git diff --check` after each sprint.

No Mix tests or `mix precommit` were run because Phase 57 changed docs and
fixtures only and added no Elixir code.

Phase 58 can start from:

- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-builder-open-source-patterns.md`
- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`

Phase 58 should formalize the Mermaid subset, sidecar JSON schema, compiled
workflow JSON schema, validation error shape, and round-trip rendering rules.
