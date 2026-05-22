# Phase 32: Evidence-Oriented Planner And Final Answer Hardening

**Generated**: 2026-05-22
**Estimated Complexity**: Medium-High
**Status**: Planned

## Overview

Phase 32 fixes the latest staging widget QA failure where the assistant returned
a customer-visible internal action:

> "Voy a buscar opciones que cuesten menos de 15 USD..."

The issue is not primarily native provider tool calling. The issue is that the
final customer answer was allowed to be incomplete. The improved architecture
keeps the current production-like workflow shape and makes it stricter,
evidence-oriented, and cheaper:

```text
simple non-catalog turn, no RAG:
  planner -> validated simple customer answer

clarification turn, no RAG:
  planner -> validated clarification question

catalog/evidence turn:
  planner -> deterministic server evidence/RAG -> structured final_answer

long chat when required:
  compaction -> planner -> deterministic server evidence/RAG -> structured final_answer
```

This consolidates the runtime around one deterministic public workflow contract:
`planned_answer`. The old `direct_answer` and `planned_tool_answer` paths should
be removed from tenant-facing configuration and evaluator workflows during this
phase, with compatibility handling only as needed for existing stored metadata.
Native provider tools are not required for the final answer path.

The main changes are:

- Make the planner more granular about catalog intent, evidence needs, price
  filters, comparison criteria, and final-answer effort.
- Allow a tightly validated planner fast path for very simple non-catalog
  answers so some turns remain one LLM request. All semantic interpretation,
  including greetings, thanks, closings, price, compatibility, recommendation,
  and follow-up intent, comes from the planner model and is then validated by
  backend contracts.
- Replace vague `search_products` output with a compact server-owned
  `tools_evidence` package for the final answer.
- Keep product/card answers in strict structured JSON so the server can validate
  selected product identity and widget cards deterministically.
- Reject or fail-safe customer-visible final answers that say they are about to
  search, review, or check later.
- Raise planner reasoning to medium by default and let the planner select
  medium or high final-answer effort for catalog answers.
- Avoid RAG before the planner. RAG/search/live facts run only after the planner
  determines that evidence is actually required.

## Provider Research Baseline

Live probes on 2026-05-22 clarified provider behavior:

- Cerebras `gpt-oss-120b` supports native tool calls and structured outputs as
  individual capabilities, but rejects `tools` with `response_format` in the
  same request:
  `"tools" is incompatible with "response_format"`.
- Direct Groq `openai/gpt-oss-120b` rejects JSON/structured mode with
  tool/function calling:
  `"json mode cannot be combined with tool/function calling"`.
- OpenRouter `openai/gpt-oss-120b` accepts `tools` and `response_format`
  together when unsupported parameters such as `parallel_tool_calls` are not
  sent. If the model emits a native tool call, the provider response contains
  `tool_calls` and no final JSON answer. A model-written final answer from tool
  results still requires a second provider request.

Conclusion: native provider tools do not solve this phase's cost and quality
goal. The provider-agnostic path is structured planning, deterministic server
evidence, and structured final answers.

## Goals

- Make `planned_answer` the only active production-like workflow contract.
- Remove tenant-facing and evaluator use of `direct_answer` and
  `planned_tool_answer`; keep only compatibility normalization for legacy stored
  settings or historical audits where necessary.
- Keep simple non-catalog turns to at most one LLM request when safe.
- Keep clarification-only turns to at most one planner request when missing
  information blocks safe evidence collection.
- Keep most catalog turns to two LLM requests:
  planner plus final answer, with server evidence in between at no LLM cost.
- Make budget, price, comparison, availability, and relevance requests use
  deterministic server evidence before final answer.
- Prevent "voy a buscar", "dejame revisar", "estoy buscando", and similar
  incomplete action language from being persisted or displayed as completed
  customer answers.
- Keep strict structured JSON for product/card final answers.
- Keep all e-commerce tools read-only.

## Non-Goals

- Do not add a new admin workflow option.
- Do not keep multiple live workflow selectors after this phase.
- Do not switch the default flow to native provider tool calling.
- Do not add Groq provider work in this phase.
- Do not rely on OpenRouter native tools for correctness.
- Do not add cart, checkout, order mutation, product mutation, or human handoff.
- Do not build admin score dashboards.
- Do not fine-tune model weights.
- Do not solve every route-selection issue from Phase 31; focus on answer
  completeness and evidence quality.

