# Phase 39: OpenRouter Semantic Tool Loop Grounding And Audit

**Generated**: 2026-05-25
**Estimated Complexity**: High
**Status**: Completed
**Completed**: 2026-05-25

## Overview

Phase 39 improves the Phase 38 OpenRouter-native runtime by making the native
tool loop the semantic evidence interpreter for catalog and recommendation
turns, while keeping product facts grounded in backend evidence and final
answers constrained by strict structured output.

The core workflow remains OpenRouter-first:

1. `tool_orchestrator` receives compact tenant context, recent transcript, and
   generalized read-only tools.
2. If the turn is a safe simple non-catalog turn, it may answer directly.
3. If the turn needs catalog/product evidence, the model emits native
   `tool_calls`.
4. The backend executes tools server-side, validates tenant scope, and builds
   catalog evidence.
5. `native_tool_loop` always receives the tool result for catalog/recommendation
   turns, even when backend evidence status is `sufficient`, so the LLM can
   judge semantic fit and either request another tool or stop with a concise
   conclusion.
6. The backend captures a deterministic `tool_chain_summary` and a sanitized
   plain-text `tool_loop_conclusion`.
7. `final_answer` receives `catalog_evidence`, `tool_chain_summary`, and
   `tool_loop_conclusion`, then returns strict `assistant_answer` JSON via
   `response_format` plus `structured_outputs:true`.
8. The backend validates selected products against evidence before rendering.

This phase does not add cart, checkout, order mutation, product mutation,
support handoff, hidden provider memory, niche-specific recommendation schemas,
or direct user-visible native-loop answers for catalog turns.

## Execution Closeout

- Runtime implementation committed in `c2e9195`.
- Local focused suite passed: `44 tests, 0 failures`.
- `mix quality.agent` passed.
- `mix precommit` passed: `538 tests, 0 failures`.
- Staging deploy completed for image/version `c2e919500e88b688c4cccf013ec09df6918b649e`.
- Staging migration `20260525171149_create_llm_tool_loop_audits` completed.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- Required OpenRouter widget-path QA passed in session
  `chat_sess_-uPL3gDIG5VcYGYr0Gx23H3L`.
- QA turn 1 `Hola`: completed through `tool_orchestrator` with native tools
  available and no final-answer attempt.
- QA turn 2 broad recommendation: completed with native `search_catalog` and
  `get_live_facts`, captured a tool-loop conclusion, then ran strict
  `final_answer` with `response_format=true` and `structured_outputs=true`.
- The broad recommendation evidence was insufficient for a grounded product
  recommendation, so the final answer asked for clarification instead of
  inventing products.

## External Docs Reviewed

- OpenRouter Tool Calling:
  `https://openrouter.ai/docs/guides/features/tool-calling`
- OpenRouter Structured Outputs:
  `https://openrouter.ai/docs/structured-outputs`

These docs support keeping native tool attempts on `tools` and `tool_choice`,
while keeping strict final rendering on `response_format` and
`structured_outputs:true`.

## Confirmed Product Decisions

- Keep `native_tool_loop` enabled after tool execution for catalog and
  recommendation turns, even when backend evidence appears sufficient.
- Treat the backend evidence as factual source of truth, but let the native loop
  interpret semantic fit.
- Persist sanitized `tool_loop_conclusion` for 7 days.
- Show `tool_loop_conclusion` and `tool_chain_summary` to admin operators.
- Keep `search_catalog` generalized. Do not add niche-specific fields such as
  fashion-specific occasion/style schemas.
- Use `search_catalog.query` as the normalized semantic RAG query that preserves
  the user's intent, constraints, problem, budget wording, compatibility need,
  recipient, or use case.
- Route catalog/product clarifications through the strict `final_answer`
  attempt for now.
- Improve `planner` versus `tool_orchestrator` labels only if it stays simple
  and does not mix backend state changes with heavy UI work.
- Add useful persistence for tool-loop state if it stays bounded, sanitized, and
  does not permanently store transcripts.
- Required live QA is OpenRouter only.

## Target Attempt Contracts

All OpenRouter attempts should continue to share:

- `models` / route candidates.
- OpenRouter `provider` policy.
- `reasoning` policy.
- `stream:false`.
- `session_id`.
- safe metadata and provider diagnostics.

`tool_orchestrator` and `native_tool_loop` attempts:

- Send `tools`.
- Send `tool_choice:"auto"`.
- Do not send `response_format`.
- Do not send `structured_outputs`.
- Do not require JSON content.
- Validate native tool calls and arguments server-side.

`final_answer` attempts:

