# Phase 34: Chat Runtime Decomposition And Code Quality Gates

**Generated**: 2026-05-23
**Estimated Complexity**: High
**Status**: Completed and archived

## Overview

Phase 34 is a behavior-preserving maintainability phase. Phase 33 made the
planned-answer workflow, structured-output proof, provider routing, token audit,
and semantic answer-handling policy stable enough to address the next major
risk: `lib/chatbot_hub_ve/chat.ex` entered Phase 34 at about `4,041` lines and
mixed public context APIs, widget turn lifecycle, message persistence, planner
workflow orchestration, provider attempt handling, compaction, memory updates,
failure metadata, and admin/audit support.

The goal is not aesthetic line-count reduction. The goal is to make the chat
runtime easier to reason about, safer to change, and easier to test while
preserving tenant isolation, widget/API contracts, provider behavior, and
current staging behavior.

The updated `elixir-phoenix-production-engineering` skill is part of this
phase. Phase 34 uses its quality-gate policy explicitly:

- characterize behavior before extraction
- keep `ChatbotHubVe.Chat` as the public facade unless a task explicitly proves
  a safe public API change
- extract cohesive modules around stable runtime responsibilities
- make quality gates non-mutating and reviewable
- treat module/file size as a maintainability signal with ratcheted gates
- produce a Review Gate before final handoff

## Current Baseline

- `lib/chatbot_hub_ve/chat.ex`: entered Phase 34 at about `4,041` lines and is
  now about `893` lines after the store/lifecycle, planned workflow,
  attempt/workflow-step, compaction, memory, and legacy direct-runtime
  extractions. The chat facade is now below the skill's `> 1,500` line blocking
  threshold for new steady-state code.
- Other warning-level large files exist and should be tracked, but Phase 34
  focuses on the chat runtime first:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`: now about
    `1,467` lines after Sprint 10 extracted evaluation case planning and rubric
    helpers. It remains warning-level debt, but no longer needs a
    `quality.size` fail-threshold allowance.
  - `test/chatbot_hub_ve/chat_response_test.exs`: about `1,488` lines.
  - `lib/chatbot_hub_ve/admin_operations.ex`: about `1,226` lines.
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`: about `1,129`
    lines.
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`:
    about `1,036` lines.
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`: about `924` lines.
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`: about
    `846` lines.
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`: about `821`
    lines.
- Current `mix precommit` exists and passes, but it is weaker than the new
  mature-project quality policy:
  - Sprint 1 made it non-mutating with `format --check-formatted`
  - Sprint 1 kept `compile --warnings-as-errors`, `deps.unlock --unused`, and
    `test`
  - Sprint 1 added the supported local xref compile-dependency report:
    `xref graph --format stats --label compile-connected`
  - Sprint 1 added the no-dependency `quality.module_size` report
  - Credo, Sobelow, MixAudit, Dialyzer, and Doctor remain split between the
    report-first `quality.report` and slower `quality.full` gates so runtime
    decomposition is not mixed with broad dependency/tooling enforcement.

## Goals

- Add characterization coverage around the current chat runtime before moving
  responsibilities out of `chat.ex`.
- Extract cohesive runtime modules while keeping `ChatbotHubVe.Chat` as the
  stable public context boundary.
- Reduce `chat.ex` toward the quality-gate target in measured, reviewable
  increments.
- Improve `mix precommit` so local handoff uses non-mutating formatting checks
  and cross-reference warnings.
- Add a no-dependency module/file-size report or gate that can start as a
  warning and ratchet toward enforcement as `chat.ex` shrinks.
- Preserve widget contracts, admin audit behavior, provider attempt behavior,
  retry semantics, memory/compaction behavior, and tenant isolation.
- Remove genuinely unused legacy chat paths only after tests and runtime
  references prove they are not live tenant/widget behavior.

## Non-Goals

- Do not change the public widget protocol, route paths, SSE event shape,
  client-turn idempotency, or browser storage contracts.
- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior.
- Do not change provider routing defaults, model policy, structured-output
  schemas, prompt wording, or answer-quality policy unless a characterization
  test exposes a necessary compatibility fix.
- Do not add Credo, Dialyzer, Sobelow, Doctor, deps audit, Boundary, or other
  quality dependencies in the same sprint as runtime extraction. Tooling
  additions may be planned after the no-dependency gate is stable.
- Do not split generated Phoenix/auth files mechanically.
- Do not make database schema changes unless an implementation task proves they
  are required. None are expected.

## Public Contracts To Preserve

- `ChatbotHubVe.Chat` public functions used by controllers, workers, LiveViews,
  Mix tasks, evaluation tools, and tests.
- Widget APIs:
  - start/retry/run widget turn behavior
  - turn status and public status transitions
  - SSE/turn event names and payload shapes
  - retry behavior and deterministic failure messages
  - client-turn idempotency
- Persistence and audit:
  - tenant-scoped sessions/messages/turns/workflow steps
  - bounded redacted message storage
  - prompt manifests and safe structured-output proof
  - LLM attempt status, token, provider correlation, and failure metadata
  - usage event accounting
- LLM workflow:
  - planner-only answer path
  - planner plus deterministic tools plus final-answer path
  - provider fallback/retry behavior
  - no native provider tool-calling for correctness
  - no semantic regex filtering on final answer output
- Memory and compaction:
  - deterministic memory update semantics
  - summary compaction and local fallback behavior
  - prompt budget behavior

## Sprint 1: Quality Gate And Runtime Inventory

**Goal**: Establish a reliable, non-mutating quality baseline and a concrete
map of `chat.ex` responsibilities before extraction.

**Demo/Validation**:

- The project has a documented quality-gate baseline.
- `mix precommit` remains fast enough for local handoff and no longer mutates
  files.
- A size report identifies current oversized modules without immediately
  blocking Phase 34 work on pre-existing violations.

### Task 1.1: Capture Chat Runtime Responsibility Map

- **Location**:
  - `docs/phase-34-chat-runtime-decomposition-and-code-quality-gates-plan.md`
  - optional implementation notes under `docs/` if useful
- **Description**: Map current `chat.ex` responsibilities into planned module
  boundaries before moving code.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Public facade functions are listed by caller group.
  - Private responsibilities are grouped into turn lifecycle, message/session
    persistence, planned workflow, direct legacy workflow, compaction, memory,
    attempts, workflow steps, and failure metadata.
  - Each proposed extraction names the target module and behavior contract.
- **Validation**:
  - Documentation review.
  - `rg` call-site checks for `ChatbotHubVe.Chat.` public API usage.

### Task 1.2: Make `precommit` Non-Mutating And Add Xref

- **Location**:
  - `mix.exs`
  - `.formatter.exs`
  - tests not expected unless alias helper code is added