## Target Runtime Contract

### Planner First

For `planned_answer`, the planner runs before any catalog RAG/search. The planner
prompt uses bounded recent context, memory, summary, and tenant planning
guidance, but it does not receive or trigger RAG unless the turn needs evidence.
This avoids retrieval work for greetings, thanks, closings, general help, and
clarification-only turns.

### Fast Paths: One LLM Request

For safe non-catalog turns, the planner may return a validated customer answer
and skip RAG plus the final-answer LLM request.

For turns where evidence cannot be collected safely without one missing detail,
the planner may return a validated clarification question and skip RAG plus the
final-answer LLM request. This is allowed only when the missing detail materially
improves the next evidence search, such as ambiguous currency, unclear product
category, or a compatibility detail required to avoid hallucination.

Allowed examples:

- greeting
- thanks/closing
- very small clarification question
- "what can you help me with?" style store-assistant explanation
- "menos de 15" when currency cannot be inferred safely

Disallowed for fast path:

- product recommendations
- product comparisons
- price, stock, availability, delivery, payment, returns, or warranty claims
- anything selecting product cards
- anything needing catalog/RAG/live facts

Fast paths must be validated server-side before display. They use no cards and
record workflow metadata such as `answer_source: planner_fast_path` or
`answer_source: planner_clarification`.

### Normal Catalog Path: Two LLM Requests

For catalog/evidence turns:

```text
planner -> server evidence builder/RAG/live facts -> structured final_answer
```

The planner receives compact context and returns structured evidence intent. The
server executes deterministic read-only evidence building, including RAG/search
and live-fact enrichment only when needed. The final answer receives a compact
`tools_evidence` package and returns the existing structured answer envelope:

```json
{
  "answer_text": "...",
  "card_mode": "recommended",
  "selected_products": [
    {"external_id": "...", "sku": "..."}
  ]
}
```

The final answer must not ask the shopper to wait while it searches. The search
already happened. If evidence is partial or insufficient, the final answer must
explain the limitation and ask the smallest useful follow-up or suggest what
detail would make the next search sufficient. It must not invent products,
prices, stock, policy, delivery, or warranty facts.

### Long Chat Path

When compaction is required:

```text
compaction -> planner -> server evidence builder -> structured final_answer
```

This costs more only when the session crosses the compaction threshold. The
planner and final-answer prompts should still receive bounded context layers,
not duplicated full transcript text.

## Source Of Truth For QA

Staging is the source of truth for answer-quality and widget-path QA. The local
environment is used for lightweight parser, unit, integration, and fake-provider
checks only because local data and DB state are not representative enough for
catalog-quality decisions.

Staging QA may inspect existing staging chat sessions and create new staging
widget sessions, but reports and docs must keep only safe session/turn/trace IDs,
aggregate runtime/catalog metadata, failure labels, and bounded redacted
summaries. Do not copy full customer text, assistant text, prompts, provider
payloads, tokens, credentials, or raw transcripts into this plan or reports.

## Sprint 1: Planner Contract And Fast Path

**Goal**: Make the planner both more useful and more cost-aware without adding a
new workflow selector.

**Demo/Validation**:

- Planner can classify simple non-catalog turns as `answer_now`.
- Planner can classify catalog turns with granular evidence intent.
- Existing `planned_answer` settings remain valid.

### Task 1.1: Extend Planner Decision Schema

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Extend the planner schema with explicit completion and
  evidence fields while preserving backward compatibility with existing stored
  metadata.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Planner can return `completion_mode`:
    `answer_now`, `needs_evidence`, `needs_clarification`, or
    `cannot_answer_safely`.
  - Planner can return `catalog_intent`: `none`, `discovery`,
    `budget_filter`, `price_comparison`, `availability`, `compatibility`,
    `alternatives`, or `follow_up`.
  - Planner can return optional `price_filter` with operator, amount, currency,
    currency source, and reference-currency policy.
  - Planner can return `ranking_strategy`: `relevance`, `cheapest`,
    `premium`, `best_value`, or `neutral_comparison`.
  - Planner can return `required_evidence` such as `price`, `currency`,
    `reference_price`, `availability`, `category_fit`, and `product_identity`.
  - Planner can return `simple_answer_text` only when `completion_mode` is
    `answer_now`.
  - Planner can return `clarification_question` only when `completion_mode` is
    `needs_clarification`.
  - `recommended_final_effort` supports `medium` and `high` only in the new
    schema. Legacy stored or test responses using `low` are accepted only through
    a backward-compatibility normalizer and should be upgraded to `medium`.
  - Currency handling records whether the currency was `explicit`, `inferred`,
    or `ambiguous`.
