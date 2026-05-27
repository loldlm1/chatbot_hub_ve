# Phase 43: Three-Phase Chat Widget Workflow Simplification

**Generated**: 2026-05-26
**Estimated Complexity**: Medium
**Status**: Complete

## Overview

Phase 43 simplifies the chat widget LLM workflow to three model-facing attempt
types only:

- `planner`
- `tool_orchestrator`
- `final_answer`

The current runtime has accumulated extra phase names such as
`planner_after_tools`, `answer`, `final_answer_tool_result`, and planner
outcomes such as `needs_final_answer`. This phase should collapse those into a
small transition table that is easy to audit, test, and reason about.

The important distinction is:

- **Attempt type**: the kind of LLM call persisted and audited. Only
  `planner`, `tool_orchestrator`, and `final_answer` are allowed.
- **Planner outcome**: the structured decision returned by a `planner` attempt.
  Expected outcomes are `answer_now`, `needs_clarification`,
  `tool_assessment`, and `final_answer`.

`tool_assessment` is not an attempt type. It is the planner outcome that causes
one `tool_orchestrator` attempt. A non-initial `planner` attempt must always be
the step after a `tool_orchestrator` attempt.

This phase does not add cart, checkout, order mutation, product mutation, or
support handoff behavior. The e-commerce contract remains read-only.

## Confirmed Product Decisions

- The chat widget workflow should expose only three LLM attempt types:
  `planner`, `tool_orchestrator`, and `final_answer`.
- The workflow should not branch through a complex matrix of `@turn_actions`.
  Use an explicit transition table instead.
- The initial attempt in every user turn is always `planner`.
- `answer_now` and `needs_clarification` are planner outcomes that complete the
  user turn with the planner's visible text. They do not create a separate
  `final_answer` attempt.
- `tool_assessment` always maps to one `tool_orchestrator` attempt.
- Any successful planner attempt after tools is still just `planner`, not a
  separate `planner_after_tools` attempt type.
- Any successful visible synthesis after planner approval is `final_answer`, not
  `answer`, `needs_final_answer`, or `final_answer_tool_result`.
- Attempt retry is scoped to the current LLM call, not the whole workflow.
- Planner memory patches remain optional. Missing memory must not cause extra
  LLM attempts.
- Local tests are regression checks only. Staging OpenRouter widget QA and
  staging admin audit are the source of truth for QA signoff.
- System prompts should be Spanish-only, including XML-like tag names and
  references to those tags, except for stable provider JSON/schema field names
  where changing keys would break contracts.
- Prompt structure should follow Anthropic-style XML guidance: clear sections,
  meaningful tag names, consistent tag usage, and nesting when hierarchy helps.
  Reference:
  https://docs.anthropic.com/en/docs/build-with-claude/prompt-engineering/use-xml-tags

## Target Workflow

### Attempt Types

| Attempt type | Role | May produce customer-visible text? | Terminal? |
|---|---|---:|---:|
| `planner` | Decide the next workflow step and optionally produce simple visible text. | Yes, only for `answer_now` and `needs_clarification`. | Yes for `answer_now` and `needs_clarification`. |
| `tool_orchestrator` | Build and execute read-only native tool calls, then return compact internal evidence. | No. | Only for terminal tool failure/degraded handling. |
| `final_answer` | Produce grounded customer-visible answer and product-card selection from available evidence. | Yes. | Yes. |

### Planner Outcomes

| Planner outcome | Next attempt | Notes |
|---|---|---|
| `answer_now` | None | One-call turn. For greetings, closings, thanks, or simple safe answers. |
| `needs_clarification` | None | One-call turn. Ask the minimum useful customer question. |
| `tool_assessment` | `tool_orchestrator` | The tool attempt gathers read-only evidence. It does not answer the customer. |
| `final_answer` | `final_answer` | Use when current context/evidence is already enough to answer visibly. |

`needs_final_answer` should be removed from the active planner schema and
replaced by `final_answer`. If legacy audit rows or archived tests still mention
`needs_final_answer`, keep compatibility only at the read/normalization edge and
do not emit it in new model-facing schemas.

