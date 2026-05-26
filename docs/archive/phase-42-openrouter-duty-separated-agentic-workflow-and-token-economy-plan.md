# Phase 42: OpenRouter Duty-Separated Agentic Workflow And Token Economy

**Generated**: 2026-05-26
**Estimated Complexity**: High
**Status**: Complete

## Completion Notes

Phase 42 implementation completed on 2026-05-26 and was deployed to staging.

- Final deployed commit: `41b2fd3` (`Normalize vague planner price filters`).
- Staging health check passed: `GET http://82.39.186.26:34160/up`.
- Local quality gate passed: `mix precommit` with `562 tests, 0 failures`.
- Existing module-size warnings remain non-blocking under the current quality
  gate: `test/chatbot_hub_ve/chat_response_test.exs` and
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`.
- Final OpenRouter-only 4-turn widget QA passed without terminal chat failure:
  - QA run: `phase42_1779812743`
  - Session: `chat_sess_dbTma73dy1RvDL7xhvmpBodO`
  - Attempts: `884` through `888`
  - Providers observed: `BaseTen`, `Google`, `Parasail`
  - Token totals: `7207` input, `3640` output
  - One planner timeout on attempt `885` was recovered by the existing
    OpenRouter retry/fallback path.
- Earlier staging QA run `phase42_1779812218` proved the separated native
  `tool_orchestrator` path can emit a real `search_catalog` tool call. That run
  exposed two planner-contract gaps that were fixed before final QA:
  - post-tool clarification output could be mislabeled as `needs_evidence`;
  - vague cheapest/ranking language could be malformed as a numeric
    `price_filter`.

Final product decision after implementation: do not make the planner mandatory
`answer_now|tool_assessment`. `needs_clarification` remains a valid terminal
planner action. The backend must not silently promote clarifications into tool
assessment; it only reconciles internally contradictory structured fields when
the model clearly supplied a visible clarification question.

## Overview

Phase 42 simplifies the OpenRouter production chat runtime by separating duties
that are currently mixed inside one native tool orchestration attempt.

The target architecture is:

1. `planner`: strict structured JSON, no tools. Decides the next `turn_action`.
2. `tool_orchestrator`: native OpenRouter tools only, no response schema. Emits
   `tool_calls` or a plain internal tool conclusion.
3. `planner_after_tools`: strict structured JSON, no tools. Interprets compact
   tool results/conclusions and decides the next `turn_action`.
4. `final_answer`: strict structured JSON, no tools. Produces the user-visible
   answer and selected product ids for backend-validated cards.

This phase keeps OpenRouter as the reference path. Cerebras should remain on the
simplest compatibility path needed for existing strict planner/final-answer
tests, without adding Cerebras-native tools in this phase.

## External Documentation Reviewed

- OpenRouter API Parameters:
  `https://openrouter.ai/docs/api/reference/parameters`
  - `tools`, `tool_choice`, and `parallel_tool_calls` are native chat
    parameters.
  - `response_format` and `structured_outputs` are separate output-shaping
    parameters.
- OpenRouter Tool Calling:
  `https://openrouter.ai/docs/guides/features/tool-calling`
  - Tool calling follows the OpenAI-shaped tool request pattern.
  - The model requests tool calls; the application executes them.
  - `parallel_tool_calls:false` makes tool calls sequential when tools are
    present.
- OpenRouter Structured Outputs:
  `https://openrouter.ai/docs/guides/features/structured-outputs`
  - Strict structured outputs require
    `response_format.type:"json_schema"` with `json_schema.strict:true`.
  - `require_parameters:true` should be used so routes that do not support the
    required parameters are not selected.
- OpenRouter Provider Routing:
  `https://openrouter.ai/docs/features/provider-routing`
  - `provider.require_parameters:true` prevents routing to providers that do
    not support all parameters in the request.
  - Provider sorting and fallback controls are request-level policy.
- OpenAI Structured Outputs:
  `https://developers.openai.com/api/docs/guides/structured-outputs`
  - Structured outputs are best suited when the model is responding with a
    parseable user/application message.
  - Function/tool calling is best suited when the model needs application data
    or functionality.
- OpenAI Function Calling:
  `https://developers.openai.com/api/docs/guides/function-calling`
  - Tool calls are model requests for the application to execute a function.
  - Tool outputs are sent back to the model before producing the final response.
