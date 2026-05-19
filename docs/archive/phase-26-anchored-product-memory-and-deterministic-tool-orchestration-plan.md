# Plan: Phase 26 Anchored Product Memory And Deterministic Tool Orchestration

**Generated**: 2026-05-18
**Estimated Complexity**: High
**Status**: Completed

## Overview

Phase 26 improves answer quality where Phase 25 intentionally stopped: product
claims, follow-up intent, tool results, and live facts must all be anchored to
real catalog identity before the assistant says it found or recommends a
product.

The phase is driven by the latest staging QA finding:

- the shopper described a humidity/wall-paint problem;
- a vague follow-up asked the assistant to verify if any article could help;
- retrieval for the latest short message was weak and returned unrelated
  products;
- the final answer claimed it found a useful product even though the validated
  presentation was `none` and no product card/citation was selected.

Phase 25 added a guard for the immediate safety issue. Phase 26 designs the
proper architecture so the assistant can answer better instead of only refusing
unsafe product claims.

The target architecture is provider-independent:

```text
latest user message
+ active conversation memory
+ anchored product memory
+ compact/recent context
+ planner normalized intent
+ deterministic server-side tool chain
+ merged product/live-fact grounding
= final strict JSON answer with selected product identities only
```

Provider tools remain disabled for the terminal final-answer attempt in this
phase. Cerebras and OpenRouter should follow the same backend workflow: planner
structured JSON decides intent/tool needs, the Hub executes read-only tools
deterministically, and the final answer receives only validated grounding.

## Prerequisites

- Phase 25 completed and archived.
- The read-only e-commerce contract remains the boundary: catalog/product detail
  and live facts only.
- No cart, checkout, order mutation, product mutation, or support handoff
  behavior is introduced in this phase.
- Current deterministic server-side tool modules exist:
  - `search_products`
  - `get_product_context`
  - `get_live_facts`
- Current final-answer structured output contract exists and already rejects or
  strips unsupported visible product claims when no selected product validates.
- Existing admin chat/turn audit, prompt manifests, workflow steps, retrieval
  traces, and usage accounting remain the operator truth.

## Settled Decisions

- Phase 26 should prefer deterministic server-side tool orchestration over
  provider final-answer tool calls, even when OpenRouter supports tools and
  structured output together.
- Product memory must store only anchored identities such as `external_id` and
  `sku`, plus bounded sanitized labels needed for audit.
- A vague follow-up such as "incluyelo" or "verifica si tienes algo" can use
  previous product context only when a prior product was selected from validated
  grounding.
- If the prior product was only described by the model and not anchored to a
  real product, it must not become durable product memory.
- Product memory has two scopes: `active_product_context` for the current user
  intent and `prior_product_context` for recently anchored products. Prior
  products are injected only when the planner marks the new turn as related or
  the shopper explicitly references the prior product.
- The assistant should not imply cart mutation. It can recommend, show product
  cards, and tell the shopper to open the product card, but actual cart/checkout
  mutation remains out of contract. Avoid wording such as "agregar", "incluir
  en tu compra", "reservar", or "comprar" until a future cart contract exists.
- The final answer must select product cards only from the merged candidate set
  produced by deterministic retrieval/tool execution.
- Phase 26 live QA uses Cerebras only until OpenRouter credits are restored.
- `get_live_facts` should run for the top `1-3` likely-shown candidates after
  search/context enrichment, not for every weak candidate.
- Phase 26 uses one small linked-chat tool-stress QA. The broad realistic
  conversation quality corpus and model-tuning matrix are deferred to Phase 27.
- The terminal final-answer attempt remains tool-free. If the model proposes a
  product that is not in the validated candidate set, the Hub rejects or
  downgrades the product claim instead of running a post-answer tool lookup and
  appending cards.

## Sprint 1: Anchored Product Memory Contract

**Goal**: Make product continuity explicit, bounded, and safe before changing
planner/tool behavior.