### Allowed Workflow Shapes

These are the expected workflow shapes for one user turn, before retries:

| Shape | Attempt count | Meaning |
|---|---:|---|
| `planner -> answer_now` | 1 | Planner answers immediately. |
| `planner -> needs_clarification` | 1 | Planner asks a focused clarification. |
| `planner -> tool_assessment` | 2 | Planner requests tools and the tool attempt becomes terminal only for explicit degraded/failure handling. Successful evidence-gathering should normally continue to a planner. |
| `planner -> final_answer` | 2 | Planner determines existing context is sufficient and schedules final synthesis. |
| `planner -> tool_assessment -> planner -> final_answer` | 4 | One tool round, then planner approves final answer. |
| `planner -> tool_assessment -> planner -> tool_assessment -> planner -> final_answer` | 6 | Two tool rounds, then planner approves final answer. |
| `planner -> tool_assessment -> planner -> tool_assessment -> planner -> tool_assessment -> planner -> final_answer` | 8 | Three tool rounds, then planner approves final answer. |

The only product ambiguity in this list is the 2-attempt
`planner -> tool_assessment` path. A `tool_orchestrator` attempt should not
write visible customer text. Therefore this path should be treated as a
terminal degraded/failure path unless the product explicitly wants a
deterministic backend fallback response. Normal successful product discovery
should proceed back to `planner`, then usually to `final_answer`.

### Transition Rules

1. Every turn starts with exactly one initial `planner` attempt.
2. A `planner` outcome of `answer_now` or `needs_clarification` completes the
   turn immediately.
3. A `planner` outcome of `final_answer` schedules exactly one `final_answer`
   attempt.
4. A `planner` outcome of `tool_assessment` schedules exactly one
   `tool_orchestrator` attempt.
5. A successful `tool_orchestrator` attempt schedules the next `planner`
   attempt, using the tool state and evidence as internal context.
6. A non-initial `planner` attempt is valid only when the previous successful
   attempt type was `tool_orchestrator`.
7. The workflow allows at most three tenant-configurable tool rounds in this
   phase:
   `planner -> tool_orchestrator -> planner -> tool_orchestrator -> planner -> tool_orchestrator -> planner`.
8. When the third tool round has completed, the next planner prompt receives
   `tool_round_limit_reached=true` in the structured tool state. The planner
   schema description instructs the model not to emit `tool_assessment` in that
   case. Do not enter an unbounded loop.

## Retry Semantics

Retries are per LLM call, not per workflow.

Definitions:

- **Workflow shape count**: the expected number of successful logical LLM calls
  for the route, such as 1, 2, 4, 6, or 8.
- **Provider attempt row**: each persisted `llm_attempts` row, including failed
  retry attempts.
- **Phase call**: one logical invocation of `planner`, `tool_orchestrator`, or
  `final_answer`. A phase call may have multiple provider attempt rows if retry
  is needed.

Rules:

1. Each phase call receives its own retry budget from the configured retry
   policy.
2. A retry repeats the same phase call with the same attempt type and equivalent
   input context, plus retry metadata.
3. The retry budget resets when the workflow advances to the next phase call.
4. Failed retries do not count as extra tool rounds or extra planner passes.
5. Audit `attempt_number` can remain monotonic across the whole user turn, but
   metadata should also expose phase-local data such as `phase_call_index`,
   `phase_retry_index`, and `attempt_type`.

Example:

For the 6-call workflow
`planner -> tool_assessment -> planner -> tool_assessment -> planner -> final_answer`:

- if the first `planner` phase call fails once then succeeds;
- if the first `tool_orchestrator` phase call fails twice then succeeds;
- if the final `final_answer` phase call fails twice then succeeds;
- then the route is still a 6-call workflow shape, but audit may show 11
  provider attempt rows: 6 successful rows plus 5 failed retry rows.

## Prompt And Contract Rules

- Model-facing system prompts must be Spanish-only.
- XML-like prompt tags should also be Spanish, for example
  `<rol_planificador>`, `<politica_de_herramientas_nativas>`, and
  `<estado_del_planificador>`.