- **Description**: Update the existing `precommit` alias to match the skill's
  local handoff policy without adding new dependencies.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `precommit` uses `format --check-formatted`, not mutating `format`.
  - `precommit` keeps `compile --warnings-as-errors`.
  - `precommit` keeps `deps.unlock --unused`.
  - `precommit` adds the supported xref compile-dependency report for the local
    Elixir/Mix version.
  - `precommit` keeps `test`.
  - Documentation notes that developers should run `mix format` before
    `mix precommit` when editing files.
- **Validation**:
  - `mix format --check-formatted`
  - `mix compile --warnings-as-errors`
  - `mix xref warnings`
  - `mix precommit`

### Task 1.3: Add No-Dependency Size Report

- **Location**:
  - `lib/mix/tasks/quality.module_size.ex` or similarly named Mix task
  - `test/mix/tasks/quality_module_size_test.exs`
  - `mix.exs`
- **Description**: Add a local size report/gate that excludes generated,
  dependency, build, static, and vendored files.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Reports files over warning threshold, default `800` lines.
  - Reports files over failure threshold, default `1,500` lines.
  - Can run in warning/report mode for existing debt.
  - Can run in fail mode when the codebase is ready to ratchet.
  - Does not require new dependencies.
  - Documents temporary Phase 34 exception for `chat.ex` while it is actively
    decomposed.
- **Validation**:
  - Mix task tests.
  - `mix quality.module_size --warn 800 --fail 1500 --mode report`

### Task 1.4: Define Phase 34 Review Gate Checklist

- **Location**:
  - `docs/phase-34-chat-runtime-decomposition-and-code-quality-gates-plan.md`
  - optionally `docs/next-integration-roadmap.md`
- **Description**: Convert the skill Review Gate into a Phase 34 exit
  checklist.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - Checklist covers code patterns/efficiency, behavior alignment, tests,
    database safety, security/privacy, browser QA applicability, deployment,
    and observability.
  - Checklist includes explicit module/file-size status and remaining debt.
- **Validation**:
  - Documentation review.

### Sprint 1 Execution Notes

#### Runtime Responsibility Map

`ChatbotHubVe.Chat` remains the public facade for Phase 34. Callers should not
be moved directly to extracted modules unless a later phase intentionally
changes the public context contract.

- **Session API**:
  - public functions: `start_session/2`, `get_session/2`,
    `get_session_by_public_id/2`, `resume_session/3`,
    `resume_widget_session/3`, `close_session/2`
  - planned target: `ChatbotHubVe.Chat.SessionStore`
  - contract: tenant-scoped session lookup, origin-safe widget resume, active
    session validation, public-id collision retries, expiry policy
- **Message API**:
  - public functions: `append_user_message/4`, `append_assistant_message/4`,
    `list_recent_messages/3`
  - planned target: `ChatbotHubVe.Chat.MessageStore`
  - contract: bounded redacted storage, sequence allocation, safe metadata,
    retention timestamps, usage event accounting
- **Widget turn lifecycle**:
  - public functions: `start_widget_turn/4`, `retry_widget_turn/3`,
    `get_turn/2`, `get_turn_by_public_id/3`, `list_recent_turns/3`,
    `stream_widget_turn/1`, `run_widget_turn/3`
  - planned target: `ChatbotHubVe.Chat.TurnStore` plus
    `ChatbotHubVe.Chat.WidgetTurnRuntime`
  - contract: tenant isolation, client-turn idempotency, status/public-status
    transitions, SSE event payloads, retry metadata, deterministic failure
    messages
- **Planned answer workflow**:
  - private responsibilities: planner context, planner phase, planner-only
    fast path, deterministic server-side evidence gathering, final-answer phase
  - planned target: `ChatbotHubVe.Chat.PlannedWorkflowRuntime`
  - contract: structured-output contracts, provider fallback, tool evidence,
    workflow-step audit, token/correlation metadata
- **Attempt and workflow-step audit**:
  - private responsibilities: started/failed/succeeded attempts, structured
    contract metadata, workflow-step metadata filtering
  - planned target: `ChatbotHubVe.Chat.AttemptRuntime` and
    `ChatbotHubVe.Chat.WorkflowStepStore`
  - contract: safe provider diagnostics, no raw prompts/messages, tenant-scoped
    persistence, admin audit compatibility
- **Compaction and memory**:
  - public functions: `compact_session/3`, `get_current_summary/2`,
    `list_session_summaries/2`, `get_session_memory/2`,
    `get_or_create_session_memory/2`, `update_session_memory/5`,
    `repair_session_memory/2`
  - planned target: `ChatbotHubVe.Chat.CompactionRuntime` and existing
    `ChatbotHubVe.Chat.Memory`
  - contract: prompt-budget policy, LLM summary contract, local fallback,
    redacted summaries, bounded memory updates
- **Runtime helpers**:
  - private responsibilities: attribute access, retention settings, runtime
    warnings, failure metadata, prompt input hashing, tenant checks
  - planned target: small runtime support modules only when multiple extracted
    modules need the same helper
  - contract: preserve current behavior and avoid broad utility modules without
    a real shared boundary

#### Quality Gate Baseline

- `mix precommit` is non-mutating and runs:
  - `mix format --check-formatted`
  - `mix compile --warnings-as-errors`
  - `mix deps.unlock --unused`
  - `mix xref graph --format stats --label compile-connected`
  - `mix test`
- Developers should run `mix format` before `mix precommit` after editing code.
- `mix quality.module_size --mode report --warn 800 --fail 1500` is the
  report-only Phase 34 size gate. It intentionally reports existing large-file
  debt instead of blocking precommit while `chat.ex` is actively decomposed.

#### Phase 34 Review Gate Checklist

- Code patterns and efficiency: extracted modules have cohesive boundaries,
  avoid duplicated persistence rules, and do not add dependencies.
- Behavior alignment: `ChatbotHubVe.Chat` public API, widget contracts,
  provider routing, structured-output handling, and memory/compaction behavior
  are preserved.
- Tests: characterization tests exist before extraction, focused tests pass for
  touched boundaries, and `mix precommit` passes or has an exact blocker.
- Database safety: no migration is expected; any unexpected schema change must
  include lock/default/index and rollback review.
- Security/privacy: tenant scoping remains inside context/runtime functions; no
  provider keys, widget tokens, raw prompts, or raw customer messages are added
  to logs, telemetry, LiveView assigns, or errors.
- Browser/admin QA: required only when widget, HEEx, LiveView, or audit display
  code changes; otherwise existing controller/LiveView tests plus staging QA are
  sufficient.
- Deployment/observability: staging `/up`, running version, LLM attempt audit,
  workflow steps, token counts, and safe prompt manifests are checked after
  deploy.
- Module/file-size status: size report is included in handoff, with explicit
  remaining debt and next owner if any file remains over threshold.

## Sprint 2: Characterization Tests Before Extraction

**Goal**: Protect current behavior around the high-risk chat runtime paths
before moving code.

**Demo/Validation**:

- Tests prove the current behavior for widget turns, planned workflow, failure
  handling, memory, compaction, and audit metadata.