- **Validation**:
  - Focused planner decision parser tests.
  - Prompt preview tests prove the schema is rendered correctly.

### Task 1.2: Use Planner-First Medium Reasoning

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Move planned workflow planner reasoning from the simple/low
  policy to a medium policy and make `planned_answer` run the planner before
  RAG/search. Keep this prompt compact so the higher effort does not duplicate
  final-answer cost.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Planner attempts use medium reasoning for live planned workflows.
  - Planner prompt still uses bounded recent context, memory, compact summary,
    and tenant planning context.
  - Planner prompt does not trigger or require catalog RAG for simple and
    clarification-only turns.
  - RAG/search/live facts run only after `completion_mode` indicates evidence is
    required.
  - Attempt metadata records planner effort safely.
- **Validation**:
  - Focused chat response tests.

### Task 1.3: Add Validated Planner Fast Paths

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: If the planner returns `completion_mode: "answer_now"`,
  `needs_tools: false`, and a valid `simple_answer_text`, complete the turn
  without RAG or a final-answer LLM request. If the planner returns
  `completion_mode: "needs_clarification"` with a valid
  `clarification_question`, complete the turn with that question when the
  missing detail is needed before evidence collection. Ambiguous no-currency
  thresholds still ask for currency, but that semantic classification should
  come from the planner and backend validation rather than from a broad regex
  pre-planner path.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Fast path is allowed only for non-catalog/simple turns.
  - Clarification path is allowed only when a missing detail blocks safe
    retrieval or filtering.
  - Fast path cannot include selected products or product cards.
  - Fast path is rejected if it mentions prices, stock, availability, internal
    IDs, provider/tool internals, or incomplete action language.
  - Workflow audit records planner and a lightweight answer step with
    `answer_source: planner_fast_path` or `planner_clarification`.
  - Provider attempt count is one for eligible model-planned simple turns.
  - No RAG retrieval trace is created for eligible simple or clarification-only
    turns.
- **Validation**:
  - Tests for greeting/thanks fast path.
  - Tests for ambiguous-currency clarification path.
  - Tests proving catalog requests cannot use fast path.
  - Tests proving the answer text is sanitized and auditable.

### Task 1.4: Consolidate To One Workflow Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/workflow.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/corpus.ex`
  - related tests and docs
- **Description**: Remove tenant-facing use of `direct_answer` and
  `planned_tool_answer`; normalize runtime configuration to `planned_answer`.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - Admin settings expose only the planned deterministic workflow for live
    assistant traffic.
  - Widget runtime defaults to `planned_answer`.
  - Evaluator workflow comparison options are removed or ignored safely.
  - Existing stored `direct_answer` and `planned_tool_answer` values are either
    migrated to `planned_answer` or normalized at the boundary with safe audit
    metadata.
  - Historical audits can still render old workflow labels without re-enabling
    those paths for new traffic.
- **Validation**:
  - Focused workflow/settings/admin tests.
  - Corpus dry-run tests proving only `planned_answer` is planned.
  - Migration/check-constraint review if database constraints change.

## Sprint 2: Deterministic Evidence Builder

**Goal**: Convert planner intent into compact, trustworthy evidence for the
final answer without additional LLM calls.

**Demo/Validation**:

- A budget request such as "opciones debajo de 15 USD" produces a compact
  evidence package with matched and filtered products.
- Evidence includes price basis, ranking basis, and insufficiency reasons.

### Task 2.1: Introduce Evidence Builder Boundary

- **Location**:
  - new `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - tests under `test/chatbot_hub_ve/chat/evidence_builder_test.exs`
- **Description**: Add a server-side evidence builder that consumes the planner
  decision and tool execution options, then runs only the required RAG/search
  and live-fact work to produce compact `tools_evidence`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Evidence builder is tenant-scoped.
  - It reuses existing RAG, catalog, and live-facts boundaries.
  - It owns catalog RAG/search execution for `planned_answer`; there is no
    pre-planner RAG for ordinary planned turns.
  - It does not call the LLM.
  - It returns `evidence_status`: `sufficient`, `partial`, or `insufficient`.
  - It returns safe metadata only: no raw customer text beyond bounded
    normalized query, no tokens, no provider payloads.
- **Validation**:
  - Unit tests with catalog fixtures.

### Task 2.2: Add Price And Budget Filtering

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/ecommerce/price_reference.ex`
  - related tests