- Anthropic Prompting Best Practices:
  `https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#structure-prompts-with-xml-tags`
  - XML tags help separate instructions, context, and inputs.
  - Clear, consistent schema/property descriptions and concise phase-specific
    instructions reduce ambiguity.

## Confirmed Product Decisions

- OpenRouter-first for Phase 42.
- Remove the mixed native request shape that combines `tools + tool_choice:auto`
  with strict `response_format`/`structured_outputs` in the same tool attempt.
- Keep `turn_action` as the planner's simple expandable routing field.
- `answer_now` is terminal only for simple non-product/non-catalog answers such
  as greetings, thanks, closings, and simple store-independent replies.
- `needs_clarification` is terminal and visible to the user. It is appropriate
  for product turns when the planner has enough context to know the minimum
  missing question.
- Do not server-side promote planner `needs_clarification` into
  `tool_assessment`; improve prompt/schema guidance and validation instead.
- Product cards are selected only by `final_answer`; the planner never owns
  product-card rendering.
- If an OpenRouter response contains valid `tool_calls`, tool calls win over
  any text or "ready" wording in content. The backend executes the tool
  iteration.
- If `tool_orchestrator` returns `finish_reason=stop` with nonblank text and no
  tool calls, store that text as an internal `tool_loop_conclusion` and return
  to the planner. It is not shown directly to the user.
- If `tool_orchestrator` returns `finish_reason=stop` with blank/null content
  and no tool calls, treat it as provider failure and use the existing retry
  policy.
- Prompt/token budgets should be generalized and product-safe, not
  tenant-configurable.
- Vague price preferences such as cheaper, economical, premium, or best value
  are ranking/context signals unless the user provides a numeric amount with a
  clear currency.
- Required QA must evaluate both token efficiency and behavior efficiency.

## Current Findings Driving This Phase

- Attempts `831`, `836`, and `843` produced structured content with actionable
  `turn_action` values, but the current backend marked them failed because
  `NativeToolOrchestratorPhase` expected tool calls for product/recommendation
  cases.
- Attempt `835` was a valid failure: OpenRouter returned no tool calls and null
  content.
- `OrchestrationDecision.response_format/0` has missing `description` fields on
  several schema properties, making the contract less clear for the model.
- `LLM.Tools` also has nested tool schema fields without descriptions. Tool
  schemas are model-facing prompts and should be documented like response
  schemas.
- `PromptBuilder.build_tool_orchestrator/4` currently carries planner-like
  context into tool attempts. Phase 42 should make the tool phase smaller and
  more purpose-built.
- `PlannedWorkflow.run_native_tool_workflow/3` currently uses the native tool
  phase as a combined planner/tool/final-handoff component. Phase 42 should
  make the workflow dispatcher explicit.

## Target Workflow

```text
planner
  -> answer_now
  -> needs_clarification
  -> needs_final_answer
  -> tool_assessment
       -> tool_orchestrator
            -> tool_calls -> execute server tools -> planner_after_tools
            -> stop text  -> store tool_loop_conclusion -> planner_after_tools
            -> blank stop -> retry/fail
       -> planner_after_tools
            -> answer_now
            -> needs_clarification
            -> needs_final_answer
            -> tool_assessment
```

### Attempt Shape Matrix

| Phase | Tools | Tool Choice | Response Format | Structured Outputs | Purpose |
| --- | --- | --- | --- | --- | --- |
| `planner` | no | omitted | strict planner JSON schema | true | Decide `turn_action` from compact context. |
| `tool_orchestrator` | yes | `auto` | omitted | omitted | Ask the model whether it needs app data and which read-only tool to call. |
| `planner_after_tools` | no | omitted | strict planner JSON schema | true | Interpret tool evidence/conclusion and choose next action. |
| `final_answer` | no | omitted unless admitted as harmless | strict final-answer JSON schema | true | Produce visible Spanish answer and selected product ids. |

OpenRouter provider policy should remain visible in audit for every attempt.
Tool attempts should still use the production OpenRouter provider filters and
fallback policy, including `require_parameters:true` for request parameters that
are present.

### Turn Action Semantics

- `answer_now`: direct visible answer, no final answer attempt. Only for simple
  non-catalog turns.
- `needs_clarification`: direct visible question, no final answer attempt. Use
  when the model can identify the minimum missing detail.
- `tool_assessment`: run `tool_orchestrator`.
- `needs_final_answer`: run strict `final_answer`.