- Send no `tools`.
- Send no `tool_choice`.
- Send strict `response_format`.
- Send `structured_outputs:true`.
- Use `catalog_evidence` as the only source of product facts.
- Use `tool_chain_summary` and `tool_loop_conclusion` only as advisory process
  and semantic-selection context.

## Sprint 1: Request Contract And Runtime State Audit

**Goal**: Make the current OpenRouter attempt contracts explicit and tested
before adding new tool-loop state.

**Demo/Validation**:

- Focused tests prove exact OpenRouter request JSON for `tool_orchestrator`,
  `native_tool_loop`, and `final_answer`.
- Attempt metadata and provider path events clearly show the intended request
  shape for each phase.

### Task 1.1: Add OpenRouter Attempt Contract Matrix Tests

- **Location**:
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Add or strengthen tests that assert the top-level
  OpenRouter request shape for each attempt kind.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Tool attempts include `tools` and `tool_choice:auto`.
  - Tool attempts omit `response_format`, `structured_outputs`, and
    `parallel_tool_calls` unless explicitly admitted later.
  - Final answer includes strict `response_format` and `structured_outputs:true`.
  - Final answer omits `tools` and `tool_choice`.
  - All OpenRouter attempt kinds include the configured provider policy.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - Runtime-focused tests for native and final phases.

### Task 1.2: Normalize Attempt Metadata Labels For Native Runtime

- **Location**:
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - `lib/chatbot_hub_ve/chat/workflow_step_store.ex`
  - admin audit tests, if needed
- **Description**: Ensure metadata names make it clear when a workflow step is
  stored as `planner` for compatibility but the LLM phase is
  `tool_orchestrator`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Admin/audit records can distinguish `stage=planner` from
    `workflow_phase=tool_orchestrator`.
  - No schema or UI churn is added unless the existing metadata surface is
    insufficient.
- **Validation**:
  - Existing admin audit tests or focused metadata tests.

## Sprint 2: Tool Loop State Model

**Goal**: Capture both deterministic tool execution facts and native-loop
semantic interpretation without parsing model text as JSON.

**Demo/Validation**:

- A native loop `stop` response produces a sanitized `tool_loop_conclusion`.
- Backend tool execution produces a deterministic `tool_chain_summary`.
- Both are available to final answer construction.

### Task 2.1: Add Tool Chain Summary Builder

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/tool_chain_summary.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/tool_chain_summary_test.exs`
- **Description**: Add a small deterministic module that builds a bounded map
  from executed tool results and grounding metadata.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Summary includes native rounds, tool names, evidence status, candidate
    count, matched count, filtered count, required evidence, price filter
    summary, and limitations when present.
  - Summary excludes raw customer messages, raw prompts, provider responses,
    credentials, and unrestricted product dumps.
  - Summary is safe to render as compact JSON in a prompt.
- **Validation**:
  - Unit tests with sufficient, partial, and insufficient evidence.

### Task 2.2: Capture Tool Loop Conclusion As Plain Text

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/redactor.ex`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: When the native loop stops after at least one tool round,
  capture `response.content` as a sanitized, truncated plain-text
  `tool_loop_conclusion`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Conclusion is never parsed as JSON.
  - Empty or unsafe conclusion becomes `nil` or a safe fallback.
  - Conclusion cannot override `catalog_evidence`.
  - Tool state carries `tool_loop_conclusion` and `tool_chain_summary`.
- **Validation**:
  - Runtime tests for stop-with-conclusion, stop-empty, and tool-call-next-round
    cases.

### Task 2.3: Preserve Native Loop Semantics For Sufficient Evidence

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: Ensure the runtime does not skip `native_tool_loop` just
  because backend evidence is marked `sufficient`.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - After a native tool call, the tool-result follow-up attempt still runs.
  - If the follow-up returns `tool_calls`, backend executes the next valid
    tools within the configured round limit.
  - If the follow-up returns `stop`, final answer receives the conclusion.
- **Validation**:
  - Focused runtime tests with sufficient evidence and model stop.

## Sprint 3: Final Prompt Grounding Inputs

**Goal**: Pass `catalog_evidence`, `tool_chain_summary`, and
`tool_loop_conclusion` to final answer with clear authority boundaries.

**Demo/Validation**:

- Prompt manifests show separate XML-delimited sections.
- Final answer tests prove product facts still come only from catalog evidence.

### Task 3.1: Render Tool Chain Summary And Conclusion In Final Prompt

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Extend final prompt construction to include bounded
  XML-delimited sections for backend tool chain summary and native loop
  conclusion.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Prompt contains `<tool_chain_summary>` with compact JSON.
  - Prompt contains `<tool_loop_conclusion>` with sanitized text when available.
  - Prompt rules state that product facts come only from `<catalog_evidence>`.
  - Tool conclusion can guide semantic fit, wording, and clarification intent.