- Extraction sprints can rely on these tests as safety rails.

### Task 2.1: Characterize Widget Turn Lifecycle

- **Location**:
  - `test/chatbot_hub_ve/chat_turn_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/chat_stream_response_test.exs`
  - `lib/chatbot_hub_ve/chat.ex` only if minor test seam is needed
- **Description**: Add focused tests for queued/running/completed/failed turn
  transitions and SSE-visible events.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Start turn remains tenant-scoped and idempotent by `client_turn_id`.
  - Retry only works for retryable failed turns.
  - Public status transitions stay stable.
  - Completed turns append exactly one assistant message.
  - Failed turns do not append assistant messages.
- **Validation**:
  - Focused chat turn tests.

### Task 2.2: Characterize Planned-Answer Workflow

- **Location**:
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/llm/attempts_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Lock planner-only, planner/evidence/final-answer, provider
  failure, and structured contract failure behavior.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Planner-only greeting has one planner attempt and skipped answer step.
  - Catalog request has planner attempt, tool step, and final-answer attempt.
  - Tool evidence count, prompt manifests, strict proof, and token columns
    remain auditable.
  - Provider/runtime failures stay separate from structural contract failures.
- **Validation**:
  - Focused workflow and admin audit tests.

### Task 2.3: Characterize Memory And Compaction

- **Location**:
  - `test/chatbot_hub_ve/chat/memory_test.exs`
  - `test/chatbot_hub_ve/chat/local_compactor_test.exs`
  - `test/chatbot_hub_ve/chat/compaction_policy_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Protect deterministic memory updates, summary compaction,
  prompt budget behavior, and local compaction fallback.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Memory update remains bounded and tenant/session scoped.
  - Recent transcript and memory dedupe from Phase 33 Sprint 8 remains stable.
  - Compaction attempts record success/failure metadata safely.
  - Provider compaction failures fall back only where currently intended.
- **Validation**:
  - Focused memory and compaction tests.

### Task 2.4: Characterize Security And Tenant Scoping

- **Location**:
  - `test/chatbot_hub_ve/chat_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Add tests that would fail if extraction accidentally weakens
  tenant ownership, token redaction, or admin-safe metadata.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Tenant A cannot read, mutate, retry, or list Tenant B sessions/turns.
  - Raw widget/admin/integration tokens are not stored in message, turn,
    attempt, prompt manifest, or admin-rendered metadata.
  - Prompt manifests remain safe bounded context, not raw prompt dumps.
- **Validation**:
  - Focused security regression tests.

## Sprint 3: Extract Session, Message, And Turn Stores

**Goal**: Move persistence-heavy CRUD and lifecycle operations out of
`chat.ex` without changing the public `ChatbotHubVe.Chat` facade.

**Demo/Validation**:

- Public callers still use `ChatbotHubVe.Chat`.
- Extracted modules own clear data access responsibilities with tenant-scoped
  functions and focused tests.

### Task 3.1: Extract Session Store

- **Location**:
  - new `lib/chatbot_hub_ve/chat/session_store.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
- **Description**: Move start/resume/close/get session logic into a focused
  tenant-scoped module.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Existing public `Chat.start_session/2`, `get_session/2`,
    `get_session_by_public_id/2`, `resume_session/3`,
    `resume_widget_session/3`, and `close_session/2` behavior is unchanged.
  - Collision retry behavior is preserved.
  - Session metadata remains sanitized.
- **Validation**:
  - Session tests.
  - `mix test test/chatbot_hub_ve/chat_test.exs`

### Task 3.2: Extract Message Store

- **Location**:
  - new `lib/chatbot_hub_ve/chat/message_store.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Move user/assistant message validation, append, sequencing,
  recent listing, and safe metadata handling into a focused module.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Message sequence behavior remains stable.
  - Redaction and metadata sanitization remain unchanged.
  - Usage message accounting remains exactly once.
  - Public facade delegates but does not expose new persistence internals.
- **Validation**:
  - Message and response tests.

### Task 3.3: Extract Turn Store And Lifecycle