**Demo/Validation**:
- Open a chat session audit and see anchored products discussed, selected,
  rejected, and last recommended.
- A product is remembered only if it came from validated grounding or a selected
  product card.
- A model-invented product name is not stored as product memory.

### Task 1.1: Define anchored product memory fields
- **Location**:
  `lib/chatbot_hub_ve/chat/session_memory.ex`,
  `lib/chatbot_hub_ve/chat/memory.ex`,
  tests under `test/chatbot_hub_ve/chat/`.
- **Description**: Extend session memory with bounded anchored product state:
  last selected products, products discussed, rejected/no-match product intents,
  and last supported catalog decision. Store product identity using
  `external_id` and/or `sku`, not only title text.
- **Dependencies**: Phase 25 session-memory structure.
- **Acceptance Criteria**:
  - Anchored products are tenant-scoped and bounded.
  - Product entries include source metadata such as selected card, tool result,
    or final answer.
  - Non-anchored product names from assistant text are ignored.
- **Validation**:
  - DataCase tests for anchored, duplicate, stale, and invented product cases.

### Task 1.2: Add product-memory audit surface
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`.
- **Description**: Show anchored product memory in session and turn audit without
  exposing raw prompts or secrets.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Operators can see which product identities are safe to reuse.
  - The audit distinguishes selected products from weak retrieved candidates.
  - The audit explains why invented/unanchored products are not reusable.
- **Validation**:
  - LiveView tests for product-memory rendering and empty states.

### Task 1.3: Feed anchored product memory into prompt manifests
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/prompt_manifest.ex`,
  prompt-builder tests.
- **Description**: Add a compact product-memory layer to planner and final-answer
  manifests so follow-up turns can see prior selected products without copying a
  full transcript.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Product-memory token cost is measured in manifests.
  - Planner and final-answer layers use the same anchored identities.
  - The layer remains absent when no product is safely anchored.
- **Validation**:
  - Prompt manifest tests for included/excluded anchored products.

## Sprint 2: Planner Follow-Up Rewriting And Tool Intent

**Goal**: Make the planner better at turning vague, typo-heavy, or contextual
shopper messages into actionable product discovery without blindly trusting the
latest message alone.

**Demo/Validation**:
- A vague follow-up like "verifica si tienes algo" becomes a normalized search
  that includes the active problem and constraints from memory.
- A follow-up like "incluyelo" resolves to a prior selected product only if that
  product was anchored.
- Planner output remains strict JSON and provider-portable.