- **Description**: Apply deterministic price filters using explicit or safely
  inferred user currency, catalog currency, reference currency, and available
  exchange-rate metadata.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Supports operators: `<`, `<=`, `>`, `>=`, and `between`.
  - Explicit USD uses USD reference price when available, and otherwise uses
    only same-currency catalog evidence.
  - Explicit VES/bolivares uses VES catalog price when available, and otherwise
    uses only same-currency reference evidence.
  - No-currency filters are inferred only when context clearly implies USD or
    VES, such as `$`, `USD`, `dolares`, `Bs`, `VES`, `bolivares`, or a durable
    recent user constraint.
  - Ambiguous no-currency filters such as "menos de 15" produce
    `completion_mode: needs_clarification` rather than guessing because USD and
    VES thresholds are not comparable.
  - Does not invent currency conversions when reference data is missing.
  - Records products filtered out because they exceed budget.
  - Records products excluded because comparable price is missing.
- **Validation**:
  - Tests for VES price, USD reference price, missing price, and mixed evidence.

### Task 2.3: Add Ranking And Catalog-Fit Evidence

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - tests under `test/chatbot_hub_ve/chat/evidence_builder_test.exs`
- **Description**: Rank matched products by relevance, cheapest, premium,
  best-value, or neutral comparison based on planner intent and available
  evidence.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - `cheapest` sorts by comparable price when available.
  - `premium` favors higher comparable price only when the user asks for it.
  - `best_value` includes price plus category fit and availability signals.
  - If evidence is weak, evidence status is `partial` or `insufficient`, not
    overconfident.
  - Evidence includes concise `why_relevant` and `limitations` fields for final
    answer use.
- **Validation**:
  - Ranking tests.
  - Sparse-evidence tests.