- **Validation**:
  - Prompt builder tests and manifest assertions.

### Task 3.2: Wire Tool State Into Final Answer

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Pass the new tool-loop state into final prompt generation
  without reintroducing planner pseudo-tool schemas.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Native path final answer receives summary and conclusion.
  - Non-native structured planner path remains compatible.
  - Final strict response format remains unchanged unless tests prove a narrow
    schema addition is required.
- **Validation**:
  - Runtime tests for native path and non-native fallback path.

### Task 3.3: Strengthen Final Answer Authority Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - related tests
- **Description**: Make final-answer instructions explicit that
  `tool_loop_conclusion` is advisory and cannot add product facts not present in
  `catalog_evidence`.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - If conclusion mentions a product absent from evidence, backend validation
    still rejects or removes that selection.
  - If evidence is insufficient, final answer asks a concise clarification
    through strict JSON.
- **Validation**:
  - Recommendation presentation tests and prompt tests.

## Sprint 4: Bounded Persistence And Admin Audit

**Goal**: Make native-loop semantic state auditable for operators without
turning it into permanent transcript storage.

**Demo/Validation**:

- Admin turn/session audit shows sanitized `tool_loop_conclusion` and
  `tool_chain_summary`.
- Records expire after 7 days.

### Task 4.1: Add Tool Loop Audit Storage

- **Location**:
  - `priv/repo/migrations/*_create_llm_tool_loop_audits.exs`
  - `lib/chatbot_hub_ve/llm/tool_loop_audit.ex`
  - `lib/chatbot_hub_ve/llm/tool_loop_audits.ex`
  - `test/chatbot_hub_ve/llm/tool_loop_audits_test.exs`
- **Description**: Add a bounded audit table or equivalent persistence path for
  sanitized loop conclusions and deterministic summaries. Prefer a dedicated
  table with `expires_at` over bloating permanent workflow metadata if this
  stays simple.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Rows are tenant-scoped and linked to session/turn/attempt where available.
  - Stored conclusion is redacted and truncated.
  - Stored summary is bounded and contains no raw prompts or credentials.
  - Default retention is 7 days.
  - Queries enforce tenant scope.
- **Validation**:
  - Ecto migration review and context tests.

### Task 4.2: Prune Expired Tool Loop Audits

- **Location**:
  - `lib/chatbot_hub_ve/chat/workers/retention_worker.ex`
  - `lib/chatbot_hub_ve/llm/tool_loop_audits.ex`
  - tests for retention worker/context
- **Description**: Add pruning support for expired tool-loop audit rows.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Expired rows are deleted.
  - Dry-run or count behavior follows existing audit retention style where
    practical.
- **Validation**:
  - Focused retention tests.

### Task 4.3: Show Tool Loop Audit In Admin Chat Audit

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - LiveView/admin tests, if existing patterns support them
- **Description**: Expose sanitized loop conclusion and deterministic summary
  in the existing chat audit screens.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Admin operators can inspect the conclusion and summary for a turn.
  - UI does not expose raw prompts, raw customer transcripts beyond existing
    redacted display, credentials, or provider bodies.
  - If UI changes become complex, keep this to compact text/details blocks and
    defer broader polish.
- **Validation**:
  - Focused admin operation tests.
  - Browser smoke only if LiveView changes are material.

## Sprint 5: Generalized Semantic Search Query Behavior

**Goal**: Improve broad recommendation quality without adding niche-specific
tool schemas.

**Demo/Validation**:

- Broad prompts produce generalized normalized queries through `search_catalog`.
- The tool schema remains reusable across store niches.

### Task 5.1: Refine `search_catalog` Description

- **Location**:
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `test/chatbot_hub_ve/llm/tools_test.exs`
  - native orchestrator prompt tests if present
- **Description**: Update the tool description and query-field description to
  state that `query` is a normalized semantic catalog search phrase, not a
  literal keyword dump.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Description tells the model to preserve user intent, constraints, problem,
    budget wording, compatibility need, recipient, or use case when present.
  - No niche-specific fields are added.
  - Existing price filter, ranking, availability, and required evidence fields
    remain generalized.
- **Validation**:
  - Tool serialization tests.

### Task 5.2: Refine Tool Orchestrator And Loop Prompts

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Clarify that broad recommendation requests should become a
  useful semantic RAG query while preserving the customer intent.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Prompt stays generalized and Spanish-facing in values/rules.
  - No examples bias toward one niche store.
  - Prompt tells the model to ask for clarification when the catalog result is
    semantically too weak or a required constraint is ambiguous.
- **Validation**:
  - Prompt snapshot/manifest tests.