Product recommendation, comparison, price, availability, and product follow-up
turns should normally end through `needs_final_answer` when product evidence is
available, because final answer owns product-card selection.

### Tool Round Counting

A "tool round" should mean:

- one `tool_orchestrator` attempt, plus
- one `planner_after_tools` attempt after tool calls or tool conclusion.

Under that definition:

- Two tool rounds are about four loop attempts, plus the initial planner and
  optional final answer.
- Three tool rounds are about six loop attempts, plus the initial planner and
  optional final answer.

So the maximum total with a final answer is:

- two rounds: up to six LLM attempts,
- three rounds: up to eight LLM attempts.

The implementation should keep the tenant's existing maximum native tool rounds
as the loop cap, but audit both "tool rounds" and total LLM attempts so costs are
obvious.

## Token Economy Design

Do not make these budgets tenant-configurable in Phase 42. Use stable defaults
that work for most ecommerce sessions and verify them with QA.

### Planner Context

Include:

- Latest user message.
- Last three redacted transcript messages, including assistant messages.
- Compact session summary when present.
- Compact deterministic memory/current active intent.
- Active product references when needed for follow-up.
- Compact tool-loop summary/conclusion when this is `planner_after_tools`.

Exclude:

- Full tool schemas.
- Full final-answer grounding evidence.
- Provider routing details.
- Large product JSON unless it is a compact active-product reference.

### Tool-Orchestrator Context

Include:

- Latest user message.
- Compact planner decision and constraints.
- Minimal active product references needed to resolve follow-up.
- Native tool schemas.
- The previous tool result only when continuing the OpenRouter tool loop.

Exclude:

- Full final-answer prompt.
- Full recent transcript unless needed as a small follow-up window.
- Final answer schema.
- Large memory blocks and older summaries.

### Planner-After-Tools Context

Include:

- Latest user message.
- The preceding planner decision.
- Compact tool results, `tool_chain_summary`, and/or `tool_loop_conclusion`.
- Last three redacted messages for conversational continuity.

Exclude:

- Native tool schemas.
- Final-answer rendering policy.
- Raw provider output.

### Final-Answer Context

Include:

- Latest user message.
- Last five redacted messages or compact summary if the session is longer.
- Final-answer role/rules.
- Tenant expertise needed for customer-facing answer.
- `catalog_evidence`, validated tool summary, and tool-loop conclusion.
- Planner state/action guidance.

Exclude:

- Native tool schemas.
- Provider routing metadata.
- Hidden reasoning or raw provider output.
- Full transcript beyond the bounded window/summary.

## Non-Goals

- No Cerebras-native tool loop.
- No new cart, checkout, reservation, order mutation, product mutation, or
  support handoff behavior.
- No tenant-configurable prompt windows for Phase 42.
- No product-card rendering from planner or tool phases.
- No backend rewriting of valid LLM-authored `answer_text`.
- No permanent transcript expansion.
- No new frontend framework or JSON viewer dependency.

## Sprint 1: Contracts, Schemas, And Request Shape Baseline

**Goal**: Make model-facing contracts explicit before changing the workflow.

**Demo/Validation**:

- Focused tests show exact OpenRouter request bodies per phase.
- Schema-description tests fail when model-facing JSON schema fields lack
  useful descriptions.

### Task 1.1: Add Schema Description Coverage Test

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/orchestration_decision.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `test/chatbot_hub_ve/llm/model_facing_schema_description_test.exs`
- **Description**: Add a recursive test that checks every
  `json_schema.schema.properties.*` field and every OpenRouter tool parameter
  property has a useful `description`, with a narrow allowlist only for trivial
  structural containers if needed.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `evidence_status`, `recommendation_intent`, `semantic_fit`,
    `missing_information`, `should_answer_with_products`, product identity
    fields, price filter fields, ranking fields, and live facts fields all have
    Spanish descriptions.
  - Descriptions tell the model what the field means, not only the type.
  - Tests cover nested object and array item properties.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/model_facing_schema_description_test.exs`

### Task 1.2: Define Phase 42 Request Shape Assertions

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Add tests for the four request shapes:
  `planner`, `tool_orchestrator`, `planner_after_tools`, and `final_answer`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Planner and planner-after-tools send strict `response_format` plus
    `structured_outputs:true` and do not send tools.
  - Tool orchestrator sends `tools`, `tool_choice:auto`, and admitted
    `parallel_tool_calls:false`; it does not send `response_format` or
    `structured_outputs`.
  - Final answer sends strict `response_format` plus `structured_outputs:true`
    and no tools.
  - Attempt metadata and I/O audit show these flags clearly.
- **Validation**:
  - Focused OpenRouter request builder and widget controller tests.

### Task 1.3: Rename Audit Language Without Breaking Data

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_audit_live.ex`
  - `lib/chatbot_hub_ve_web/live/admin/llm_attempt_live.ex`
  - related admin LiveView tests