- **Location**:
  - new `lib/chatbot_hub_ve/chat/turn_store.ex`
  - new `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Move turn lookup, creation/idempotency, running/completed/
  failed transitions, public status updates, and retry reset logic into focused
  modules.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Turn state transitions and broadcasts remain stable.
  - Retry count and failure metadata reset behavior remains stable.
  - Tenant scoping is enforced inside the extracted modules.
- **Validation**:
  - Turn lifecycle tests.

### Sprint 3 Execution Notes

- `ChatbotHubVe.Chat.SessionStore` owns tenant-scoped session start/resume/get
  and close behavior.
- `ChatbotHubVe.Chat.MessageStore` owns bounded user/assistant message
  persistence, sequencing, validation, redaction, and message usage accounting.
- `ChatbotHubVe.Chat.WorkflowStepStore` owns tenant-scoped workflow-step
  listing and status transitions used by the audit UI.
- `ChatbotHubVe.Chat.TurnStore` now owns widget turn lookup, creation,
  idempotency by `client_turn_id`, listing, retry entrypoints, safe turn
  metadata, user-message creation, and durable job enqueueing.
- `ChatbotHubVe.Chat.TurnLifecycle` now owns tenant-scoped running/completed/
  failed/requeued turn state transitions and public failure metadata.
- `ChatbotHubVe.Chat` remains the public facade and keeps widget orchestration,
  SSE event broadcasting, and planned-answer runtime coordination.
- Added characterization coverage for cross-tenant widget turn access and retry
  failure-metadata reset behavior before extraction.
- `chat.ex` is now about `3,276` lines, down from the Phase 34 starting point
  of about `4,041`.

## Sprint 4: Extract Planned Workflow Runtime

**Goal**: Move planner/evidence/final-answer orchestration out of `chat.ex`
while preserving the exact backend behavior used by the widget.

**Demo/Validation**:

- Planned workflow can be tested as a focused runtime module.
- `chat.ex` delegates orchestration instead of owning every step.

### Task 4.1: Extract Planner Phase Runner

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - planner/workflow tests
- **Description**: Move planner prompt construction, attempt creation,
  provider call, strict decision parsing, and planner-only answer handling into
  a focused runtime module.
- **Dependencies**: Sprints 2-3.
- **Acceptance Criteria**:
  - Planner-only turn behavior remains unchanged.
  - Planner failures preserve attempt and workflow-step metadata.
  - Planner decision output remains the same map/struct shape used downstream.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - planner decision tests.

### Task 4.2: Extract Evidence Phase Runner

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/evidence_phase.ex`
  - existing `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - evidence/workflow tests
- **Description**: Move deterministic server evidence execution and workflow
  step recording into a focused module.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Tool evidence contents remain unchanged for equivalent inputs.
  - Tool progress events and public status remain stable.
  - Tool failures remain deterministic and auditable.
- **Validation**:
  - Evidence builder and chat response tests.

### Task 4.3: Extract Final Answer Phase Runner

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - final-answer workflow tests
- **Description**: Move final-answer prompt assembly, attempt execution,
  structured answer normalization, assistant message append, grounding metadata,
  and memory update trigger into a focused module.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Final answer attempts keep strict proof and safe diagnostics.
  - Selected product card metadata remains server-validated.
  - Assistant message append and memory update remain exactly once.
  - No semantic regex filtering is reintroduced.
- **Validation**:
  - Recommendation presentation tests.
  - Chat response tests.
  - Admin audit tests.

### Task 4.4: Introduce Planned Workflow Coordinator

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - workflow tests
- **Description**: Compose planner, evidence, and final-answer phases behind a
  single runtime entrypoint used by sync and widget flows.
- **Dependencies**: Tasks 4.1-4.3.
- **Acceptance Criteria**:
  - Sync `respond_to_user_message` and async widget turn behavior stay aligned.
  - Retry/failure behavior stays stable.
  - `chat.ex` owns public facade routing but not phase internals.
- **Validation**:
  - Full focused chat workflow tests.

### Sprint 4 Execution Notes

#### Task 4.1: Planner Phase Runner

- Added `ChatbotHubVe.Chat.Runtime.PlannerPhase` as the owner for planner phase
  execution, strict planner decision parsing, planner workflow-step
  success/failure recording, and planner-only answer completion.
- `ChatbotHubVe.Chat` still builds the planner context and prompt, then
  delegates planner execution through explicit runtime operations. This keeps
  public context behavior stable while Sprint 5 extracts the shared attempt and
  workflow-step plumbing.
- Planner-only fast paths keep the existing skipped answer workflow step,
  planner attempt reuse, assistant message append, and memory update behavior.
- Added focused runtime coverage for planner fast-path delegation and
  non-fast-path continuation, while preserving existing end-to-end planned
  workflow tests.

#### Tasks 4.2-4.4: Evidence, Final Answer, And Coordinator

- Added `ChatbotHubVe.Chat.Runtime.EvidencePhase` for deterministic server-side
  evidence execution, tool workflow-step metadata, tool progress notification,
  and planner-not-required skip handling.
- Added `ChatbotHubVe.Chat.Runtime.FinalAnswerPhase` for final prompt
  decoration, strict answer response handling, assistant message append,
  retrieval trace completion, memory update triggering, and final answer
  workflow-step completion/failure.
- Added `ChatbotHubVe.Chat.Runtime.PlannedWorkflow` as the single coordinator
  for planner context preparation, planner prompt construction, planner-only
  fast paths, evidence execution, final prompt construction, and final answer
  execution.
- `ChatbotHubVe.Chat` now delegates planned workflow orchestration through
  explicit runtime operations while still owning the public facade and shared
  low-level provider/attempt helpers that Sprint 5 will extract.

## Sprint 5: Extract Attempts, Workflow Steps, And Failure Metadata

**Goal**: Move audit/attempt plumbing out of `chat.ex` so workflow modules can
record consistent safe diagnostics without duplicating metadata rules.

**Demo/Validation**:

- Attempt metadata and workflow-step rows remain stable before/after
  extraction.
- Admin audit tests still pass.

### Task 5.1: Extract Attempt Runner Boundary

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - attempt tests
- **Description**: Centralize provider request execution, attempt start/success
  /failure marking, token metadata, route fallback, and safe error mapping.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Attempt rows are byte-for-byte equivalent where practical for the same fake
    provider scenario.
  - Provider fallback behavior stays stable.
  - Safe structured-output proof remains present.
- **Validation**:
  - Attempt tests.
  - Chat response tests.

### Task 5.2: Extract Workflow Step Recorder

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/workflow_step_recorder.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - workflow/admin tests
- **Description**: Centralize workflow step creation, status updates, skip
  labels, token/latency display metadata, and phase outcomes.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Planner-only skipped answer steps still do not duplicate token/latency.
  - Tool, planner, and answer steps keep existing sequence/order.
  - Admin audit display remains stable.
- **Validation**:
  - Admin chat audit LiveView tests.

### Task 5.3: Extract Failure Metadata And Public Error Mapping

- **Location**:
  - new `lib/chatbot_hub_ve/chat/runtime/failure_metadata.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - failure tests
- **Description**: Move turn failure metadata, public status/error mapping,
  retryable labels, and sanitized diagnostics into a focused module.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Public widget failure behavior remains stable.
  - Admin diagnostics remain safe and useful.
  - No raw provider response, prompt, token, or customer message is persisted.
- **Validation**:
  - Chat turn and admin audit tests.

### Sprint 5 Execution Notes

- Added `ChatbotHubVe.Chat.Runtime.AttemptRunner` for provider route
  candidates, OpenRouter budget checks, Cerebras/OpenRouter capacity and pacing,
  fallback execution, started attempts, failed route/configuration attempts,
  and compaction attempt metadata.
- Added `ChatbotHubVe.Chat.Runtime.WorkflowStepRecorder` as the runtime wrapper
  around tenant-scoped workflow-step audit rows.
- Added `ChatbotHubVe.Chat.Runtime.FailureMetadata` for widget turn failure
  mapping and public compaction failure mapping.
- `ChatbotHubVe.Chat` and the planned workflow runtime modules now call these
  runtime boundaries instead of owning provider attempt and workflow-step
  plumbing directly.

## Sprint 6: Extract Compaction And Memory Orchestration

**Goal**: Move high-level compaction and memory orchestration out of `chat.ex`
while keeping existing focused modules such as `Memory`, `LocalCompactor`,
`CompactionPolicy`, and prompt builders intact.

**Demo/Validation**:

- Context compaction and memory repair/update behavior is testable without
  reading the full chat facade.

### Task 6.1: Extract Compaction Coordinator

- **Location**:
  - new `lib/chatbot_hub_ve/chat/compaction_coordinator.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - compaction tests
- **Description**: Move `compact_session` orchestration, provider compaction
  attempts, local fallback, and summary persistence into a focused module.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Public `Chat.compact_session/3` behavior remains unchanged.
  - Attempt metadata and failure handling remain safe.
  - Local fallback behavior remains stable.
- **Validation**:
  - Compaction tests.

### Task 6.2: Extract Memory Coordinator

- **Location**:
  - new `lib/chatbot_hub_ve/chat/memory_coordinator.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - memory tests
- **Description**: Move get/create/update/repair session memory orchestration
  out of `chat.ex` while leaving pure memory logic in `Memory`.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Public memory APIs remain stable.
  - Repair uses retained messages and retrieval traces as before.
  - Tenant scoping remains enforced in context/query functions.
- **Validation**:
  - Memory tests.
  - Chat response tests that inspect memory in subsequent prompts.

### Sprint 6 Execution Notes

- Added `ChatbotHubVe.Chat.CompactionCoordinator` for public
  `compact_session/3`, prompt-window compaction decisions, provider/local
  summary generation, summary validation, LLM/local fallback, workflow-step
  metadata, and summary persistence.
