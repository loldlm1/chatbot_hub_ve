# Plan: Phase 44 Workflow State And Prompt Handoff Architecture

**Generated**: 2026-05-27
**Estimated Complexity**: High

## Overview

Phase 44 makes the OpenRouter-native chat workflow easier to reason about,
cheaper to prompt, and safer to audit by introducing a server-owned
`WorkflowState` runtime object plus a persisted sanitized workflow-state
snapshot table.

The active target path is only the OpenRouter native workflow:

```text
planner -> tool_orchestrator -> planner -> tool_orchestrator -> planner -> final_answer
```

The goal is not to add a large new prompt block. The goal is to replace scattered
handoff state with one compact, phase-rendered control state. Static system
prompts remain duty-specific, but duplicated dynamic handoff prose should be
trimmed or consolidated into `WorkflowState` renderers.

This phase also removes the older structured planner/server-tools runtime path
that is no longer the active product path. The app should keep the public
`planned_answer` workflow contract, but internally it should refer to one
production workflow: planner, native tool orchestrator, planner reconciliation,
and strict final answer.

## Research Summary And Rationale

The design follows common patterns seen across current agent platforms and
engineering guidance:

- OpenAI Agents SDK separates sessions from tracing. Traces/spans link LLM
  generations, tool calls, handoffs, guardrails, and custom events inside one
  workflow while sessions handle conversation history.
- Google ADK uses an invocation context and event loop where state changes are
  committed between steps before later agent logic resumes.
- LangGraph models workflows as nodes reading and writing typed state, with
  checkpoints at step boundaries for debugging, memory, and recovery.
- Microsoft Agent Framework distinguishes free-form agents from explicit
  workflows and emphasizes session-based state, type safety, telemetry, and
  graph workflows for coordinated multi-step tasks.
- AWS Bedrock exposes trace steps for pre-processing, orchestration, routing,
  post-processing, failures, and collaborator chains.
- Anthropic guidance recommends simple workflow patterns, clear tool duties,
  evaluation-driven iteration, and context engineering that passes the smallest
  high-signal state needed for the next model call.

For this Phoenix app, the practical translation is:

- Keep orchestration in Elixir, not hidden provider memory.
- Let LLM attempts produce validated decisions, tool calls, and final answer
  JSON.
- Let server-side reducers turn those outputs into canonical workflow state.
- Persist only bounded safe state snapshots for audit.
- Render small phase-specific workflow-state views into prompts.
- Remove redundant prompt snippets once the workflow-state view replaces them.

## Prerequisites

- Phase 43 is complete and the current three model-facing attempt types are
  active: `planner`, `tool_orchestrator`, and `final_answer`.
- The public widget workflow contract remains `planned_answer`.
- The implementation keeps tenant scoping at context/query level.
- No provider prompts, raw customer text, raw tool arguments, raw tool results,
  hidden reasoning, credentials, or tokens may be persisted or rendered.
- This phase should not introduce a new agent framework or frontend runtime.

## Non-Goals

- Do not add cart, checkout, order mutation, product mutation, support handoff,
  or any non-read-only e-commerce behavior.
- Do not add another public workflow contract.
- Do not support Cerebras-native tools in this phase.
- Do not persist full prompts, raw provider envelopes, raw tool payloads, or
  long-lived transcript copies.
- Do not make workflow-state prompt budgets tenant-configurable until evaluation
  proves a need.

## Target Architecture

### Runtime State

Add a pure runtime module:

```elixir
ChatbotHubVe.Chat.Runtime.WorkflowState
```

It owns a server-side struct and reducer functions such as:

- `new/1`
- `record_planner/3`
- `record_tool_round/3`
- `record_final_answer/3`
- `compact_snapshot/1`
- `metadata/1`
- `render/2`
- `state_hash/1`

The LLM does not directly mutate workflow state. LLM phases contribute
validated outputs, and the server records the canonical state.

### Persisted Snapshots

Add a table, likely named:

```text
chat_turn_workflow_state_snapshots
```

Each row is a bounded sanitized snapshot after a meaningful workflow event:

- planner succeeded or failed
- native tool orchestrator succeeded or failed
- server tool execution summarized
- planner-after-tools decided next action
- final answer succeeded or failed

The table should link to tenant, session, turn, optional workflow step, and
optional LLM attempt so the admin LLM attempt path can display the state trail
around an attempt.

### Prompt Handoff

`WorkflowState.render(phase, state)` produces phase-specific prompt content:

- first planner: omitted or minimal
- tool orchestrator: planner objective, current normalized query, round index,
  prior tool progress, remaining rounds
- planner after tools: evidence status, candidate counts, limitations, prior
  planner objective, allowed next actions
- final answer: terminal decision, evidence status, tool-chain summary pointer,
  selected mode guidance, no phase-by-phase noise

Rendered workflow state should have a hard character/token budget per view.
Budgets may exceed 300 tokens where useful, but they must be justified by
signal. The first implementation should track token estimates in prompt
manifests so Phase 44 can prove whether the new state reduced or increased
prompt cost.

## Sprint 1: Characterize Current Native Workflow

**Goal**: Lock down the current OpenRouter-native behavior before changing the
handoff mechanism.

**Demo/Validation**:

- Native workflow tests still prove `planner -> tool_orchestrator -> planner ->
  final_answer`.
- Prompt manifests show current dynamic layers and token estimates.
- Existing tests document what `planner_state`, `tool_state`, and
  `tool_chain_summary` currently provide.

### Task 1.1: Add Native Workflow Chain Characterization Tests

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Add or refine tests for multi-round native workflow chains,
  especially `planner -> tool -> planner -> tool -> planner -> final_answer`.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Tests assert attempt phases, `phase_call_index`, `native_tool_round`, and
    terminal final answer behavior.
  - Tests prove after-tools planner sees tool-round-limit state.
  - Tests do not depend on live providers.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`

### Task 1.2: Capture Current Prompt Layer Baseline

- **Location**:
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
- **Description**: Add focused assertions that record the existing dynamic
  prompt layers used for planner, tool orchestrator, planner after tools, and
  final answer.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Tests identify current `planner_decision`, `tool_state`,
    `planner_state`, `grounding_context`, and `tool_chain_summary` layers.
  - Tests include prompt manifest source-token checks for these layers.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 2: Add Persisted Workflow State Snapshots

**Goal**: Create the durable, tenant-scoped audit table before runtime code
depends on it.

**Demo/Validation**:

- Migration creates a bounded snapshot table.
- Context/store functions can insert and list snapshots by tenant, turn, and
  attempt.
- Cross-tenant reads return no rows.

### Task 2.1: Add Workflow State Snapshot Schema And Migration

- **Location**:
  - `priv/repo/migrations/*_create_chat_turn_workflow_state_snapshots.exs`
  - `lib/chatbot_hub_ve/chat/workflow_state_snapshot.ex`
- **Description**: Add an Ecto schema and migration for sanitized workflow state
  snapshots.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Required columns include `tenant_id`, `chat_session_id`, `chat_turn_id`,
    `phase`, `phase_index`, `state_version`, `state_hash`, `snapshot`, and
    `metadata`.
  - Optional links include `chat_turn_workflow_step_id` and `llm_attempt_id`.
  - Snapshot JSON is bounded and map-validated.
  - Indexes support admin lookup by tenant/session/turn and by tenant/attempt.
  - The migration includes check constraints for known phases:
    `planner`, `tool_orchestrator`, `final_answer`.
- **Validation**:
  - `mix ecto.migrate`
  - `mix test test/chatbot_hub_ve/chat/workflow_state_snapshots_test.exs`

### Task 2.2: Add Tenant-Scoped Snapshot Store

- **Location**:
  - `lib/chatbot_hub_ve/chat/workflow_state_snapshots.ex`
  - `test/chatbot_hub_ve/chat/workflow_state_snapshots_test.exs`
- **Description**: Add context/store functions to create and list snapshots.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - `create/3` enforces tenant ownership for session, turn, step, and attempt.
  - `list_for_turn/2` and `list_for_attempts/2` filter by tenant.
  - Sanitizer rejects or redacts sensitive keys.
  - Snapshot rows do not store raw user text or raw prompt content.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/workflow_state_snapshots_test.exs`

### Task 2.3: Add Retention And Pruning Plan

- **Location**:
  - `lib/chatbot_hub_ve/chat/workflow_state_snapshots.ex`
  - existing retention worker or a new small Oban worker if needed
  - `test/chatbot_hub_ve/chat/workflow_state_snapshots_test.exs`
- **Description**: Give snapshots a short retention posture aligned with other
  LLM audit artifacts.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Snapshot rows have `expires_at` or a documented retention decision.
  - Pruning is tenant-safe and test-covered.
  - Admin pages can still show recent debugging state while old rows are
    removable.
- **Validation**:
  - Focused snapshot pruning test.

## Sprint 3: Implement Server-Owned Runtime WorkflowState

**Goal**: Add the pure reducer module that links phase outcomes without
changing prompts yet.

**Demo/Validation**:

- Unit tests show deterministic state transitions.
- State hashes change only when canonical safe state changes.
- Invalid or excessive values are normalized or dropped.

### Task 3.1: Define WorkflowState Struct And Reducers

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Add the runtime struct and reducer functions for planner,
  tool, and final-answer events.
- **Dependencies**: Sprint 2 can run in parallel after schema naming is agreed.
- **Acceptance Criteria**:
  - State tracks phase index, round index, max rounds, last planner decision,
    tool progress, terminal reason, and compact chain.
  - Server-owned values include `tool_rounds_used`,
    `tool_rounds_remaining`, `tool_round_limit_reached`,
    `allowed_next_actions`, and `state_hash`.
  - Model-owned values are accepted only after existing contract validation.
  - Reducers truncate strings and list lengths.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`

### Task 3.2: Add Phase-Specific Renderers

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Add `render/2` for `:planner_initial`,
  `:tool_orchestrator`, `:planner_after_tools`, and `:final_answer`.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Initial planner renderer is empty or near-empty.
  - Tool renderer includes planner objective and prior tool progress only.
  - After-tools planner renderer includes evidence status, remaining rounds,
    limitations, and allowed next actions.
  - Final renderer includes terminal decision and compact evidence status only.
  - Rendered text is XML-tagged compact JSON and contains no fenced code blocks.
  - Character budgets are enforced per renderer and tested.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`

### Task 3.3: Add Snapshot Serialization

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Add safe snapshot serialization for persistence and admin
  display.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Snapshot payload contains state version, compact chain, planner decision
    summary, tool progress, and terminal metadata.
  - Snapshot payload excludes raw prompt text, raw user content, raw tool args,
    raw tool results, provider envelopes, tokens, and reasoning.
  - `state_hash/1` is deterministic.
- **Validation**:
  - Unit tests with sensitive-key fixtures.

## Sprint 4: Wire WorkflowState Through Native Runtime

**Goal**: Use workflow state as the canonical phase handoff for the
OpenRouter-native path.

**Demo/Validation**:

- A multi-round native workflow persists snapshots after each phase.
- Attempt metadata links to workflow-state hashes and phase indexes.
- No behavior change is visible to the widget.

### Task 4.1: Initialize WorkflowState In PlannedWorkflow Native Path

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- **Description**: Initialize workflow state only for the native tool
  orchestration path.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Native workflow state starts with `workflow_contract: "planned_answer"`.
  - Initial state includes tenant/session/turn safe identifiers where available.
  - Structured server-tools path is not expanded or preserved for new state.
- **Validation**:
  - Native workflow tests still pass.

### Task 4.2: Record Planner Decisions Into WorkflowState

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
- **Description**: After every successful planner attempt, reduce the validated
  `PlannerDecision` into workflow state and persist a snapshot.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Planner snapshots link to the planner attempt and workflow step.
  - Snapshot metadata includes phase index and state hash.
  - `tool_objective` and `evidence_gap` are recorded when schema support lands
    in Sprint 5.
- **Validation**:
  - Focused native workflow tests assert snapshot count and planner state.

### Task 4.3: Record Tool Rounds Into WorkflowState

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- **Description**: After tool attempts and server tool execution, reduce safe
  tool progress into workflow state and persist a snapshot.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - State accumulates tool rounds rather than replacing prior progress.
  - Prior tool names, evidence status, candidate counts, failed tool count, and
    limitations are available to later renderers.
  - Tool snapshots link to the tool attempt and workflow step.
- **Validation**:
  - Multi-round test proves second tool prompt can see first tool progress.

### Task 4.4: Record Final Answer Terminal State

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- **Description**: Record final-answer completion or failure as terminal
  workflow state.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Terminal state includes `terminal_reason`, final attempt id, answer source,
    card mode, and selected product count.
  - Widget-visible response shape is unchanged.
- **Validation**:
  - Existing final answer tests plus snapshot assertions.

## Sprint 5: Planner Schema Upgrade For Better Handoffs

**Goal**: Add small structured planner fields that improve tool intent and
after-tools reconciliation without adding free-form reasoning.

**Demo/Validation**:

- Planner strict JSON schema includes new fields.
- Backward compatibility is handled for existing tests and fake providers.
- Workflow state records these fields after validation.

### Task 5.1: Add `tool_objective` And `evidence_gap` To PlannerDecision

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs` if present, or add one
- **Description**: Extend the strict planner schema with bounded fields:
  `tool_objective` and `evidence_gap`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - `tool_objective` is required for `tool_assessment` and optional otherwise.
  - `evidence_gap` uses bounded enum-ish values, for example
    `none`, `catalog_needed`, `price_or_stock_needed`,
    `compatibility_needed`, `policy_needed`, `weak_evidence`,
    `round_limit_reached`.
  - Fields are truncated and sanitized.
  - No hidden reasoning or long rationale field is added.
- **Validation**:
  - Planner decision schema and parsing tests.

### Task 5.2: Update Planner Prompt For New Fields

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Teach the planner prompt to fill the new fields without
  expanding its role.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Planner prompt remains duty-specific.
  - Prompt does not ask for tool names, raw filters, or final prose.
  - Tests prove no tool-specific internal names leak into the planner contract.
- **Validation**:
  - Prompt builder tests.

### Task 5.3: Feed New Planner Fields Into WorkflowState

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- **Description**: Store the new planner fields in workflow state and render
  them into the tool orchestrator and after-tools planner views.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - Tool orchestrator receives `tool_objective`.
  - After-tools planner receives `evidence_gap` and server-derived evidence
    status.
  - Final answer does not receive unnecessary planner-only fields.
- **Validation**:
  - Workflow state renderer tests and native runtime tests.

## Sprint 6: Prompt Consolidation And Token Economy

**Goal**: Replace scattered dynamic handoff snippets with compact
workflow-state renderers while preserving phase duties.

**Demo/Validation**:

- Prompt manifests show a `workflow_state` layer.
- Redundant dynamic layers shrink or disappear.
- Static phase contracts remain short, clear, and phase-specific.

### Task 6.1: Add WorkflowState Prompt Layer

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Add optional `workflow_state` prompt layer support.
- **Dependencies**: Sprints 3 and 4.
- **Acceptance Criteria**:
  - `build_tool_orchestrator/4` can include
    `WorkflowState.render(:tool_orchestrator, state)`.
  - `build_planner_with_tool_state/4` can include
    `WorkflowState.render(:planner_after_tools, state)`.
  - Final prompt can include `WorkflowState.render(:final_answer, state)`.
  - First planner omits workflow state unless a retry or resumed turn needs it.
- **Validation**:
  - Prompt builder tests assert layers and token estimates.

### Task 6.2: Consolidate Planner Decision And Tool State Snippets

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Remove or shrink overlapping dynamic handoff snippets once
  the workflow-state layer covers them.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `planner_decision_messages/1` is removed, private, or reduced to a
    compatibility wrapper around workflow state.
  - `tool_state_messages/2` no longer duplicates fields rendered by
    workflow state.
  - `append_planner_state/2` for native workflow is removed or simplified.
  - Evidence facts remain in the evidence/grounding layer, not workflow state.
- **Validation**:
  - Prompt builder tests.
  - Native runtime tests.

### Task 6.3: Trim Static Phase Prompts Without Removing Guardrails

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Trim only duplicated static prose. Keep each phase's role,
  output contract, and safety boundary.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Planner keeps action selection, clarification, read-only boundary, memory
    patch rules, and no-final-prose policy.
  - Tool orchestrator keeps native tool-only duty, no customer-visible prose,
    and read-only boundary.
  - Final answer keeps visible Spanish answer, evidence-only claims, card
    contract, no internal IDs, and no transactional promises.
  - Tests compare prompt source-token totals before and after where practical.
- **Validation**:
  - Prompt builder tests.
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`

## Sprint 7: Remove Legacy Structured Planner Server-Tools Path

**Goal**: Delete inactive workflow branches and reduce boilerplate while keeping
the public `planned_answer` contract stable.

**Demo/Validation**:

- There is one active planned-answer runtime path.
- Structured server-tools-only modules are removed or clearly marked unused only
  if needed by tests.
- Admin/settings still expose only the supported workflow contract.

### Task 7.1: Remove Structured Planner Workflow Branch

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/evidence_phase.ex`
- **Description**: Remove `run_structured_planner_workflow/3` and the
  deterministic server-tools branch if no longer used.
- **Dependencies**: Sprints 4 and 6.
- **Acceptance Criteria**:
  - `PlannedWorkflow.run/1` routes supported live planned answers through the
    native OpenRouter path.
  - Dead `EvidencePhase` code is deleted or isolated behind explicit tests if
    some non-OpenRouter local path still needs it.
  - No public route or widget contract changes.
- **Validation**:
  - Runtime tests.
  - `mix xref warnings`

### Task 7.2: Remove Legacy Tests And Fixtures

- **Location**:
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - runtime and prompt tests referencing server-tools-only behavior
- **Description**: Delete or rewrite tests that assert the old structured
  server-tools path.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Remaining tests assert native OpenRouter workflow behavior.
  - No tests preserve `planned_tool_answer` or old direct planned server-tools
    behavior except explicit contract normalization if still required.
- **Validation**:
  - Focused runtime test suite.

### Task 7.3: Update Architecture And Provider Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md` if still referencing old behavior
- **Description**: Update documentation from `planner -> server_tools ->
  answer` to the active native workflow state architecture.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Docs describe `WorkflowState` as server-owned workflow glue.
  - Docs clarify `planned_answer` remains the public workflow contract.
  - Legacy `planned_tool_answer` references are removed or explicitly marked
    historical.
- **Validation**:
  - Documentation review.

## Sprint 8: Admin And Attempt Audit Integration

**Goal**: Make workflow state visible in the LLM attempt audit path without
exposing sensitive data.

**Demo/Validation**:

- Admin operators can inspect a turn and see the state chain around each
  attempt.
- Attempt detail shows linked workflow-state snapshots.
- Snapshot display is compact and redacted.

### Task 8.1: Add Admin Query Functions

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve/admin_operations/llm_attempt_audit.ex`
- **Description**: Load workflow-state snapshots for attempt detail and turn
  detail pages.
- **Dependencies**: Sprint 2 and Sprint 4.
- **Acceptance Criteria**:
  - Queries are tenant-scoped.
  - Attempt detail includes snapshots linked by `llm_attempt_id`.
  - Turn detail includes ordered snapshots by phase index and insertion time.
- **Validation**:
  - Admin operation tests.

### Task 8.2: Render Workflow State In Admin Attempt Path

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_audit_live.ex`
  - related HEEx/function components under `lib/chatbot_hub_ve_web/`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Add compact workflow-state timeline/details to the LLM
  attempt audit path.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - UI shows phase, phase index, round index, state hash, action, evidence
    status, candidate counts, limitations, and terminal reason.
  - UI does not render raw prompts, raw user messages, raw tool args/results,
    credentials, tokens, provider envelopes, or hidden reasoning.
  - Viewer role remains read-only.
- **Validation**:
  - LiveView tests.
  - Browser QA after Mix checks because this changes admin UI.

### Task 8.3: Add Audit Search/Filtering Where Useful

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - admin LiveView tests
- **Description**: Add minimal filtering by phase or state hash only if it is
  useful without expanding scope.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Operators can locate related snapshots for a failed attempt.
  - Scope stays focused; no broad analytics dashboard is added.
- **Validation**:
  - Admin tests.

## Sprint 9: Evaluation, Staging QA, And Rollout

**Goal**: Prove the new workflow state improves clarity without inflating prompt
cost or regressing answer quality.

**Demo/Validation**:

- Local tests pass.
- Evaluation runner compares attempt counts and prompt token estimates.
- Staging widget QA proves the admin audit path.

### Task 9.1: Add Evaluation Metrics For WorkflowState

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/*`
  - scoring/report modules as needed
- **Description**: Extend safe evaluation reports with workflow-state token and
  chain metrics.
- **Dependencies**: Sprints 4, 6, and 8.
- **Acceptance Criteria**:
  - Reports include workflow state layer token estimates per phase.
  - Reports compare prompt source-token totals before/after where the baseline
    is available.
  - Reports include tool round counts, terminal reason, and evidence status.
  - Reports do not print raw prompts or raw customer text.
- **Validation**:
  - Local evaluation dry run.

### Task 9.2: Run Focused Local Regression Suite

- **Location**: N/A.
- **Description**: Run focused tests before full precommit.
- **Dependencies**: All implementation sprints.
- **Acceptance Criteria**:
  - Focused runtime, prompt, snapshot, admin, and evaluation tests pass.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`

### Task 9.3: Run Project Gate And Browser QA

- **Location**: N/A.
- **Description**: Run the project quality gate and compact browser QA for the
  admin audit UI.
- **Dependencies**: Task 9.2.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - Browser QA confirms the admin attempt path renders workflow-state snapshots
    without layout breakage.
- **Validation**:
  - `mix precommit`
  - token-efficient browser QA against `http://localhost:4000`

### Task 9.4: Deploy And Run Capped Staging OpenRouter QA

- **Location**:
  - staging runbook
  - deployment notes
- **Description**: Deploy Phase 44 to staging and run a capped real OpenRouter
  widget QA that exercises at least one tool round and one final answer.
- **Dependencies**: Task 9.3.
- **Acceptance Criteria**:
  - Staging health passes.
  - Widget turn completes.
  - Admin attempt path shows linked workflow-state snapshots.
  - Prompt source-token totals are reviewed and recorded.
- **Validation**:
  - Staging health check.
  - One capped OpenRouter widget QA case.
  - Admin audit inspection.

### Task 9.5: Archive Plan And Mark Roadmap Complete

- **Location**:
  - `docs/next-integration-roadmap.md`
  - `docs/archive/phase-44-workflow-state-and-prompt-handoff-architecture-plan.md`
- **Description**: After implementation and staging QA, archive this plan and
  update roadmap completion notes.
- **Dependencies**: Task 9.4.
- **Acceptance Criteria**:
  - Roadmap marks Phase 44 complete only after QA.
  - Completion notes mention migration, workflow state snapshots, prompt
    consolidation, legacy path removal, admin audit UI, and validation.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Unit tests:
  - `WorkflowState` reducers, renderers, snapshots, hashes, truncation.
  - `PlannerDecision` schema parsing for `tool_objective` and `evidence_gap`.
  - Snapshot store tenant isolation and pruning.
- Runtime tests:
  - Native OpenRouter chain with one and multiple tool rounds.
  - Planner terminal fast paths.
  - Tool round limit behavior.
  - Final answer terminal state.
- Prompt tests:
  - Workflow-state layer appears only where useful.
  - Redundant handoff layers are removed or shrunk.
  - Static phase prompts keep their duty-specific guardrails.
  - Prompt manifests include workflow-state source-token estimates.
- Admin tests:
  - Attempt detail and turn detail show snapshot timelines.
  - Viewer role remains read-only.
  - Sensitive content is absent from rendered HTML.
- Evaluation:
  - Safe reports include token and workflow-state metrics.
  - Reports do not print raw prompts, raw customer text, tokens, or provider
    payloads.
- Final gates:
  - Focused `mix test` commands.
  - `mix precommit`.
  - Browser QA for admin UI.
  - Capped staging OpenRouter widget/admin audit QA.

## Potential Risks And Gotchas

- `WorkflowState` can become another prompt dump if renderers are not strictly
  phase-specific. Mitigation: renderer tests, character caps, prompt manifest
  token metrics, and removal of overlapping dynamic snippets.
- Removing the structured server-tools path could break local/fake provider
  tests that still use non-OpenRouter options. Mitigation: characterize first,
  then decide whether tests should use native mock options or whether a small
  fake-native compatibility path is needed.
- Planner schema changes can cause provider/schema compatibility failures.
  Mitigation: update strict schema tests, fake provider fixtures, structured
  output audits, and staging QA before rollout.
- Persisted snapshots could accidentally store sensitive data. Mitigation:
  allowlisted snapshot serialization, JSON sanitizer tests, tenant isolation
  tests, and admin rendering tests that assert forbidden strings are absent.
- Admin UI scope can grow. Mitigation: show only compact timeline and attempt
  detail data in Phase 44; defer analytics dashboards.
- Prompt trimming can remove guardrails that look redundant but matter in a
  phase-specific call. Mitigation: trim dynamic handoff duplication first, keep
  static role/safety contracts unless tests and QA justify removal.
- Multi-round loops can repeat tools if prior progress is not accumulated.
  Mitigation: reducer tests must prove prior tool progress survives into later
  tool and planner renderers.

## Rollback Plan

- If migration has deployed but runtime fails, keep the new table unused and
  disable snapshot creation while fixing runtime wiring.
- If prompt consolidation regresses behavior, keep `WorkflowState` snapshots
  but temporarily restore previous dynamic prompt snippets.
- If planner schema changes fail provider compatibility, revert schema additions
  while preserving server-owned workflow state fields derived from existing
  planner outputs.
- If admin UI leaks or renders poorly, hide the snapshot panel while keeping
  backend capture available for tests and later fix.
- If legacy path removal breaks production behavior, revert the removal commit
  only and keep Phase 44 state work behind the native path until tests are
  adjusted.