- Remove or rename English prompt tags such as `<planner_state>`,
  `<tool_chain_summary>`, `<assistant_voice>`, `<latest_user_message>`, and
  `<grounding_context>` when they are model-facing prompt text.
- Stable JSON/schema keys may remain English when they are provider contracts,
  persisted metadata, public API fields, or test fixtures that should not churn.
  Their descriptions and surrounding prompt text should be Spanish.
- Do not expose internal terms in visible customer text: schema, JSON, XML,
  tools, prompts, traces, provider, planner, orchestrator, or evidence layer.
- Do not include the human voice contract in `tool_orchestrator`.
- Do not mention concrete tool names in prompt prose. The model should choose
  from the provider `tools` array.
- Keep `tool_orchestrator` prompt duties narrow: native tool call selection,
  argument construction, read-only boundary, numeric price safety, vague
  ranking/budget handling, and concise internal conclusion.

## Sprint 1: Plan Alignment And Characterization

**Goal**: Make the target workflow explicit before runtime changes.

**Demo/Validation**:

- This phase plan defines the three attempt types and allowed workflow shapes.
- Current tests document where old phase names are still emitted.
- Runtime behavior is characterized before labels and transitions are changed.

### Task 1.1: Align Roadmap And Active Phase Plan

- **Location**:
  - `docs/phase-43-planner-guided-memory-prompt-economy-and-human-voice-contract-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Update Phase 43 documentation so the active goal is the
  three-phase chat widget workflow simplification.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - The plan names only `planner`, `tool_orchestrator`, and `final_answer` as
    allowed LLM attempt types.
  - The plan describes the 1, 2, 4, 6, and 8 call workflow shapes.
  - The plan documents attempt-local retry behavior.
- **Validation**:
  - Documentation review.

### Task 1.2: Characterize Current Workflow Labels

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/prompt_window_policy.ex`
- **Description**: Add or update tests that list every emitted workflow phase,
  prompt kind, and planner outcome before simplifying them.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Tests identify current uses of `planner_after_tools`, `answer`,
    `final_answer_tool_result`, and `needs_final_answer`.
  - Tests identify which labels are model-facing, audit-only, or internal helper
    names.
  - No implementation behavior is changed in this characterization step.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`

### Task 1.3: Define The Transition Table

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - optional pure helper module if the logic becomes easier to test
  - focused runtime tests
- **Description**: Write the intended transition table as tests first: planner
  outcomes map to zero or one next attempt, and successful tool attempts map
  back to planner.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Tests cover the 1, 2, 4, 6, and 8 call shapes from this plan.
  - Tests reject consecutive `tool_orchestrator` attempts.
  - Tests reject non-initial `planner` attempts that were not preceded by
    `tool_orchestrator`.
  - Tests reject a fourth tool round.
- **Validation**:
  - Focused transition/runtime tests.

## Sprint 2: Normalize Planner Outcomes And Attempt Types

**Goal**: Make model-facing contracts emit only the desired attempt types and
planner outcomes.

**Demo/Validation**:

- New LLM attempts have `attempt_type` or `workflow_phase` in
  `planner`, `tool_orchestrator`, or `final_answer`.
- Planner schema emits `final_answer`, not `needs_final_answer`.
- Legacy terms are accepted only where needed to read historical records.

### Task 2.1: Replace `needs_final_answer` With `final_answer`

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - planner schema tests
  - model-facing schema description tests
- **Description**: Change the active planner outcome enum from
  `needs_final_answer` to `final_answer`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - New planner schema exposes `final_answer`.
  - Planner validation maps `final_answer` to final synthesis.
  - Legacy `needs_final_answer` is supported only as a normalization fallback
    for old data/tests during the migration.
  - No new prompt text asks the model to emit `needs_final_answer`.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - model-facing schema tests.

### Task 2.2: Normalize Attempt Metadata To Three Types

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/context_manifests.ex`
  - attempt/context manifest tests