- Added `ChatbotHubVe.Chat.MemoryCoordinator` for public memory
  get/create/update/repair behavior plus runtime warning conversion for
  best-effort memory updates.
- `ChatbotHubVe.Chat` remains the public facade for summaries and memory APIs,
  but no longer owns the orchestration internals.
- `lib/chatbot_hub_ve/chat.ex` is now under the Phase 34 module-size target;
  remaining oversized files are outside the chat facade and should be handled by
  later targeted phases or ratcheted quality gates.

## Sprint 7: Legacy Path Audit And Removal

**Goal**: Remove genuinely unused compatibility branches only after the
characterization suite and call-site audit prove they are not part of live
tenant/widget behavior.

**Demo/Validation**:

- The codebase has fewer legacy branches without changing supported runtime
  behavior.

### Task 7.1: Audit Legacy Direct/Planned-Tool Paths

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - runtime modules extracted in Sprints 3-6
  - evaluator and Mix task call sites
  - tenant/widget settings code
- **Description**: Identify compatibility paths that survived earlier phases:
  legacy direct-answer branches, planned-tool aliases, evaluator-only modes, or
  migration fallback code.
- **Dependencies**: Sprints 2-6.
- **Acceptance Criteria**:
  - Every candidate removal has call-site evidence.
  - Historical audit/admin compatibility is considered.
  - Live tenant/widget settings are confirmed to use the supported planned
    workflow.
- **Validation**:
  - `rg` call-site report.
  - Focused tests for settings/workflow selection.

### Task 7.2: Remove Or Isolate Dead Branches

- **Location**:
  - runtime modules extracted in Sprints 3-6
  - `lib/chatbot_hub_ve/chat.ex`
  - tests affected by removed paths
- **Description**: Remove dead code or isolate compatibility code behind
  clearly named private modules when removal would risk historical audit reads.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - No supported widget/admin/API path depends on removed code.
  - Tests prove current planned workflow behavior remains.
  - Removed behavior is mentioned in docs if it affects operators.
- **Validation**:
  - Focused workflow tests.
  - `mix precommit`.

### Task 7.3: Ratchet Size Gate

- **Location**:
  - `mix.exs`
  - size task/tests
  - docs
- **Description**: Move the module-size gate from report-only toward
  enforcement once `chat.ex` is below the agreed threshold or has a documented
  temporary exception.
- **Dependencies**: Tasks 7.1-7.2.
- **Acceptance Criteria**:
  - `chat.ex` has a substantial measured reduction.
  - Remaining files over warning/failure thresholds are documented with an owner
    phase or explicit exception.
  - `precommit` or `quality.full` includes the appropriate size check mode.
- **Validation**:
  - Size gate command.
  - `mix precommit`.

### Sprint 7 Execution Notes

- Call-site audit:
  - Live widget settings expose only `planned_answer`; `planned_tool_answer`
    and `direct_answer` are rejected by widget settings validation.
  - Evaluator/Mix task workflow-comparison inputs still accept legacy names, but
    normalize them to `planned_answer` before cases execute.
  - Historical admin/audit reads use persisted workflow metadata and are not
    dependent on direct-answer runtime branches.
  - The public `ChatbotHubVe.Chat.respond_to_user_message/4` and streaming
    helpers still have characterization coverage for older non-widget callers
    that pass no workflow contract.
- Isolated the remaining one-step direct/provider tool-loop compatibility path
  in `ChatbotHubVe.Chat.Runtime.LegacyDirectWorkflow`.
- Removed explicit `direct_answer` and `planned_tool_answer` clauses from
  `ChatbotHubVe.Chat.Workflow`; unsupported contracts still normalize through
  the single `planned_answer` fallback.
- Ratcheted `mix quality.size` to fail mode with one documented allowance:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`.
- Added `mix quality.size` to `mix precommit`, so new over-1,500-line files now
  block local handoff unless they are deliberately documented.
- Size status after Sprint 7:
  - `lib/chatbot_hub_ve/chat.ex`: `893` lines.
  - `lib/chatbot_hub_ve/chat/runtime/legacy_direct_workflow.ex`: `568` lines.
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`: `1,866` lines,
    allowed temporarily for a later operations/evaluator decomposition phase.
- Focused validation:
  - `mix test test/mix/tasks/quality_module_size_test.exs`
  - `mix test test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/widget_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs`
  - `mix quality.size`

## Sprint 8: Final Review, Browser/Admin Smoke, And Staging Handoff

**Goal**: Prove the refactor preserved runtime behavior and leave staging ready
for manual live-widget QA.

**Demo/Validation**:

- `chat.ex` is materially smaller and delegates to focused modules.
- Full quality gate passes.
- Staging smoke and admin audit checks confirm behavior preservation.

### Task 8.1: Run Phase 34 Review Gate

- **Location**:
  - final implementation diff
  - docs
- **Description**: Apply the skill Review Gate to the completed refactor.
- **Dependencies**: Sprints 1-7.
- **Acceptance Criteria**:
  - Code patterns and efficiency: PASS or specific remediation.
  - Behavior and goal alignment: PASS.
  - Tests context: PASS with named commands.
  - Database/data safety: PASS or not applicable.
  - Security/privacy: PASS.
  - Browser QA: PASS/not applicable with reason.
  - Deployment/observability: PASS.
  - Module/file-size status is explicit.
- **Validation**:
  - Review Gate summary.

### Task 8.2: Run Focused Browser/Admin Smoke If UI-Audit Surfaces Changed

- **Location**:
  - admin chat session/turn audit pages
  - widget turn path if touched
- **Description**: Run compact browser QA only if HEEx/LiveView/widget surfaces
  change or if admin audit data presentation changes.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Admin chat session/turn pages still render attempts, workflow steps,
    prompt manifests, and safe diagnostics.
  - Widget can complete a planner-only greeting and planned catalog turn in
    staging or fake/local mode as appropriate.
- **Validation**:
  - Project-native LiveView tests.
  - Token-efficient browser smoke only if browser-facing code changed.

### Task 8.3: Deploy Staging And Handoff Manual QA

- **Location**:
  - staging environment
  - `docs/deployment/staging-runbook.md`
- **Description**: Deploy after successful checks and provide the user a clear
  manual QA scope.
- **Dependencies**: Tasks 8.1-8.2.
- **Acceptance Criteria**:
  - Staging `/up` is healthy.
  - Running staging version matches the Phase 34 commit.
  - Manual QA scope includes:
    - one simple planner-only greeting
    - one planned catalog/evidence/final-answer turn
    - one retry/failure observation only if a controlled failure test is needed
  - Any raw-port deploy limitation is documented if encountered again.
- **Validation**:
  - Staging health check.
  - Safe admin audit spot-check.

### Sprint 8 Execution Notes