- **Description**: Make audit labels reflect duties: `planner`,
  `tool_orchestrator`, `planner_after_tools`, and `final_answer`.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Existing historical phases remain readable.
  - New Phase 42 attempts show their duty and request shape.
  - Attempt detail pages make total attempt count, tool rounds, and skipped
    final-answer states clear.
- **Validation**:
  - Focused LiveView tests.

## Sprint 2: Planner-First Dispatcher

**Goal**: Make the planner the only structured routing authority.

**Demo/Validation**:

- `Hola` completes in planner only.
- A broad product request routes to tool assessment without running final
  answer first.
- A product clarification routes to a visible planner clarification.

### Task 2.1: Add Phase 42 Planner Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Align the planner schema around `turn_action` and remove
  pseudo-tool fields from the OpenRouter production path.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `turn_action` supports `answer_now`, `needs_clarification`,
    `tool_assessment`, and `needs_final_answer`.
  - Product-card fields are absent from planner output.
  - Planner schema descriptions explain that product rendering belongs to final
    answer.
  - `answer_now` is valid only for simple non-catalog turns.
- **Validation**:
  - Planner decision unit tests for each `turn_action`.

### Task 2.2: Build Compact Planner Prompt Budget

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/llm/prompt_budget.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Implement the default planner context window: latest user,
  last three redacted messages, compact summary/memory, active product refs, and
  compact tool summary when present.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Planner prompt manifests show transcript range and estimated token count.
  - Planner does not include tool schemas or final-answer grounding by default.
  - The prompt still includes enough recent assistant context to resolve
    follow-ups.
- **Validation**:
  - Prompt builder tests covering short, long, and follow-up sessions.

### Task 2.3: Replace Native Tool Fast Path Dispatcher

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
- **Description**: Route all OpenRouter native turns through planner first.
  Planner terminal actions append messages; tool/final actions continue the
  workflow.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - `answer_now` and `needs_clarification` create a skipped answer step with
    `final_effort=planner_only`.
  - `tool_assessment` starts a tool round.
  - `needs_final_answer` starts final answer without tool orchestrator.
  - Product-card rendering is impossible from planner-only paths.
- **Validation**:
  - Focused runtime tests and widget controller test for simple greeting.

## Sprint 3: Tool-Orchestrator Tool-Only Loop

**Goal**: Make tool orchestration a native OpenRouter tool-calling duty with no
strict content schema.

**Demo/Validation**:

- Tool attempts send no `response_format`.
- Valid `tool_calls` execute even if content is present or says ready.
- Nonblank stop text becomes an internal conclusion and returns to planner.

### Task 3.1: Split Tool-Orchestrator Prompt From Planner Prompt

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Build a compact tool-only prompt containing the latest user
  message, planner decision/constraints, minimal active product refs, and tool
  schemas.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - The prompt does not include final-answer instructions or response schema
    instructions.
  - The prompt does not duplicate long transcript/memory blocks.
  - The prompt tells the model to emit `tool_calls` when application data is
    needed, or concise internal conclusion text when no tool is useful.
- **Validation**:
  - Prompt manifest and token estimate tests.

### Task 3.2: Implement Tool-Only Orchestrator Request

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: Remove response-format validation from tool attempts and
  handle `finish_reason`/`tool_calls` according to native tool semantics.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `message.tool_calls` has priority over content.
  - Blank/no-content stop without tool calls is a provider failure.
  - Nonblank stop without tool calls is stored as `tool_loop_conclusion`.
  - The current `missing_native_tool_call` failure path is removed from
    nonblank stop conclusions.
- **Validation**:
  - Runtime tests for tool calls, content plus tool calls, nonblank stop
    conclusion, and blank stop failure.