### Task 2.4: Persist Safe Tool Evidence In Workflow Audit

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/workflow_step.ex`
  - admin audit tests if needed
- **Description**: Store compact evidence metadata on the existing tool workflow
  step so QA can inspect why final answer saw specific products.
- **Dependencies**: Tasks 2.1-2.3.
- **Acceptance Criteria**:
  - Workflow metadata includes evidence status, matched count, filtered count,
    ranking basis, price basis, currency source, ambiguity status, and safe
    product identities.
  - `workflow_step_metadata/1` allowlists the new evidence and fast-path fields
    so audit metadata is not silently dropped.
  - Metadata does not include full prompts, raw customer text, provider payloads,
    keys, tokens, or hidden reasoning.
- **Validation**:
  - Chat response/audit tests.

## Sprint 3: Compact Final Answer Context

**Goal**: Make the final answer trust server evidence and avoid repeated large
context.

**Demo/Validation**:

- Final-answer prompt includes compact `tools_evidence`.
- Final-answer prompt does not need native provider tools.
- Token estimates drop or stay bounded compared with the previous final prompt.

### Task 3.1: Add Evidence Prompt Layer

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Render `tools_evidence` as a compact final-answer prompt
  layer. The layer should tell the model that evidence has already been gathered
  and it must not promise future searching.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Prompt includes matched products, filtered-out summary, price basis,
    ranking basis, currency source, evidence status, and limitations.
  - Prompt omits large raw retrieval markdown when compact evidence is
    sufficient.
  - Prompt explicitly says final answer must use only matched products for
    recommendations.
  - If evidence is partial or insufficient, prompt directs the model to explain
    the limitation and ask the smallest useful follow-up or suggest what detail
    would make the next evidence search sufficient.
- **Validation**:
  - Prompt builder tests.
  - Prompt manifest token/source tests.

### Task 3.2: Dynamic Final Answer Effort

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Let planner/evidence choose final-answer effort while keeping
  medium as the normal default and high for risky evidence cases.
- **Dependencies**: Tasks 1.1 and 2.3.
- **Acceptance Criteria**:
  - Normal catalog answers default to medium.
  - High is used for price comparison, best-value ranking, compatibility,
    sparse/partial evidence, weak catalog fit, or long-chat after compaction.
  - Low is not emitted by the new planner schema and is not used for planned
    final answers.
  - Effort choice is recorded in workflow metadata.
- **Validation**:
  - Tests for medium and high routing.

### Task 3.3: Keep Structured JSON For Product/Card Answers

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Keep strict JSON final answers for any product/card response
  so the server can validate `answer_text`, `card_mode`, and selected product
  identity.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Product/card final answer remains structured JSON.
  - Plain text is allowed only for validated planner fast-path simple answers or
    fake/demo providers where cards are absent.
  - Selected products must exist in the evidence/grounding context.
  - Internal IDs are used only for server card selection, not shopper-visible
    answer text.
- **Validation**:
  - Presentation contract tests.

## Sprint 4: Final Answer Guardrails And Repair Policy

**Goal**: Make incomplete action language structurally invalid instead of
waiting for manual QA to catch it.

**Demo/Validation**:

- The screenshot failure cannot be persisted as a successful completed answer.
- Missing evidence is handled honestly.

### Task 4.1: Detect Incomplete Action Language

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Add contract issue detection for phrases that imply an
  internal pending action in a completed answer.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Detects Spanish variants such as `voy a buscar`, `dejame buscar`,
    `voy a revisar`, `estoy revisando`, `buscare opciones`.
  - Does not reject valid completed phrases such as `encontre estas opciones`
    or `no encontre opciones`.
  - Records safe issue label `incomplete_tool_intent_visible`.
- **Validation**:
  - Focused phrase tests.

### Task 4.2: Fail Safe When Final Answer Needs Missing Evidence

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: If final answer contains incomplete action language or
  claims it needs to search after evidence should already have run, do not show
  that answer as successful.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Completed answer cannot display `voy a buscar` style text.
  - If evidence was not run but planner marked evidence required, run evidence
    before final answer instead of letting final answer ask to search.
  - If evidence is insufficient, final answer must say the catalog evidence is
    insufficient and ask for the smallest useful missing detail rather than
    promising future search.
  - Public failure copy is safe and does not expose providers, prompts, tool
    internals, or schema details.
- **Validation**:
  - Chat response tests.

### Task 4.3: Use Existing Failed-Turn Retry For Contract Failures

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/session_controller.ex`
  - tests under `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Keep repair disabled by default. Invalid final-answer
  contract output, including incomplete internal action language, marks the
  final-answer provider attempt and widget turn as failed through the existing
  safe retry path. No assistant message is persisted for the invalid answer.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - No repair is used for normal quality improvement or by default for contract
    failures.
  - The failed final-answer attempt records a safe contract failure label.
  - The widget turn exposes an existing safe public failed/retry state, not the
    invalid answer text.
  - A later explicit retry re-runs the normal planned workflow instead of trying
    to patch the invalid visible text in place.
  - If repair is ever enabled later, max one repair attempt per turn and the
    repair prompt receives only compact schema/error summary plus compact
    evidence, not duplicated full context.
- **Validation**:
  - Tests for disabled/default behavior.
  - Widget turn retry tests proving invalid text is not persisted.

## Sprint 5: Evaluation Corpus And Staging QA

**Goal**: Prove the improved workflow fixes the manual QA failure while staying
cost-aware.

**Demo/Validation**:

- Fake-provider tests prove request-count expectations.
- Staging QA exercises the real widget path.
- Reports separate quality failures from provider/runtime failures.

### Task 5.1: Add Focused Budget Regression Corpus

- **Location**:
  - new focused corpus under `priv/assistant_evaluation/corpora/`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add focused regression scenarios for budget filters,
  including under/over `15 USD`, `15 bolivares/VES`, and ambiguous `15` without
  currency.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Expects no incomplete action language.
  - Expects price/budget handling from catalog currency or USD reference price.
  - Expects ambiguous no-currency prompts to ask for currency instead of
    guessing.
  - Allows honest no-match when evidence is insufficient.
  - Forbids invented products and visible internal identifiers.
  - Records expected provider request count per scenario:
    two for normal catalog/evidence path and zero or one for planner-only
    clarification.
- **Validation**:
  - Corpus parser tests.
  - Fake-provider dry-run.

### Task 5.2: Add Simple-Turn Cost Regression Cases

- **Location**:
  - `priv/assistant_evaluation/corpora/`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add simple greeting/thanks/clarification cases that should
  complete through the planner fast path with one planner LLM request and no
  final-answer LLM request.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Reports show one provider request for eligible simple turns.
  - Catalog turns do not incorrectly use the fast path.
  - Local dry-runs distinguish planned fast-path request counts from normal
    planned catalog request counts.
- **Validation**:
  - Fake-provider execution.
  - Request-count assertions.

### Task 5.3: Run Staging QA With Current Approved Routes

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
  - safe reports under `/tmp/assistant_evaluation/` on staging
- **Description**: Run bounded staging QA after implementation. Use Cerebras
  conservatively and OpenRouter only when explicitly intended now that credits
  exist.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - No parallel live LLM calls.
  - Cerebras respects 5 RPM.
  - OpenRouter paid QA is capped and route-specific.
  - Widget does not show `voy a buscar` as completed answer.
  - Under-15-USD case shows matching products, honest no-match, or safe partial
    evidence answer.
  - Ambiguous currency case asks for currency clarification.
  - Staging chat sessions and audits are reviewed as the source of truth for
    answer quality, request count, evidence status, card alignment, and retry
    behavior.
  - Staging tenant remains restored to the general-store profile.
- **Validation**:
  - Staging widget manual QA.
  - `mix assistant.evaluate --corpus ...` bounded run.

## Sprint 6: Planner Stabilization Before Manual Live-Widget QA

**Goal**: Stabilize the shipped Phase 32 workflow against the latest staging
planner failure without expanding the scope into the larger `chat.ex` refactor.

**Sprint 7 Supersession Note**: Manual live-widget QA showed that the Sprint 6
exact-greeting guard and invalid-contract fallback made the assistant feel
robotic and hid useful provider failure evidence. Sprint 7 supersedes those two
decisions: every turn now runs through the planner model first, and invalid
planner JSON fails visibly with safe diagnostics instead of generating a
deterministic assistant answer.

**Demo/Validation**:

- Exact greetings still complete without final-answer requests, but now use one
  planner request.
- Price, compatibility, broad recommendation, and event/use-case prompts go
  through the planner instead of regex-based semantic classification.
- Superseded by Sprint 7: a schema-valid but business-invalid planner response
  fails the public widget turn and exposes admin diagnostics.
- The deployed staging backend is ready for manual live-widget QA.

### Task 6.1: Make Price Filter Absence Explicit In Planner Schema

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Represent no price threshold explicitly as
  `price_filter.operator=none` with empty amount/currency fields, while keeping
  active price filters fully shaped.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - The response schema requires the nested `price_filter` fields.
  - Non-price planner decisions can include an empty or harmless partial
    `price_filter` without causing `invalid_price_filter`.
  - Actual threshold filters still require operator and amount.
  - Ambiguous threshold currency becomes a clarification before evidence.
  - System prompt guidance is general and does not encode specific user
    phrasings as production rules.
- **Validation**:
  - Focused planner decision parser tests.
  - Prompt tests or source review proving generalized wording.

### Task 6.2: Demote Complex Deterministic Regex From Primary Planning

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Keep only the exact greeting/thanks/closing deterministic
  fast path before the provider. Let the planner infer ambiguous currency,
  compatibility, broad occasion/use-case recommendations, and other semantic
  shopping intent.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Superseded by Sprint 7: exact greetings now produce one planner attempt and
    zero final-answer attempts.
  - Ambiguous price/currency prompts use one planner attempt and then a
    planner clarification.
  - Explicit price filters use planner, server evidence, and final answer.
  - Compatibility and broad recommendation prompts are not intercepted by
    deterministic regex.
  - No production prompt depends on specific example phrases from manual QA.
- **Validation**:
  - Focused chat response tests.

### Task 6.3: Add Safe Planner Contract Fallback

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: If the provider returns an invalid planner contract, record
  the provider attempt as failed for audit but complete the turn with a safe
  clarification when possible.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Superseded by Sprint 7: planner `invalid_response` with a contract failure
    becomes a failed public widget turn with retry behavior and visible admin
    diagnostics.
  - Provider timeouts, rate limits, auth failures, capacity failures, and
    invalid planner contracts use the existing failed/retry workflow.
  - Historical Sprint 6 metadata may still exist in old sessions, but new turns
    do not record `planner_source=fallback`.
- **Validation**:
  - Focused chat response tests for invalid planner contract fallback.
  - Existing failed-turn retry tests continue to cover runtime provider
    failures.

### Task 6.4: Local Verification And Staging Handoff

- **Location**:
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - staging deployment notes or handoff summary
- **Description**: Run lightweight local tests and prepare the staging backend
  for manual live-widget QA.
- **Dependencies**: Tasks 6.1-6.3.
- **Acceptance Criteria**:
  - Focused tests pass locally.
  - `mix precommit` passes unless the local environment blocks it.
  - Staging deploy succeeds.
  - The user performs the final manual live-widget QA before deciding whether
    to open Phase 33 or another Phase 32 follow-up sprint.
- **Validation**:
  - Local Mix checks.
  - Staging health check.
  - Manual live-widget QA by the user.

## Sprint 7: Planner-First Orchestration And Invalid JSON Audit

**Goal**: Remove deterministic assistant replies from the live chat workflow and
make planner contract failures observable enough to debug provider/model output
without exposing raw prompts, tokens, or full transcripts.

**Demo/Validation**:

- Every visible chat turn starts with the planner model, including greetings,
  thanks, closings, and simple store-assistant questions.
- The planner may still finish a turn without the final-answer model by
  returning a validated `answer_now`, `needs_clarification`, or
  `cannot_answer_safely` answer.
- Invalid planner JSON is recorded as a failed planner attempt and failed
  workflow step, not converted into a deterministic customer-visible fallback.
- Admin audit pages show the contract failure, JSON error position/token when
  available, response length/hash, and a bounded redacted provider-output
  excerpt for failed planner attempts.
- The live widget keeps the existing failed/retry behavior for failed planner
  contracts so manual QA can retry after inspecting the audit.

### Task 7.1: Remove Deterministic Chat Answers From Planner Workflow

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Delete the exact greeting deterministic pre-planner path and
  invalid-contract fallback answer. Let the planner decide whether a turn can
  answer immediately, needs a clarification, needs server evidence, or cannot be
  answered safely.
- **Dependencies**: Sprint 6 staging QA findings.
- **Acceptance Criteria**:
  - No customer-visible assistant message is generated without a successful
    planner attempt in the `planned_answer` workflow.
  - Simple greetings use one planner attempt and zero final-answer attempts when
    the planner returns `completion_mode=answer_now`.
  - Planner contract failures return the existing failed-turn/retry path.
  - Workflow metadata no longer records new `planner_source=deterministic` or
    `planner_source=fallback` values.
- **Validation**:
  - Focused chat response tests for planner-only simple answers.
  - Focused widget turn test for failed planner contract.

### Task 7.2: Harden Planner Contract Parsing And Diagnostics

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Treat non-JSON planner output as a real contract failure
  instead of trying to recover JSON from Markdown or surrounding prose. Attach
  safe, bounded diagnostics to `invalid_response` errors so failed attempts
  explain why structured output failed.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - `contract_failure=invalid_json` includes JSON decode position/token when
    available.
  - Failed attempt metadata includes response length, SHA-256 hash, and a
    bounded redacted excerpt of provider output.
  - Diagnostics do not include raw prompts, widget tokens, credentials,
    transcripts, or unbounded provider payloads.
  - `cannot_answer_safely` requires planner-authored customer-visible text
    rather than backend hardcoded copy.
- **Validation**:
  - Parser tests for invalid JSON diagnostics.
  - Parser tests for `cannot_answer_safely` visible text requirements.

### Task 7.3: Surface Planner Contract Failures In Admin Audit

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Add compact failed-attempt diagnostics to the session and
  turn audit attempts tables so manual QA can identify invalid JSON failures
  without querying the database directly.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Failed planner attempts show `invalid_response` and the specific contract
    failure such as `invalid_json`.
  - Admin audit shows JSON position/token, response length/hash, and redacted
    excerpt when metadata exists.
  - Existing provider correlation, pacing, retry, token, and cost columns remain
    available.
  - No raw provider request, raw prompt, token, or authorization data is
    rendered.
- **Validation**:
  - LiveView audit tests covering failed planner diagnostic rendering.
  - Browser smoke for the changed admin audit surface.

### Task 7.4: Local Checks, Commit, Staging Deploy, And Smoke QA

- **Location**:
  - local test suite
  - staging deployment
- **Description**: Verify the Sprint 7 changes locally, commit them, deploy to
  staging, and run a smoke check before handing off to manual live-widget QA.
- **Dependencies**: Tasks 7.1-7.3.
- **Acceptance Criteria**:
  - Focused tests pass.
  - `mix precommit` passes unless the local environment blocks it.
  - Staging deployment succeeds.
  - Staging health check passes.
  - User can run manual live-widget QA against the exact deployed widget/backend
    behavior.
- **Validation**:
  - Local Mix checks.
  - Admin audit browser smoke.
  - Staging health check.

## Testing Strategy

- Unit tests:
  - planner schema parsing and backward compatibility
  - planner prompt guidance
  - planner fast-path validation
  - evidence builder price filters, ranking, and sparse evidence
  - final-answer prompt evidence layer
  - final-answer incomplete action-language guard
  - presentation selected-product validation
- Integration tests:
  - simple turn completes with one LLM attempt
  - catalog budget turn completes with planner plus final answer attempts
  - catalog turn cannot use planner fast path
  - evidence-required turn runs server evidence before final answer
  - invalid final answer is not displayed as successful
- Evaluation tests:
  - under-15-USD regression
  - ambiguous-currency clarification regression
  - simple-turn request-count regression
  - failure label `incomplete_tool_intent_visible`
- Final verification:
  - Local lightweight: `mix format`, `mix compile --warnings-as-errors`, and
    focused `mix test ...`.
  - Run `mix precommit` when the local environment can support it.
  - Staging source of truth: bounded `mix assistant.evaluate --corpus ...` and
    real widget manual QA against the deployed staging server.

## Potential Risks And Gotchas

- **Planner fast path can become a loophole.** Keep it restricted to
  non-catalog responses and reject any product, price, stock, policy, or
  availability claim.
- **More granular planner schema can overfit.** Preserve compatibility and keep
  the schema small enough for stable provider behavior.
- **Evidence builder can become too complex.** Keep it deterministic and scoped:
  search, enrich, normalize prices, filter, rank, summarize evidence.
- **Price conversion can be wrong.** Use only available catalog/live reference
  prices and exchange-rate metadata. If comparable price is missing or the
  shopper omitted an ambiguous currency, ask for clarification.
- **High reasoning everywhere would waste budget.** Use medium planner by
  default, medium final answer normally, high final answer only for evidence
  risk categories.
- **Final answer can still hallucinate.** Guard with selected-product validation,
  evidence status, card alignment checks, and incomplete-action detection.
- **OpenRouter native tools are tempting but unnecessary here.** Keep native
  tool loops out of this phase unless a later route-selection plan explicitly
  needs them.
- **Removing workflow variants touches many tests and docs.** Normalize legacy
  data carefully, keep historical audit rendering, and avoid reintroducing a
  second live path through evaluator options.
- **Local QA can give false confidence.** Use local tests for contracts and
  staging for real catalog evidence, widget lifecycle, route behavior, and
  answer-quality signoff.

## Rollback Plan

- Keep `planned_answer` as the rollback anchor.
- Planner schema changes should support old responses during rollout, but
  normalize legacy `low` to `medium`.
- If fast path is risky, disable it with a feature/config flag and return every
  planned turn to evidence/final-answer phase as appropriate.
- If evidence builder causes regressions, fall back to existing
  `ToolPlanExecutor` search/enrich behavior.
- If high final-answer effort causes latency/cost issues, revert dynamic effort
  to medium while preserving evidence and guardrails.
- If workflow consolidation causes staging risk, keep compatibility aliases that
  normalize to `planned_answer` at runtime while removing them from admin and
  evaluator selection.
- Do not delete sessions, messages, summaries, attempts, retrieval traces,
  workflow steps, or corpus files.

## Completion Criteria

Phase 32 is complete when:

- Simple non-catalog planned turns can complete with one validated planner
  answer attempt.
- Clarification-only turns can complete with one validated planner question and
  no RAG/final-answer call.
- Catalog/evidence turns use planner, deterministic server evidence, and one
  structured final-answer attempt.
- Planner captures budget, price comparison, availability, ranking, and evidence
  requirements granularly enough for deterministic server evidence.
- Final answer receives compact `tools_evidence` and no longer needs native
  provider tool calls.
- The under-15-USD widget QA failure is covered by automated corpus/regression
  tests and staging QA.
- Ambiguous no-currency budget prompts ask for currency clarification.
- Completed customer answers cannot display incomplete action language.
- New tenant/evaluator traffic uses only `planned_answer`.
- Request counts, reasoning effort, evidence status, selected cards, and failure
  labels are safely auditable.