- Staging checkpoint `2213dc4` deployed cleanly and `/up` returned healthy.
- Real widget-turn QA on Cerebras passed the expected two-turn flow:
  planner-only greeting, then planned catalog/evidence/final-answer turn.
- Real widget-turn QA on OpenRouter initially failed on the planner attempt with
  `structured_contract_failure` / `missing_message_content` even though strict
  structured output was requested and the provider returned HTTP 200.
- A staging structured-output probe proved the same OpenRouter model and schema
  returned valid strict JSON when the request sent `reasoning: false`.
- Follow-up patch: OpenRouter route attrs now explicitly set
  `reasoning: false` for strict structured-output compatibility; Cerebras keeps
  its existing reasoning path.
- Focused validation for the follow-up patch:
  - `mix test test/chatbot_hub_ve/llm/route_catalog_test.exs test/chatbot_hub_ve/widget_test.exs test/chatbot_hub_ve/llm/structured_output_contract_test.exs test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- Full local handoff validation passed with `mix precommit`.

## Sprint 9: Report-First Quality Tooling Baseline

**Goal**: Add the first practical optional quality tooling layer without making
large legacy debt block the ongoing runtime decomposition.

**Demo/Validation**:

- `mix precommit` remains the fast local handoff gate.
- `quality.full` exists as an explicit report-first quality command.
- Credo, Sobelow, and MixAudit run from local aliases with configured
  dev/test-only dependencies.
- Existing findings are visible in one command without making the fast
  `precommit` gate fail on historical debt.
- Dialyxir and Doctor remain planned for a later slower gate after the major
  chat runtime boundaries stabilize.

### Task 9.1: Add Quality Tool Dependencies

- **Location**:
  - `mix.exs`
  - `mix.lock`
- **Description**: Add the first quality tool slice as dev/test-only,
  non-runtime dependencies.
- **Dependencies**: Sprint 1 quality gate baseline.
- **Acceptance Criteria**:
  - `credo` is available for static analysis and style/complexity review.
  - `sobelow` is available for Phoenix security scanning.
  - `mix_audit` is available for dependency vulnerability scanning.
  - Dependencies are not included at runtime.
  - `dialyxir` and `doctor` are intentionally not added in this sprint.
- **Validation**:
  - `mix deps.get`
  - `mix deps.compile`

### Task 9.2: Add Report-Oriented Quality Aliases

- **Location**:
  - `mix.exs`
  - `lib/mix/tasks/quality.baseline.ex`
  - `test/mix/tasks/quality_baseline_test.exs`
  - optional tool config files if the default checks are too noisy
- **Description**: Add aliases that expose the tools without moving them into
  the fast `precommit` path yet.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - `quality.credo` runs Credo in strict mode.
  - `quality.security` runs Sobelow with an explicit exit threshold.
  - `quality.deps` runs dependency audit.
  - `quality.report` runs size, dependency audit, security scan, and Credo in
    report mode, preserving each tool's exit status in output without failing
    the aggregate command on pre-existing debt.
  - `quality.full` points at the current report gate and can be ratcheted to
    fail mode later.
  - `precommit` remains focused and fast.
- **Validation**:
  - `mix quality.credo`
  - `mix quality.security`
  - `mix quality.deps`
  - `mix quality.report`

### Task 9.3: Record Baseline And Ratchet Policy

- **Location**:
  - `docs/phase-34-chat-runtime-decomposition-and-code-quality-gates-plan.md`
- **Description**: Record which tools are enforced now, which are report-only,
  and when the team should move them into `precommit` or CI.
- **Dependencies**: Tasks 9.1-9.2.
- **Acceptance Criteria**:
  - Existing large-file debt remains tracked by `quality.size`.
  - Credo/Sobelow/MixAudit findings are either clean or documented as follow-up
    debt with an owner sprint.
  - Dialyxir/Doctor are explicitly assigned to the later quality gate sprint.
- **Validation**:
  - Documentation review.

### Sprint 9 Execution Notes

- Added dev/test-only `credo`, `sobelow`, and `mix_audit` dependencies.
- Added strict individual aliases:
  - `mix quality.credo`
  - `mix quality.security`
  - `mix quality.deps`
- Added `mix quality.report` and `mix quality.full` through
  `quality.baseline --mode report`, so the broader gate records existing
  findings without blocking ordinary Phase 34 work.
- Dependency audit immediately found patchable advisories in locked runtime
  dependencies. This sprint updated:
  - `bandit` from `1.11.0` to `1.11.1`
  - `cowboy` from `2.14.2` to `2.15.0`
  - `cowlib` from `2.16.0` to `2.16.1`
  - `plug` from `1.19.1` to `1.19.2`
  - `postgrex` from `0.22.1` to `0.22.2`
  - transitive `db_connection` and `telemetry` patch versions
- Remaining dependency-audit baseline:
  - `cowlib 2.16.1` still has a low-severity advisory with no patched version
    published.
  - `decimal 2.4.1` has a moderate advisory patched by `decimal 3.0.0`, but
    the current dependency graph keeps it on `2.x` through
    `bumblebee -> progress_bar ~> 3.0 -> decimal ~> 2.0`.
- Remaining Sobelow baseline should be handled in a focused security hardening
  follow-up:
  - Content-Security-Policy for browser/admin routes.
  - secure browser headers for the widget frame pipeline.
  - review of dynamic file send/read/write findings in admin/evaluation code.
- Remaining Credo baseline is broad legacy maintainability debt. It should be
  reduced by the decomposition sprints instead of mass-edited mechanically.
- `mix quality.report` is confirmed to exit successfully in report mode while
  preserving the failing child command statuses for review.
- Sprint 10 verification pass kept the fast report suite behavior intact:
  `mix quality.report` exits successfully in report mode with size passing and
  existing dependency-audit, Sobelow, and Credo child failures recorded.

## Sprint 10: Slow Quality Gate Ratchet After Decomposition

**Goal**: Add slower, stricter tools only after the main chat runtime extraction
reduces legacy noise enough for the findings to be actionable.

**Recommended Timing**: After planned workflow runtime, attempt/failure
metadata runtime, and compaction/memory orchestration are extracted.

### Task 10.1: Add Dialyzer Baseline

- **Location**:
  - `mix.exs`
  - `mix.lock`
  - optional `.dialyzer_ignore.exs`
- **Description**: Add `dialyxir` and build a documented PLT/type baseline.
- **Acceptance Criteria**:
  - Dialyzer runs in `quality.full` or CI, not fast `precommit`.
  - Any ignores are narrow, justified, and reviewed.
  - Public extracted runtime modules have enough specs to make results useful.
- **Validation**:
  - `mix dialyzer`

### Task 10.2: Add Documentation/Spec Coverage Gate

- **Location**:
  - `mix.exs`
  - `.doctor.exs`
- **Description**: Add `doctor` once public module boundaries are stable enough
  that missing-doc/spec findings are useful rather than churn.
- **Acceptance Criteria**:
  - Public context/domain modules have useful `@doc`/`@spec`.
  - Internal private helpers are not forced into noisy docs.
  - `doctor --raise` is reserved for `quality.full` or CI until clean.
- **Validation**:
  - `mix doctor --raise`

### Task 10.3: Ratchet Size And Optional Tools Into CI

- **Location**:
  - `mix.exs`
  - CI/deployment docs if present
- **Description**: Move report-only checks toward blocking mode after existing
  debt is reduced or explicitly waived.
- **Acceptance Criteria**:
  - `quality.size` remains in fail mode and the temporary evaluator allowance
    is removed after `assistant_evaluation.ex` is decomposed below the active
    threshold.
  - `credo --strict`, `sobelow`, `deps.audit`, `dialyzer`, and
    `doctor --raise` are assigned to either fast handoff or slower CI with clear
    expected runtime.
- **Validation**:
  - `mix quality.full`

### Sprint 10 Execution Notes

- Added dev/test-only slow-gate dependencies:
  - `dialyxir ~> 1.4`
  - `doctor ~> 0.22.0`
- Doctor `0.23.0` was intentionally not used because it requires Decimal 3.x,
  while the current ML/RAG dependency graph still keeps the app on Decimal 2.x.
- Added slow report aliases:
  - `mix quality.dialyzer`
  - `mix quality.docs`
  - `mix quality.full`
- `mix quality.report` remains the fast report suite: size, dependency audit,
  Sobelow, and Credo.
- `mix quality.full` now runs the fast report suite plus Dialyzer and Doctor in
  report mode through `quality.baseline --mode report --suite full`.
- Added Dialyzer PLT config for `:mix` and `:ex_unit`, reducing first-run
  baseline noise from `97` findings to `28` findings.
- Doctor baseline currently fails as expected on historical doc/spec coverage:
  about `10.7%` total doc coverage, `19.3%` moduledoc coverage, and `8.8%`
  spec coverage.
- Fixed the documented `assistant_evaluation.ex` size debt enough to remove the
  `quality.size` allowance:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`: `1,467` lines.
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/cases.ex`: `377`
    lines.
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/rubric.ex`: `51`
    lines.