### Task 3.3: Execute Tools And Loop Back To Planner

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/tool_chain_summary.ex`
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: After each tool execution or tool conclusion, build compact
  tool state and return control to `planner_after_tools`.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Tool results remain tenant-scoped and read-only.
  - Tool state includes compact evidence, failed tool count, selected tool
    names, round number, and conclusion text when present.
  - No final answer is generated directly from the tool phase.
  - Max tool rounds are enforced and audited.
- **Validation**:
  - Runtime tests for one-round and multi-round loops.

## Sprint 4: Planner-After-Tools And Final Answer Boundary

**Goal**: Make the planner interpret tool state, and make final answer the only
phase that selects product cards.

**Demo/Validation**:

- Sufficient evidence routes to final answer.
- Insufficient/ambiguous evidence routes to a friendly clarification.
- Final answer cards render only from valid tenant catalog product ids.

### Task 4.1: Add Planner-After-Tools Prompt And Phase

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: Reuse the planner structured schema with a compact
  `tool_state` layer after each tool round.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - The planner-after-tools request sends no tools.
  - It includes latest user, previous planner decision, last three messages,
    and compact tool state.
  - It can choose any valid `turn_action`.
  - It records `workflow_phase=planner_after_tools`.
- **Validation**:
  - Focused runtime tests for each post-tool `turn_action`.

### Task 4.2: Keep Product Cards In Final Answer

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Enforce that product-backed recommendations go through
  final answer and selected-product validation.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Final answer schema descriptions cover all fields, including nested
    product identity keys.
  - Valid selected products render cards from backend facts.
  - Invalid selected products retry/fail through contract handling without
    backend rewriting valid `answer_text`.
  - Planner-only product-card rendering is impossible.
- **Validation**:
  - Final answer and presentation validation tests.

### Task 4.3: Final Prompt Token Budget

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Keep final-answer context focused on visible response
  quality and grounded evidence.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Final answer receives latest user, last five messages or compact summary,
    tenant expertise, strict final role/rules, catalog evidence, tool summary,
    and planner guidance.
  - It does not receive native tool schemas or provider routing metadata.
  - Prompt manifests show compact token estimates and transcript range.
- **Validation**:
  - Prompt builder tests and admin prompt manifest checks.

## Sprint 5: Token And Behavior Evaluation

**Goal**: Prove the new workflow is more understandable and token-conscious
than the mixed native schema/tool path.

**Demo/Validation**:

- A local evaluation command reports attempt counts, estimated tokens, and
  behavior outcomes for representative turns.
- The report distinguishes planner-only, clarification, one-tool-round, and
  multi-tool-round paths.

### Task 5.1: Add Workflow Token Efficiency Report

- **Location**:
  - `lib/mix/tasks/chat.workflow_eval.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_eval.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_eval_test.exs`
- **Description**: Add a local deterministic/fake-provider evaluation runner
  for representative chat turns.
- **Dependencies**: Sprints 2-4.
- **Acceptance Criteria**:
  - Reports per-phase estimated input tokens, output tokens when available,
    attempt count, tool round count, and final status.
  - Covers simple greeting, broad product recommendation, follow-up cheapest
    available item, ambiguous price/currency, and no-evidence clarification.
  - Does not require live provider calls by default.
- **Validation**:
  - `mix chat.workflow_eval --provider fake --suite phase42`

### Task 5.2: Add OpenRouter Live QA Script Mode

- **Location**:
  - existing staging/QA mix tasks or `lib/mix/tasks/chat.workflow_eval.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a capped OpenRouter mode for staging QA that records
  exact attempt paths and token usage without overusing provider calls.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - QA can run a four-turn OpenRouter session and print concise attempt ids,
    phases, provider names, route models, status, token usage, and URLs to
    attempt detail pages.
  - The script respects known rate limits and uses the staging widget/backend
    path where practical.
  - Output is compact enough to paste into implementation notes.
- **Validation**:
  - Dry-run/fake tests locally.
  - Capped staging run during Sprint 6.