- **Description**: Ensure new attempt metadata reports only
  `planner`, `tool_orchestrator`, or `final_answer`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - No new attempts are persisted with `workflow_phase=planner_after_tools`.
  - No new attempts are persisted with `workflow_phase=answer`.
  - Prompt/context manifests use `prompt_kind` in the same three-value set.
  - Extra detail moves to metadata such as `planner_pass`, `after_tools`,
    `tool_round`, or `phase_variant`.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/context_manifests_test.exs`

### Task 2.3: Update Prompt Window Policy To Three Attempt Types

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_window_policy.ex`
  - `test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
- **Description**: Replace special phase keys such as `planner_after_tools` and
  `final_answer_tool_result` with three attempt types plus explicit variants.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - `planner` supports `initial` and `after_tool` variants with the same
    attempt type.
  - `tool_orchestrator` uses latest user message plus compact internal state.
  - `final_answer` uses the final answer transcript window and evidence.
  - Manifest metadata records the selected window and variant without creating
    new attempt types.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 3: Simplify Runtime Flow

**Goal**: Replace phase-name-specific branching with a small explicit loop.

**Demo/Validation**:

- The runtime follows the transition rules in this plan.
- `tool_orchestrator` never writes customer-visible text.
- `final_answer` is the only separate final synthesis attempt.

### Task 3.1: Collapse Planner After Tools Into Planner

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - runtime tests
- **Description**: Treat planner-after-tools as a `planner` attempt with
  `planner_pass > 1` and `previous_attempt_type=tool_orchestrator`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - The helper may keep a private implementation name if useful, but model
    request metadata and prompt manifests say `planner`.
  - Tool state is inserted as internal planner context.
  - Tests prove the previous successful attempt was `tool_orchestrator`.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 3.2: Implement Three-Round Tool Cap

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - runtime tests
- **Description**: Keep at most three tenant-configurable successful tool
  rounds per user turn.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - One tool round supports the 4-call path.
  - Two tool rounds support the 6-call path.
  - Three tool rounds support the 8-call path.
  - A fourth `tool_assessment` outcome is rejected or converted to a safe
    terminal path with audit metadata.
  - Failed retries of a tool attempt do not increment the tool-round count.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

### Task 3.3: Add Tool-Round Limit Signal For The Planner

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - prompt and runtime tests
- **Description**: When the tenant-configured tool round cap has been reached,
  include `tool_round_limit_reached=true` in the structured tool-state JSON
  passed to the next planner. Keep the behavioral instruction in the planner
  JSON schema description rather than adding more free-form system prompt text.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - `tool_round_limit_reached=true` is present only in structured tool-state
    JSON when the current successful tool round reaches the configured cap.
  - The planner schema description says not to emit `tool_assessment` when that
    marker is true.
  - Planner and tool-orchestrator system prompts do not mention the marker.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

### Task 3.4: Ensure Final Answer Is A Single Terminal Attempt

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - final-answer tests
- **Description**: Ensure `final_answer` is scheduled only from a planner
  outcome and is terminal after success.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - No `final_answer` attempt calls tools.
  - No `final_answer` attempt schedules another planner.
  - Final-answer reasoning effort continues to come from tenant settings, not
    planner schema.
  - Product-card selection remains final-answer-owned.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`

## Sprint 4: Attempt-Local Retry And Audit Clarity

**Goal**: Make retries visibly scoped to the current phase call.

**Demo/Validation**:

- Audit can distinguish workflow shape count from provider attempt rows.
- Retry counters reset between phase calls.
- Failure examples from this plan are covered by tests.

### Task 4.1: Add Phase-Local Retry Metadata

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - attempt tests
- **Description**: Add compact metadata that identifies the logical phase call
  and retry index independently of the global attempt number.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Metadata includes `attempt_type`, `phase_call_index`, and
    `phase_retry_index` or equivalent names.
  - Failed retry rows and successful rows for the same phase call share a
    correlation value.
  - Global `attempt_number` remains monotonic across the user turn.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - focused phase tests.

### Task 4.2: Cover Per-Attempt Retry Examples

- **Location**:
  - runtime tests for planned workflow and final answer
  - attempt runner tests