- `mix quality.size` now runs with no `--allow-over` path and reports zero
  failures.
- Validation completed:
  - `mix test test/mix/tasks/quality_baseline_test.exs test/mix/tasks/quality_module_size_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs`
  - `mix quality.size`
  - `mix quality.report`
  - `mix quality.docs` baseline captured expected historical doc/spec failures.
  - `mix quality.dialyzer` baseline captured `28` existing findings.
  - `mix quality.full` exits successfully in report mode while preserving child
    statuses.
  - `mix precommit`

## Sprint 11: OpenRouter Reasoning With Strict Structured Outputs

**Goal**: Restore OpenRouter reasoning for the production route while keeping
the strict structured-output guarantees required by the planner and final answer
contracts.

**Reason**: OpenRouter is the intended primary production provider. Sprint 8
temporarily disabled OpenRouter reasoning because staging proved the current
request shape returned HTTP 200 with `missing_message_content` when strict
structured output and reasoning were both enabled. That is an availability
workaround, not the desired production end state.

**Reference Context**:

- OpenRouter structured outputs use `response_format` with `type:
  json_schema`.
- OpenRouter reasoning is controlled with the request-level `reasoning`
  parameter, and reasoning details can appear separately from final content.
- The production route is only green when both are proven together on the
  exact widget-turn workflow, not only in isolated provider probes.

### Task 11.1: Build Provider Compatibility Probe Matrix

- **Location**:
  - `lib/chatbot_hub_ve/operations/structured_output_probe.ex`
  - `lib/mix/tasks/assistant.structured_probe.ex`
  - docs/runbook notes
- **Description**: Extend the existing probe so it can test OpenRouter strict
  structured output with reasoning variants against planner and final-answer
  schemas.
- **Acceptance Criteria**:
  - Probe covers OpenRouter `openai/gpt-oss-120b` with:
    - strict planner schema
    - strict final-answer schema
    - reasoning disabled
    - reasoning enabled with `exclude: true`
    - reasoning effort levels supported by the model/provider
  - Probe captures safe diagnostics for:
    - `message.content`
    - `message.reasoning`
    - `message.reasoning_details`
    - finish reason
    - selected OpenRouter provider/model
    - strict schema proof metadata
  - No raw prompts, raw provider bodies, or reasoning text are persisted.
- **Validation**:
  - Focused probe tests.
  - Staging probe against OpenRouter paid route.

### Task 11.2: Replace Hard-Coded OpenRouter Reasoning Disable With Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - OpenRouter request builder/contract metadata
  - tests around widget route attrs and strict contract metadata
- **Description**: Replace the temporary `reasoning: false` route default with
  an explicit compatibility policy that can enable reasoning only for
  provider/model/schema combinations proven by Task 11.1.
- **Acceptance Criteria**:
  - OpenRouter route attrs no longer hide the production requirement behind an
    unconditional `reasoning: false`.
  - Attempts record whether reasoning was enabled by policy, disabled by
    policy, or disabled by fallback.
  - The admin audit remains clear when strict output is requested and reasoning
    is enabled.
  - If a provider returns `missing_message_content` with reasoning enabled, the
    failure is classified with enough safe diagnostics to distinguish provider
    incompatibility from app parsing bugs.
- **Validation**:
  - Route catalog tests.
  - Request builder tests.
  - Structured contract tests.

### Task 11.3: Add Controlled Degradation Only After Audit Proof

- **Location**:
  - OpenRouter provider runtime
  - planned workflow attempt runner
  - admin attempt diagnostics
- **Description**: If OpenRouter intermittently fails strict output with
  reasoning enabled, allow one audited fallback to strict output without
  reasoning only when the failure category proves content was missing because of
  provider behavior.
- **Acceptance Criteria**:
  - Fallback never invents an answer from reasoning text.
  - Fallback is visible in attempt metadata and admin audit.
  - Production QA can distinguish "reasoning path passed" from "degraded to
    strict no-reasoning path".
  - The production-green target remains a passing reasoning-enabled path.
- **Validation**:
  - Provider failure tests.
  - Admin diagnostics tests.

### Task 11.4: Production-Green Staging QA

- **Location**:
  - staging widget QA
  - admin attempt audit
- **Description**: Run the exact two-turn live-widget QA on OpenRouter after the
  policy work is in place.
- **Acceptance Criteria**:
  - Turn 1: simple greeting completes planner-only.
  - Turn 2: catalog/evidence question completes planner/tool/final-answer.
  - OpenRouter attempts show:
    - `response_format_sent=true`
    - strict schema metadata present
    - `reasoning_enabled=true` for the production path
    - no `contract_failure`
  - If the provider cannot satisfy strict structured output with reasoning,
    the route is not marked production-green and the blocker is documented with
    provider-safe diagnostics.
- **Validation**:
  - Two-turn OpenRouter staging QA.
  - Focused Cerebras parity smoke only if shared runtime code changed.