### Task 5.3: Add Evaluated Fixtures For Broad Recommendation Turns

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs` or narrower runtime tests
- **Description**: Add fake-provider tests for broad recommendations such as
  needing a low-cost product for an event/problem without hardcoding a vertical
  schema.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Model tool call uses `search_catalog` with a semantic query.
  - Native loop stop conclusion is captured.
  - Final answer uses strict JSON and selected products remain evidence-backed.
- **Validation**:
  - Focused runtime tests.

## Sprint 6: OpenRouter Staging QA And Closeout

**Goal**: Prove the semantic native-loop grounding path with real OpenRouter
widget-path turns.

**Demo/Validation**:

- Staging OpenRouter session shows simple direct turn plus broad recommendation
  turn with native tool call, loop conclusion, final strict answer, and admin
  audit visibility.

### Task 6.1: Run Full Local Quality Gates

- **Location**:
  - local Mix aliases and focused tests
- **Description**: Run focused tests throughout implementation and finish with
  the project quality gate.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Focused tests pass.
  - `mix quality.agent` passes or only reports accepted existing warnings.
  - `mix precommit` passes.
- **Validation**:
  - Command outputs recorded in handoff.

### Task 6.2: Deploy Staging

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - Kamal staging deployment
- **Description**: Commit changes, deploy staging, run migrations, and confirm
  `/up`.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Staging deploy succeeds.
  - Migrations complete.
  - `/up` is healthy.
- **Validation**:
  - Staging health check.

### Task 6.3: Perform Required OpenRouter Widget-Path QA

- **Location**:
  - staging widget-path chat session
  - admin chat audit
- **Description**: Run OpenRouter-only real LLM QA.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Turn 1: simple `Hola` completes through `tool_orchestrator` without tools
    and skips final answer.
  - Turn 2: broad recommendation prompt triggers native `search_catalog`.
  - Native loop receives tool result and stops with a useful
    `tool_loop_conclusion` or requests another valid tool within max rounds.
  - Final answer receives strict structured output.
  - Admin audit shows provider policy, tool-chain summary, tool-loop
    conclusion, evidence status, selected products, and provider path events.
  - No invented product names are visible to the user.
- **Validation**:
  - Manual/widget-path QA and admin audit review.

## Testing Strategy

- Request builder tests:
  - Exact OpenRouter JSON shape per attempt kind.
  - Provider policy included for all OpenRouter attempts.
- Runtime tests:
  - Direct simple answer path.
  - Tool call path with sufficient evidence still runs native loop.
  - Native loop requests another tool.
  - Native loop stops with conclusion.
  - Native loop empty conclusion.
  - Final answer receives summary and conclusion.
- Prompt tests:
  - XML-delimited `catalog_evidence`, `tool_chain_summary`, and
    `tool_loop_conclusion`.
  - Authority rules keep facts grounded in catalog evidence.
- Audit tests:
  - Tenant-scoped persistence.
  - 7-day retention/pruning.
  - Admin-safe rendering.
- Quality gates:
  - Focused tests while developing.
  - `mix quality.agent`.
  - `mix precommit`.
- Staging QA:
  - Required OpenRouter widget-path QA only.

## Potential Risks And Gotchas

- Native loop stop text is unstructured. Mitigation: store it as advisory plain
  text only; never parse it as JSON or source product facts from it.
- Passing loop conclusion to final answer could reinforce a wrong semantic
  choice. Mitigation: final answer facts and selected products remain validated
  against `catalog_evidence`.
- Persisting conclusion text increases retention surface. Mitigation: redact,
  truncate, tenant-scope, and expire after 7 days.
- Admin UI can grow too much. Mitigation: use compact existing audit sections
  first; defer broader UX if it becomes more than a small addition.
- Generalized semantic query instructions can become too vague. Mitigation:
  keep the tool schema small but make the `query` description explicit about
  preserving intent and constraints.
- Additional native loop use can increase cost. Mitigation: keep max rounds at
  3, use compact prompts, record token counts, and only consider skip
  optimization in a later phase after QA proves it safe.

## Rollback Plan

- Disable `tool_loop_conclusion` propagation and keep Phase 38 behavior:
  native tool loop still runs, but final answer receives only existing
  `tools_evidence`/catalog context.
- If audit storage causes issues, stop writing new tool-loop audit rows and keep
  runtime state in-memory only.
- If admin UI changes cause regressions, hide the new audit section while
  preserving backend persistence.
- If OpenRouter broad recommendation QA degrades, revert prompt/tool description
  changes while keeping the request-contract tests.
- Existing Phase 38 rollback remains valid: disable native tool orchestration
  for the tenant/runtime route and return to the prior strict planner/server
  tool/final-answer path.