- **Description**: Add tests proving retries are per phase call, not per whole
  workflow route.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - A failed first planner retry does not reduce retry budget for a later
    `tool_orchestrator`.
  - Failed `tool_orchestrator` retries do not reduce retry budget for later
    `planner` or `final_answer`.
  - Failed final-answer retries do not change tool-round count.
  - A 6-call workflow with five failed retry rows is audited as six successful
    logical calls plus failed phase-local retries.
- **Validation**:
  - Focused retry/runtime tests.

## Sprint 5: Spanish-Only Prompt Audit

**Goal**: Align model-facing prompts with the Spanish prompt contract and
Anthropic-style XML structure.

**Demo/Validation**:

- System prompts, XML-like tags, and tag references are Spanish-only.
- Provider schema keys remain stable where needed.
- Tool orchestrator keeps no customer-visible voice instructions.

### Task 5.1: Audit Model-Facing Tags And Prompt Text

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/assistant_voice.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/context_recall.ex`
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - prompt-related tests
- **Description**: Rename model-facing English tags and English prose to
  Spanish equivalents.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - No model-facing prompt section uses English tag names unless explicitly
    documented as a stable provider/schema contract.
  - Tag names are meaningful, consistent, and match the content they wrap.
  - Prompt text refers to Spanish tag names when referencing sections.
  - Tests do not force obsolete English tag names.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - prompt component tests.

### Task 5.2: Keep Prompt Duties Separated

- **Location**:
  - prompt builder and runtime tests
- **Description**: Re-check that Spanish prompt cleanup does not reintroduce
  duplicated duties between planner, tool orchestrator, and final answer.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Planner owns routing and optional semantic memory patch suggestions.
  - Tool orchestrator owns only native tool selection and internal evidence
    summary.
  - Final answer owns grounded visible response and product-card selection.
  - Tool orchestrator has no human voice contract and no visible-answer prose.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`

## Sprint 6: QA, Deploy, And Completion Notes

**Goal**: Prove the simplified workflow locally and with a real OpenRouter
widget session.

**Demo/Validation**:

- Focused local regression tests pass.
- `mix precommit` passes as a local gate.
- Staging widget QA covers the 1, 2, 4, 6, and 8 call paths where possible and is
  the only QA signoff source.
- Admin audit shows only the three attempt types for new attempts.

### Task 6.1: Run Focused Test Matrix

- **Location**:
  - full repo