### Task 5.3: Audit Attempt Counting And Token Labels

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_audit_live.ex`
  - `lib/chatbot_hub_ve_web/live/admin/llm_attempt_live.ex`
  - related admin tests
- **Description**: Ensure admin audit makes skipped phases, loop attempts, and
  provider token usage clear.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Skipped final-answer rows do not copy planner token usage in a misleading
    way.
  - Tool rounds and total LLM attempts are visible.
  - Token estimates and provider usage are labeled distinctly.
- **Validation**:
  - Focused LiveView/admin tests.

## Sprint 6: Staging Rollout And OpenRouter Proof

**Goal**: Deploy the new workflow and prove it on the real OpenRouter widget
path.

**Demo/Validation**:

- Four-turn OpenRouter widget QA passes.
- Admin audit shows a clear per-attempt path for every step.
- Token efficiency report is attached to the phase completion notes.

### Task 6.1: Feature-Gate And Roll Out Phase 42 Workflow

- **Location**:
  - `config/runtime.exs`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - tenant settings/runtime route tests
- **Description**: Gate the Phase 42 workflow behind the existing planned/native
  OpenRouter configuration so it can be enabled on staging and rolled back
  quickly.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Staging tenant can use the Phase 42 path.
  - Local/fake provider tests still pass.
  - Cerebras strict planner/final path remains functional.
- **Validation**:
  - Focused runtime tests.
  - `mix precommit`.

### Task 6.2: Deploy Staging

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - deployment files already used by the project
- **Description**: Commit, deploy, and verify health before live QA.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Staging deploy finishes successfully.
  - `/up` and authenticated admin health checks pass.
  - No migration surprises; if no migration is needed, confirm that explicitly.
- **Validation**:
  - Staging health commands from the runbook.

### Task 6.3: Four-Turn OpenRouter Widget QA

- **Location**:
  - Staging widget
  - Admin chat audit
  - Admin attempt inspector
- **Description**: Run one OpenRouter chat session through a deeper behavior and
  token-efficiency QA.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Turn 1: `Hola` completes as planner-only `answer_now`.
  - Turn 2: broad product recommendation either asks a focused
    `needs_clarification` or runs planner, tool orchestrator with
    `search_catalog`, planner-after-tools, and final answer when the planner
    determines evidence is needed.
  - Turn 3: follow-up cheapest/available question uses existing context and
    tools only if needed, then final answer or a focused clarification.
  - Turn 4: ambiguous budget/currency or insufficient evidence produces a
    friendly `needs_clarification`.
  - Each attempt has a working admin attempt detail path with request/output
    JSON, provider path, status, token usage, and workflow phase.
  - Token usage and attempt count are documented in completion notes.
- **Validation**:
  - Manual staging widget QA.
  - Admin attempt detail review for each attempt.

## Testing Strategy

- Start with focused unit tests for request-shape assertions, schema
  descriptions, planner decisions, and tool orchestrator result handling.
- Add characterization tests before removing current mixed schema/tool behavior.
- Use fake providers for deterministic local workflow tests.
- Run focused tests after each sprint:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- Run `mix precommit` before deployment.
- Run OpenRouter live QA only after local tests pass and staging is healthy.

## Potential Risks And Gotchas

- Total attempts can increase when a product turn needs multiple tool rounds.
  Mitigation: keep tool prompts small, cap tool rounds, audit total attempts and
  token estimates, and avoid sending full transcript/tool schemas to phases that
  do not need them.
- A tool-only attempt can return stop text that is not useful enough for the
  planner. Mitigation: keep it internal, bound it, store it for audit, and let
  planner-after-tools decide whether to clarify, call another tool, or finalize.
- Removing response schema from tool attempts may uncover provider-specific
  malformed tool-call behavior. Mitigation: keep request I/O audit, provider
  path stats, and existing retry/fallback controls.
- Planner-only clarifications can sound too mechanical if prompt duties are too
  rigid. Mitigation: require Spanish friendly `answer_text` in the planner
  schema and test clarifications through widget QA.
- Historical audit rows will still contain older mixed phases. Mitigation:
  audit UI should preserve historical labels and only use new labels for new
  attempts.
- Product-card validation can reject all model-selected products even when text
  is valid. Mitigation: retry according to contract policy and never invent
  backend prose as a replacement.

## Rollback Plan

- Keep the existing native orchestration feature gate/config branch until Phase
  42 passes staging QA.
- If OpenRouter tool-only behavior regresses, disable the Phase 42 workflow for
  staging/production and return to the previous Phase 40 mixed native tool path.
- If only final-answer card validation regresses, keep planner/tool changes but
  roll back the final-answer presentation change set.
- If prompt token usage grows too much, roll back prompt budget changes while
  keeping request-shape tests and schema-description tests.
- No database migration is expected unless implementation chooses to persist new
  evaluation artifacts. Prefer existing attempt metadata/audit tables for this
  phase.