### Task 2.1: Extend planner contract with product-context intent
- **Location**:
  `lib/chatbot_hub_ve/chat/planner_decision.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  planner tests.
- **Description**: Extend planner output to represent product-memory reuse and
  follow-up search rewriting. Keep the output compact and strict; do not expose
  provider tool-call schemas to the final answer.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Planner can return a corrected `normalized_query` using active memory.
  - Planner can indicate that a prior anchored product should be reused.
  - Planner cannot request unbounded or unknown tools.
- **Validation**:
  - Tests for typo-heavy Spanish, vague follow-ups, anchored reuse, and
    no-anchor refusal.

### Task 2.2: Add deterministic follow-up query builder
- **Location**:
  `lib/chatbot_hub_ve/chat/`,
  tests under `test/chatbot_hub_ve/chat/`.
- **Description**: Convert planner decision, current message, active memory, and
  anchored product memory into a bounded search query for `search_products`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - The query includes useful constraints such as problem, material, use case,
    and regionally corrected wording when available.
  - The query excludes stale unrelated product constraints.
  - Query text is persisted in safe manifests and retrieval traces.
- **Validation**:
  - Unit tests for humidity wall, bathroom fixture, electrical, and unrelated
    topic-shift examples.

### Task 2.3: Track planner quality diagnostics
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  workflow-step metadata, admin LiveViews.
- **Description**: Record whether the planner used latest-only intent,
  memory-augmented intent, anchored product reuse, or no-anchor fallback.
- **Dependencies**: Tasks 2.1-2.2.
- **Acceptance Criteria**:
  - Operators can see why a tool query was formed.
  - Diagnostics do not expose raw customer text beyond sanitized stored content.
- **Validation**:
  - DataCase and LiveView tests for planner diagnostics.

## Sprint 3: Deterministic Server-Side Tool Chain

**Goal**: Replace one-shot search-only behavior with a small deterministic
read-only tool chain that can search, enrich product context, and refresh live
facts before the final answer.

**Demo/Validation**:
- A product-related turn records `planner -> tool/search -> tool/context ->
  tool/live_facts -> answer` when each step is available and needed.
- The final answer sees merged candidates with full product context and live
  facts, not only initial RAG snippets.

### Task 3.1: Introduce a server tool orchestration module
- **Location**:
  `lib/chatbot_hub_ve/llm/tool_plan_executor.ex` or a new sibling module,
  tests under `test/chatbot_hub_ve/llm/`.
- **Description**: Convert planner intent into an ordered deterministic tool
  chain. Keep the final answer provider-tools disabled.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - The orchestrator supports search, product-context enrichment, and optional
    live facts.
  - Live facts run only for the top `1-3` likely-shown candidates unless a
    future phase explicitly broadens that budget.
  - Every tool result is tenant-scoped and bounded.
  - Tool failures degrade to honest final-answer context instead of hidden
    hallucination risk.
- **Validation**:
  - Unit tests for full success, partial failure, no results, and no live-facts
    connection.

### Task 3.2: Merge product candidates deterministically
- **Location**:
  `lib/chatbot_hub_ve/rag/context.ex`,
  `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`,
  RAG/tool tests.
- **Description**: Merge initial RAG results, planner search results, product
  context, and live facts into a single ordered candidate set.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Tool-found products can outrank weak initial RAG when the planner query is
    stronger.
  - Duplicate products collapse by `external_id`/`sku`.
  - Candidate order is stable and auditable.
- **Validation**:
  - Tests for weak initial RAG corrected by tool search.

### Task 3.3: Persist tool-chain audit metadata
- **Location**:
  workflow steps, LLM attempt metadata, retrieval traces, admin LiveViews.
- **Description**: Show tool chain, query, candidate counts, selected products,
  live-facts status, and failure/degraded reason in chat/turn audit.
- **Dependencies**: Tasks 3.1-3.2.
- **Acceptance Criteria**:
  - Operators can reconstruct exactly why the final candidate set existed.
  - Failed live facts are visible without failing the whole answer when catalog
    context remains useful.
- **Validation**:
  - Admin operation tests and LiveView rendering tests.

## Sprint 4: Final Answer Grounding Invariants

**Goal**: Ensure the final answer can only recommend, compare, or refer to
products that exist in the merged candidate set.

**Demo/Validation**:
- Unsupported product claims are prevented by architecture, not only by the
  Phase 25 text guard.
- Product cards match named products in the answer.
- Add-to-cart language remains absent while the contract is read-only.

### Task 4.1: Tighten final-answer prompt layers around candidate identities
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`.
- **Description**: Make final-answer candidate identity rules explicit and
  compact: selected products must be from the merged candidate list; if no exact
  candidate is adequate, use `card_mode=none` or safe alternatives.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Final answer cannot select products outside candidate identities.
  - The response format stays provider-compatible.
  - Prompt text remains concise enough for the selected budget.
- **Validation**:
  - Prompt-builder and presentation tests.

### Task 4.2: Add no-cart-mutation language guard
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  widget/admin tests as needed.
- **Description**: Prevent visible language that implies the assistant added
  something to cart or purchase while the product contract is read-only.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - The assistant can say a product card is available to open.
  - The assistant cannot say it already added, included, reserved, or purchased
    an item.
  - Existing product card UX remains unchanged.