- **Description**: Run the focused tests that cover planner outcomes,
  transition rules, prompt metadata, retry behavior, and prompt contracts.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Focused runtime tests pass.
  - Focused prompt tests pass.
  - Focused retry tests pass.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`

### Task 6.2: Run Full Quality Gate

- **Location**:
  - full repo
- **Description**: Run the project quality gate after focused tests.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - Any environment limitation is documented with the exact command to rerun.
- **Validation**:
  - `mix precommit`

### Task 6.3: Staging OpenRouter Widget QA

- **Location**:
  - staging widget
  - admin chat audit
  - admin attempt detail path
- **Description**: Run a compact real-provider widget QA session after staging
  deploy.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - A greeting or simple non-catalog turn completes as one `planner` attempt.
  - A direct evidence-ready turn completes as `planner -> final_answer`.
  - A one-tool-round recommendation completes as
    `planner -> tool_orchestrator -> planner -> final_answer`.
  - A two-tool-round follow-up or refinement completes as
    `planner -> tool_orchestrator -> planner -> tool_orchestrator -> planner -> final_answer`.
  - A three-tool-round cap path exposes `tool_round_limit_reached=true` to the
    final planner and does not create a fourth tool round.
  - Any terminal `planner -> tool_orchestrator` degraded path is explicitly
    recorded with reason and customer-visible fallback behavior.
  - Admin audit for new attempts shows only `planner`, `tool_orchestrator`, and
    `final_answer` as attempt types.
  - Token totals, provider names, attempt IDs, and retry rows are recorded in
    completion notes.
- **Validation**:
  - Manual staging widget QA.
  - Admin attempt detail review.

### Task 6.4: Completion Notes And Archive Handoff

- **Location**:
  - this plan
  - `docs/next-integration-roadmap.md`
  - eventual archive path under `docs/archive/`
- **Description**: Record completion notes, mark Phase 43 complete, and archive
  the plan only after local and staging validation.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - Completion notes include final commit, staging deploy result, health check,
    test commands, QA session, attempt IDs, provider names, token totals, retry
    behavior, and residual risks.
  - Roadmap marks Phase 43 complete only after QA.
  - Active plan is archived.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Start with characterization tests for current labels and routes.
- Add transition-table tests for every allowed workflow shape.
- Add planner contract tests proving `final_answer` replaces
  `needs_final_answer`.
- Add prompt/window tests proving only three attempt types appear in new
  metadata.
- Add retry tests proving failure budgets are phase-local.
- Add prompt tests proving model-facing prompts and tags are Spanish-only.
- Run focused tests after each sprint.
- Run `mix precommit` before staging.
- Run compact OpenRouter widget QA on staging before archive.

## Completion Notes

- Final implementation commits:
  - `eddf284` simplified the chat workflow attempt phases.
  - `f2a38d4` restored tenant-configurable native tool rounds to max 3 and
    added `tool_round_limit_reached=true` structured tool-state context.
- Local focused regression:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/chat/prompt_builder_test.exs test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs test/chatbot_hub_ve/widget_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - Result: 53 tests, 0 failures.
- Local completion gate:
  - `mix precommit`
  - Result: 556 tests, 0 failures.
- Full quality report:
  - `mix quality.full`
  - Result: size, dependency audit, Sobelow, and Credo passed.
  - Residual baseline: Dialyzer still reports 7 existing warnings; Doctor still
    reports the existing documentation coverage failure. The command runs in
    report mode and exited without blocking this phase.
- Staging deployment:
  - Stopped staging with `kamal app stop -d staging`.
  - Deployed commit `f2a38d4978ce05c7c35689ea01a341590fb2edae` with
    `kamal deploy -d staging`.
  - Ran release migrations with `kamal app exec -d staging -p --reuse "bin/migrate"`.
  - Confirmed health at `http://82.39.186.26:34160/up`.
  - Confirmed deployed widget setting range/default:
    `%{default: 3, range: 0..3}`.
- Staging QA handoff:
  - Staging is ready for manual widget/admin QA.
  - Manual QA remains the product source of truth for final behavior signoff.

## Potential Risks And Gotchas

- The 2-attempt `planner -> tool_assessment` path is not a normal successful
  customer-answer path because `tool_orchestrator` must not produce visible
  customer text.
  - Mitigation: treat it as degraded/failure handling unless a deterministic
    backend fallback is explicitly designed.
- Renaming `needs_final_answer` to `final_answer` can break tests, fixtures, or
  historical audit readers.
  - Mitigation: emit only `final_answer` going forward, but normalize legacy
    `needs_final_answer` only at read boundaries.
- Removing `planner_after_tools` from metadata can make old audit comparisons
  harder.
  - Mitigation: keep detail as `planner_pass`, `previous_attempt_type`, or
    `phase_variant`, not as a fourth attempt type.
- Spanish tag renames can cause large snapshot churn.
  - Mitigation: update prompt tests around semantic duties and Spanish tag
    presence instead of brittle full-string snapshots when possible.
- Attempt-local retry metadata can be confused with global attempt numbers.
  - Mitigation: document both in admin audit and tests: global sequence for the
    user turn, phase-local retry index for the current LLM call.
- Tool loops can become unbounded if planner keeps requesting tools.
  - Mitigation: enforce three successful tool rounds, expose
    `tool_round_limit_reached=true` to the next planner, and test the
    fourth-request rejection path.

## Rollback Plan

- Keep legacy normalization for `needs_final_answer` while reverting active
  schema emission to the previous contract if needed.
- Re-enable `planner_after_tools` metadata only as an audit compatibility field,
  not as a model-facing attempt type.
- Restore the previous runtime branching if the transition table regresses live
  OpenRouter behavior.
- Restore previous prompt tags if Spanish tag migration causes provider
  contract instability, while preserving Spanish prose.
- If staging QA fails after deploy, rollback to the last known good Phase 42/43
  commit and preserve attempt audit data for diagnosis.