### Sprint 11 Execution Notes

- Restored paid OpenRouter production routes to the request-level reasoning
  policy instead of the Sprint 8 unconditional `reasoning: false` workaround.
  Free OpenRouter compatibility routes still disable reasoning explicitly
  because they remain compatibility-only/live-QA routes.
- Staging probes showed OpenRouter `openai/gpt-oss-120b` is strict-schema
  compatible for the planner with `reasoning.effort=low`, while planner
  `medium` returned a valid JSON object with an invalid shape. The paid
  `gpt-oss-120b` route therefore records
  `reasoning_policy=openrouter_gpt_oss_planner_low` and applies a planner-only
  effort override to `low`; final-answer effort still follows the planner's
  recommendation.
- Follow-up staging QA proved reasoning effort alone was not enough. Generic
  OpenRouter `sort=throughput` routing selected backend endpoints that reported
  `response_format` and `structured_outputs` support but did not reliably
  enforce the full planner schema. The paid `openai/gpt-oss-120b` route now uses
  a vetted provider order with fallbacks (`cerebras`, `deepinfra`, `groq`) and a
  non-blocking preferred throughput floor instead of generic throughput sorting.
  The OpenRouter request builder also sends the same portable schema shape used
  for direct Cerebras by removing provider-rejected schema keywords such as
  `maxItems`; application-side contract validators still enforce those bounds.
- Added safe OpenRouter response-shape diagnostics for strict structured-output
  attempts:
  - message content type/length
  - reasoning type/length and `reasoning_details` count
  - selected OpenRouter backend provider/model when returned
  - refusal presence as a boolean only
  - schema hash/strict proof and reasoning policy metadata
- Added an audited one-time degradation path only for the known provider shape:
  OpenRouter strict structured output with reasoning enabled returns HTTP 2xx
  but no usable `message.content`, no refusal, and
  `contract_failure=missing_message_content`. The retry disables reasoning and
  records `reasoning_policy=disabled_after_openrouter_missing_content`.
  Production-green status still requires the reasoning-enabled path to pass
  without this degradation.
- Extended `mix assistant.structured_probe` with `--matrix` so planner and
  final-answer schemas can be checked across OpenRouter reasoning variants in
  dry-run mode before spending live provider quota.
- Local verification before staging:
  - focused provider/runtime/widget/admin tests passed.
  - `mix assistant.structured_probe --provider openrouter --schema all --model openai/gpt-oss-120b --matrix`
    passed in dry-run mode.
  - `mix precommit` passed with `484` tests.
  - `mix quality.full` remains report-mode only: size has warning-level debt,
    while dependency audit, Sobelow, Credo strict, Dialyzer, and Doctor still
    report broad baseline findings.
- Quality baseline recommendation: make the `quality.full` cleanup a new Phase
  35 rather than a Phase 34 Sprint 12. The baseline spans dependency/security
  decisions, CSP/header policy, broad Credo refactors, Dialyzer type cleanup,
  and documentation/spec coverage across many contexts; grouping that work into
  a dedicated phase is safer than attaching it to the chat-runtime phase.

## Testing Strategy

- Development checks:
  - focused `mix test path/to/test_file.exs` for each extracted module
  - `mix format` before handoff
  - `mix compile --warnings-as-errors`
  - `mix xref graph --format stats --label compile-connected`
- Handoff checks:
  - `mix precommit`
  - size report/gate command in the mode selected by Sprint 1/9
- Report-first quality checks:
  - `mix quality.report`
  - `mix quality.full`
- Security-sensitive checks:
  - tenant scoping tests for sessions/messages/turns/workflow steps
  - token/redaction tests for messages, turns, attempts, prompt manifests, and
    admin surfaces
- Browser-facing checks:
  - existing LiveView/admin tests for audit pages
  - compact browser QA only if HEEx/JS/CSS/widget surfaces change
- Staging checks:
  - `/up` health check
  - optional bounded provider QA only after local behavior-preserving refactor
    tests pass

## Quality Gate Policy For Phase 34

- `precommit` should be non-mutating:
  - use `format --check-formatted`
  - developers run `mix format` intentionally before handoff
- The local Elixir/Mix version does not support `mix xref warnings`; use
  `xref graph --format stats --label compile-connected` until a stricter
  supported xref gate is added.
- Optional quality tools should be added only in dedicated tooling tasks with
  clear runtime cost and CI impact.
- `precommit` stays focused and fast; after Sprint 7 it includes the enforced
  `quality.size` gate. `quality.full` remains the place for broader and slower
  report-first checks and later CI enforcement.
- `quality.report` is the fast report suite. It runs size, dependency audit,
  Sobelow, and Credo in report mode.
- `quality.full` is the slow report suite. It adds Dialyzer and Doctor in
  report mode and is expected to be too slow/noisy for ordinary local
  precommit use until its baseline is reduced.
- Module-size policy started as report-only because the repo has existing debt
  and is now ratcheted for new fail-threshold files:
  - `> 1,500` lines: not acceptable as steady state except documented generated
    or temporary Phase 34 exceptions
  - `> 800` lines: warning and review justification
  - `300-600` lines: acceptable for complex domain modules
  - `100-250` lines: ideal for focused runtime/use-case modules
  - current temporary allowance: none

## Potential Risks And Gotchas

- **Refactor changes behavior accidentally**: Mitigate with Sprint 2
  characterization tests before extraction and small committable steps.
- **Public facade becomes leaky**: Keep `ChatbotHubVe.Chat` as the public
  context boundary and hide runtime modules behind explicit internal APIs.
- **Tenant scoping weakens during extraction**: Every extracted query/context
  function must receive `Scope` or tenant-derived identity and enforce tenant
  ownership internally.
- **Attempt/audit metadata drifts**: Use tests that compare safe metadata
  labels, strict proof, token counts, provider route/model, and failure
  category behavior.
- **Precommit becomes too slow**: Keep local `precommit` focused; reserve
  optional slow checks for a future `quality.full` or CI phase.
- **Size gate blocks existing debt too early**: Start report-only, document
  exceptions, then ratchet after `chat.ex` extraction milestones.
- **Legacy cleanup removes evaluator or historical admin behavior**: Audit
  call sites and historical-read paths before deleting compatibility code.
- **Raw-port staging deploy has short downtime**: The current staging deploy
  publishes directly on `34160`; plan deploy windows and document any port
  contention observed.

## Rollback Plan

- Keep each extraction sprint independently committable.
- If a module extraction regresses behavior, revert that extraction while
  keeping characterization tests.
- If the precommit alias change blocks local work unexpectedly, temporarily
  restore the old alias and keep the improved commands documented until fixed.
- If the size gate is too noisy, keep report-only mode and postpone enforcement
  to the final sprint.
- If staging fails after deployment, rollback to the previous known-good Kamal
  version and inspect logs before attempting another runtime extraction deploy.