- **Validation**:
  - Focused normalization tests.

### Task 4.3: Add card/text alignment diagnostics
- **Location**:
  admin activity/session audit, recommendation presentation metadata.
- **Description**: Persist lightweight diagnostics for named-product/card
  consistency so QA can score answer quality without reading raw provider data.
- **Dependencies**: Tasks 4.1-4.2.
- **Acceptance Criteria**:
  - Admin can see `card_mode`, selected identities, selected card count, and any
    issue code.
  - Activity surfaces card mismatch and unsupported-claim counts.
- **Validation**:
  - DataCase tests for diagnostics and rollup inputs.

## Sprint 5: Small Tool-Stress QA Harness

**Goal**: Prove the Phase 26 product-memory and tool-chain behavior with one
focused linked-chat QA, while leaving the full conversation-quality corpus for
Phase 27.

**Demo/Validation**:
- Run a deterministic fake-provider scenario locally.
- Run one Cerebras-only live linked chat after deploy, respecting the `5` RPM
  limit and current daily/token quota.
- Verify that planner rewrite, search, product context, top `1-3` live facts,
  final card selection, and no-cart wording are auditable from the admin.

### Task 5.1: Define one linked-chat tool-stress scenario
- **Location**:
  `lib/mix/tasks/assistant.evaluate.ex`,
  evaluation fixtures under `test/support` or `priv/evaluation`.
- **Description**: Add a compact `6-8` user-turn scenario that stresses the new
  server tool chain: vague opening request, typo/regional wording, product
  recommendation, anchored follow-up, related topic shift, no-match case, safe
  alternative, and confirmation without cart mutation language.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - The scenario includes the humidity/wall-paint QA failure as a regression
    moment.
  - The scenario has expected qualitative assertions for groundedness, product
    memory, card alignment, live-facts use, and no unsupported cart wording.
  - The dry run shows request count, max RPM pacing, and token budget before
    live execution.
- **Validation**:
  - Dry-run command shows planned turn count, provider attempts, and token
    budget.

### Task 5.2: Score product-memory and tool-chain dimensions
- **Location**:
  evaluation modules, admin/evaluation output.
- **Description**: Score groundedness, no invented products, card alignment,
  prior-product reuse, stale-product avoidance, live-facts use, clarification
  behavior, and cost.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Each score is explainable from stored safe audit data.
  - Failures link to session/turn IDs for manual inspection.
  - The scorer distinguishes tool-chain failures from answer-quality failures.
- **Validation**:
  - Unit tests for scorer behavior.

### Task 5.3: Run bounded Cerebras staging smoke
- **Location**:
  staging runbook and verification notes.
- **Description**: Run one small live Cerebras scenario after deploy. Use more
  than `6-8` turns only if the implementation needs extra validation, and pace
  requests to avoid the `5` RPM Cerebras limit.
- **Dependencies**: Tasks 5.1-5.2.
- **Acceptance Criteria**:
  - Live smoke does not exceed the approved daily/token budget.
  - Results show whether Phase 26 improved the known product-grounding failure.
  - Manual QA instructions are clear.
- **Validation**:
  - `mix assistant.evaluate` dry-run and live run output.

## Sprint 6: Deployment, Documentation, And Rollback

**Goal**: Ship Phase 26 safely and leave operators with clear audit and rollback
paths.

**Demo/Validation**:
- Staging deploy is healthy.
- Admin audit can explain product memory, planner rewrite, server tools,
  selected products, and final answer diagnostics.
- The roadmap and runbook document the new workflow.

### Task 6.1: Update runbooks and admin copy
- **Location**:
  `docs/deployment/staging-runbook.md`,
  `docs/next-integration-roadmap.md`,
  admin LiveViews.
- **Description**: Document the new workflow, live QA steps, provider budget
  expectations, and how to read product-grounding diagnostics.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Operators can explain a product recommendation from admin audit alone.
  - Manual QA knows what counts as pass/fail.
- **Validation**:
  - Docs review plus LiveView smoke.

### Task 6.2: Deploy and smoke Phase 26
- **Location**:
  staging deployment.
- **Description**: Stop Kamal staging first, deploy, run health, browser smoke,
  evaluation dry-run, and one approved live QA smoke.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `/up` is healthy.
  - Browser widget smoke passes.
  - Evaluation output is stored in the plan verification notes.
- **Validation**:
  - `mix precommit`;
  - compact Playwright smoke;
  - bounded live evaluation.

### Task 6.3: Finalize plan and roadmap
- **Location**:
  `docs/phase-26-anchored-product-memory-and-deterministic-tool-orchestration-plan.md`,
  `docs/next-integration-roadmap.md`.
- **Description**: Record verification notes, open residual risks, and next
  natural phase.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Phase 26 has a clear PASS/partial/fail audit trail.
  - Deferred items are explicit and not hidden in implementation notes.
- **Validation**:
  - Docs diff review.

## Testing Strategy

- Focused unit tests for planner decision normalization, follow-up query
  building, tool orchestration, candidate merging, and response presentation.
- DataCase tests for tenant-scoped product memory, live-facts enrichment,
  retrieval traces, workflow metadata, and admin audit data.
- LiveView tests for product memory, tool-chain diagnostics, and card alignment
  display.
- Browser smoke for widget product cards and no unsupported product/add-to-cart
  language.
- Evaluation harness dry-run before any live provider spend.
- One bounded live staging smoke only after local tests and deploy pass.

## Potential Risks & Gotchas

- Letting the planner request product-context tools by ID before search creates
  a dependency problem. The safer route is planner intent plus deterministic Hub
  resolution of IDs after search.
- Anchored product memory can become stale if topic changes are not respected.
  Product memory must be tied to active intent and prior-topic boundaries.
- Live facts can fail independently from catalog search. The final answer should
  say prices/stock are unavailable only when facts truly failed, not when catalog
  context is enough for a general recommendation.
- The staging catalog is multi-niche, so weak semantic matches are expected.
  Phase 26 must measure corrected search quality and not assume every RAG miss is
  a model failure.
- More tool context can improve quality but increase input tokens. Manifest and
  evaluation output must show whether the added cost is justified.
- Provider-specific final-answer tools may be useful later, but enabling them now
  would make Cerebras and OpenRouter behavior diverge and complicate audit.

## Rollback Plan

- Disable expanded deterministic tool orchestration first and return to the
  Phase 25 planner/search/final-answer path while keeping the product-claim
  guard.
- Disable anchored product memory injection while keeping persisted audit rows
  readable.
- Keep final-answer provider tools disabled throughout rollback.
- Preserve added audit fields/tables if introduced; stop writing new values
  before considering data cleanup.
- Fall back to Phase 25 browser/widget behavior without deleting chat sessions,
  messages, summaries, attempts, retrieval traces, or product documents.

## Deferred To Phase 27

- Build the full realistic conversation quality corpus from current manual-QA
  cases and generated long-form store conversations.
- Compare provider/model quality and cost after OpenRouter credits are restored.
- Tune planner and final-answer prompts against the broad corpus instead of
  optimizing only for one tool-stress smoke.
- Revisit whether provider-native final-answer tool calls add enough value to
  justify the extra provider divergence and audit complexity.
- Revisit cart/checkout language only after a new read/write commerce contract
  exists.

## Execution Notes

**Completed**: 2026-05-19

### Implementation Summary

- Added active/prior anchored product memory in `Chat.Memory`, stored in bounded
  session-memory metadata and injected into prompt manifests only when a product
  has catalog identity (`external_id` or `sku`).
- Added admin audit surfaces for active/prior product context in chat-session
  audit and server-tool result details in turn workflow-step audit.
- Tightened planner instructions so product, recommendation, comparison,
  verification, alternative, and catalog follow-up turns use deterministic
  `search_products` planning instead of trusting the latest message alone.
- Kept provider final-answer tools disabled. The Hub performs server-side
  deterministic search, product-context enrichment, and top `1-3` live-facts
  enrichment before the terminal structured JSON answer.
- Added attempt metadata for server tool usage on answer attempts:
  `server_tool_names`, `server_tool_result_count`, and
  `server_tool_failed_count`.
- Added a read-only cart-language guard that strips wording implying cart,
  purchase, reservation, or checkout mutation while preserving validated
  product cards.
- Added `mix assistant.evaluate --tool-smoke` plus
  `AssistantEvaluation.tool_smoke_dry_run/3` and
  `AssistantEvaluation.run_tool_smoke/3`. The live tool smoke now fails if the
  linked chat never exercises server tools.
- Documented Phase 26 staging commands in
  `docs/deployment/staging-runbook.md`.

### Local Verification

- PASS: `mix test test/chatbot_hub_ve/chat/memory_test.exs test/mix/tasks/assistant_evaluate_test.exs test/chatbot_hub_ve/chat/recommendation_presentation_test.exs test/chatbot_hub_ve/llm/tool_plan_executor_test.exs test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  with `42 tests, 0 failures`.
- PASS: `mix test test/chatbot_hub_ve/admin_operations_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs test/chatbot_hub_ve/chat_turn_test.exs`
  with `26 tests, 0 failures`.
- PASS: final `mix precommit` with `396 tests, 0 failures`.

### Staging Verification

- PASS: staging deploy completed after the required
  `kamal app stop -d staging`.
- PASS: `curl -fsS http://82.39.186.26:34160/up` returned
  `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Chromium widget smoke:
  `cd .qa/web && npm test -- --project=chromium tests/staging-widget.spec.mjs`
  with `3 passed`.
- PASS: Phase 26 dry run:
  `tool_smoke_dry_run("ten_g6PuNsp2Cjaz4cpT", "http://82.39.186.26:34159", daily_attempt_limit: 120, prompt_budget_mode: "8k", rpm_limit: 5, token_budget: 420_000)`
  planned `1` linked chat, `6` turns, and `12` maximum provider requests.
- PASS: guarded live Cerebras tool smoke:
  - session: `chat_sess_ApRlyiV-DvMpDecvk0MQJvRZ`
  - route: `cerebras/gpt-oss-120b`
  - provider requests: `12`
  - attempt IDs: `439..450`
  - tokens: `26193` input, `1548` output
  - server-tool turns: `3`
  - server tools: `search_products`
  - server-tool result count: `15`
  - server-tool failed count: `0`
  - live-facts statuses: `skipped`, `succeeded`
  - failure summary: `{}`
  - plain-text compliance: `pass`
- PASS: audit query confirmed answer attempts with server tools store
  `server_tool_names=["search_products"]`, `server_tool_result_count="5"`,
  `retrieval_mode="vector+server_tools"`, and
  `live_facts_status="succeeded"`.
- PASS: session memory audit confirmed anchored prior product context with
  `external_id="spree_product_98"` and `sku="DEMO-FER-014"` for
  `Teflon sellador pack x3`; visible-title-only products are not anchored.

### Residual Notes

- The evaluation harness uses direct chat-session messages, so the staging
  smoke session has `total_turns=0` and no widget `ChatTurn` rows. Real widget
  manual QA still records child turns and workflow-step diagnostics. Phase 27
  should decide whether the broad corpus should run through the widget-turn
  path for closer admin UX parity.
- The final live smoke had `recommendation_card_uses=1` and
  `unsupported_product_answers=2`; those are expected manual-review signals for
  the multi-niche staging catalog, not runtime failures. Phase 27 owns broad
  answer-quality tuning.
