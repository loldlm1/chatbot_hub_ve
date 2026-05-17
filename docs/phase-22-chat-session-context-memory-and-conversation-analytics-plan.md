# Plan: Phase 22 Chat Session Context Memory And Conversation Analytics

**Generated**: 2026-05-17
**Estimated Complexity**: High
**Status**: Sprint 11 evaluation complete; staging manual QA ready

## Overview

Phase 22 moves the assistant from turn-first diagnostics to chat/session-first
conversation intelligence. Phase 21 made each turn explicit and auditable;
Phase 22 makes the whole chat coherent, measurable, and cheaper to run over
many turns.

The phase borrows the strongest applicable ideas from developer-agent systems
such as Codex and OpenClaw, but adapts them for a private, multi-tenant,
read-only e-commerce chatbot:

- Treat the chat session as the primary durable thread.
- Rebuild each model request from app-owned state, not hidden provider memory.
- Keep a redacted transcript, compact summaries, recent turns, retrieval traces,
  workflow-step state, and tool results as separate context sources.
- Persist bounded conversation memory that can improve later turns:
  normalized intent, known constraints, products discussed, negative catalog
  findings, unresolved questions, and last recommendation summary.
- Expose session-level token, cost, latency, failure, and recommendation
  analytics to operators.
- Track active context budget separately from cumulative spend.
- Add context pruning and compaction guardrails starting at `8k` and `16k`
  active input-token targets before considering `32k`.
- Diagnose timeouts precisely enough to tell app transport failures from
  provider/API failures.

The implementation remains backend-first. Widget-facing behavior changes are
limited to safer answer behavior that depends on backend state, such as avoiding
repeated clarification loops and offering safe alternatives when the catalog
does not have the exact requested product.

## Prerequisites

- Phase 21 completed and archived.
- Existing chat sessions, redacted messages, session summaries, workflow steps,
  retrieval traces, LLM attempts, usage events, and admin activity pages are the
  baseline.
- Existing no-raw-transcript rule remains in force. Admin can render stored
  redacted transcript content, not raw customer text or raw provider prompts.
- E-commerce contract remains read-only. No cart, checkout, order mutation,
  product mutation, or support handoff is added in this phase.
- Staging Cerebras QA should respect observed `5` requests-per-minute behavior
  and watch for any provider hourly or token-window limits.
- Phase 22 live QA budget starts from the observed current-day usage of roughly
  `60k` Cerebras tokens and may spend up to roughly `420k` total current-day
  Cerebras tokens for automated evaluation, leaving room for manual QA.

## Settled Architecture Decisions

- Admin audit should be chat/session-first. Turn IDs remain drill-down children.
- The chat audit page may show the redacted transcript.
- Conversation memory fields are used for active context improvement and
  operator analytics, not only reporting.
- Initial memory updates are deterministic only for safety and cost control.
  A bounded structured LLM memory-extraction phase can be considered later only
  if deterministic updates are not enough.
- Initial persisted chat memory fields:
  - `normalized_intent`
  - `known_constraints`
  - `products_discussed`
  - `negative_catalog_findings`
  - `unresolved_question`
  - `last_recommendation_summary`
- Clarification control should start with a cautious rule: max one clarification
  per unresolved intent unless the customer provides new concrete information.
  This must be evaluated carefully before becoming strict default behavior.
- If the exact requested product is unsupported, the assistant should say that
  early while offering safe alternatives when catalog evidence supports them.
- Initial context-budget QA targets are `8k` and `16k` active input tokens.
  `8k` is the default baseline unless the same QA prompt set shows `16k`
  materially improves quality. `32k` remains an evaluated option, not the
  default.
- Timeout diagnostics should classify failures into precise operator-visible
  categories, including at least `transport_timeout`, `receive_timeout`,
  `provider_408`, `rate_limited`, `client_cancelled`,
  `provider_unavailable`, and `unknown_provider_failure`.
- Backend/admin correctness comes before broad widget UX changes. New
  widget-facing states are allowed only when they are public-safe and clearly
  improve shopper UX.

## Sprint 1: Chat-Session Audit Model And Metrics

**Goal**: Make a chat/session ID the primary operator audit object and compute
whole-chat diagnostics from existing durable data.

**Demo/Validation**:
- Open a tenant chat/session audit page.
- See the redacted transcript, child turns, attempts, workflow phases, retrieval
  traces, token/cost totals, and failure summary for the whole chat.
- Drill into a turn-level audit only when needed.

### Task 1.1: Define chat-session audit DTOs
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  tests under `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Add tenant-scoped functions that return safe session-level
  audit data: session metadata, redacted transcript, turns, workflow steps,
  attempts, retrieval traces, summaries, usage totals, and failure counts.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Query is tenant-scoped at every join.
  - Redacted messages are returned in sequence order.
  - Raw provider prompts, hidden reasoning, provider keys, tool arguments, and
    raw customer secrets are not returned.
  - Cumulative spend and active-context estimate are separate fields.
- **Validation**:
  - DataCase tests for tenant isolation, redaction, usage totals, and empty
    sessions.

### Task 1.2: Add chat/session analytics aggregation
- **Location**:
  `lib/chatbot_hub_ve/chat/`,
  `lib/chatbot_hub_ve/usage/`,
  `lib/chatbot_hub_ve/admin_operations.ex`
- **Description**: Compute per-chat analytics from existing attempts, messages,
  retrieval traces, and workflow steps.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Analytics include total turns, total messages, provider request count,
    input/output tokens, estimated cost, average latency, failed attempts,
    timeout/failure counts by category, unsupported-product rate, turns to first
    useful answer, and recommendation/card usage.
  - Aggregation works without requiring new raw transcript storage.
- **Validation**:
  - Focused unit tests with multiple turns and mixed success/failure attempts.

### Task 1.3: Keep turn audit as a drill-down
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
- **Description**: Preserve Phase 21 turn audit but make it subordinate to the
  chat-session audit flow.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Turn audit links back to the parent chat audit.
  - Turn audit remains useful for planner/tool/final diagnostics.
- **Validation**:
  - LiveView tests for navigation from chat audit to turn audit and back.

## Sprint 2: Admin Chat Audit UX

**Goal**: Replace turn-first operator investigation with a dense, session-first
admin workflow.

**Demo/Validation**:
- Activity page shows recent chats.
- Opening a chat shows transcript plus analytics and expandable child turns.
- Operators can identify repeated clarifications, catalog misses, timeouts, and
  token/cost growth without reading raw prompts.

### Task 2.1: Add recent chats to tenant Activity
- **Location**:
  `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`,
  `lib/chatbot_hub_ve/admin_operations.ex`,
  LiveView tests.
- **Description**: Add a Recent Chats section with session ID, last seen,
  message/turn count, provider request count, status, failure count, total
  tokens, estimated cost, and average latency.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Turn rows no longer dominate the primary Activity workflow.
  - Each row links to the chat audit page.
  - Existing recent turns/attempts can remain as secondary diagnostics.
- **Validation**:
  - LiveView render tests and no raw transcript leakage tests.

### Task 2.2: Build the chat audit LiveView
- **Location**:
  new `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  `lib/chatbot_hub_ve_web/router.ex`,
  LiveView tests.
- **Description**: Render session-level audit with compact admin sections:
  summary, analytics, redacted transcript, memory state, context budget,
  negative findings, child turns, retrieval traces, and attempts.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Transcript shows redacted content only.
  - Child turns are expandable or grouped without overwhelming the page.
  - Tokens and estimated cost are visible at both chat and turn levels.
  - Failure classification is operator-visible and concise.
- **Validation**:
  - LiveView tests for transcript, analytics, links, empty state, and secrecy.

### Task 2.3: Add context-budget panel
- **Location**:
  chat audit LiveView, context estimation modules.
- **Description**: Show current active-context estimate by source:
  system/expertise, summary, recent transcript, RAG context, planner state, tool
  results, and final answer contract.
- **Dependencies**: Task 2.2 and Sprint 3 estimators.
- **Acceptance Criteria**:
  - Operators can see why a chat is expensive before the next message.
  - Estimate distinguishes active next-turn tokens from cumulative spent tokens.
- **Validation**:
  - Component tests or LiveView tests for source-level context totals.

## Sprint 3: Context Budget, Compaction, And Pruning

**Goal**: Make the active prompt window explicit, measurable, and bounded before
attempting larger context windows.

**Demo/Validation**:
- Simulate long chats and see active context stay under configured targets.
- Compare `8k` and `16k` budget modes in local tests and staging QA.

### Task 3.1: Add active context estimator
- **Location**:
  `lib/chatbot_hub_ve/chat/`,
  `lib/chatbot_hub_ve/llm/prompt_budget.ex`,
  prompt-builder tests.
- **Description**: Estimate active input tokens by context source for a given
  chat/session before sending the next LLM request.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Estimator returns source-level estimates and total estimate.
  - Estimator does not require a provider request.
  - Values are close enough for budget enforcement and admin visibility.
- **Validation**:
  - Unit tests with short, medium, and long transcripts.

### Task 3.2: Add budget modes for `8k` and `16k`
- **Location**:
  `lib/chatbot_hub_ve/chat/compaction_policy.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  widget/admin settings only if necessary.
- **Description**: Define named budget profiles that decide how much summary,
  recent transcript, RAG, and tool context can be included.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `8k` and `16k` modes are deterministic and testable.
  - `32k` can be added later without rewriting the policy.
- **Validation**:
  - Prompt-budget and compaction-policy tests.

### Task 3.3: Add pruning for stale tool and retrieval context
- **Location**:
  `lib/chatbot_hub_ve/chat/`,
  `lib/chatbot_hub_ve/rag/`,
  tests under `test/chatbot_hub_ve/chat/`.
- **Description**: Keep old tool and retrieval traces in audit storage, but
  exclude stale tool/retrieval payloads from active prompt context unless they
  are still relevant to the current unresolved intent.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Audit traces remain available.
  - Active prompts do not carry stale product context indefinitely.
  - Negative findings can remain as compact memory even when raw retrieval
    payloads are pruned.
- **Validation**:
  - Long-chat prompt-builder tests.

### Task 3.4: Verify summary lifecycle against long chats
- **Location**:
  `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/local_compactor.ex`,
  compaction worker tests.
- **Description**: Validate that compact summaries preserve useful shopper
  intent and constraints while removing old irrelevant details.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Summary includes unresolved intent, constraints, products discussed, and
    negative findings.
  - Summary avoids raw secrets and obsolete product claims.
- **Validation**:
  - Compaction tests and redaction tests.

## Sprint 4: Durable Conversation Memory

**Goal**: Add bounded chat-level memory that improves future turns without
depending on provider-side hidden memory.

**Demo/Validation**:
- Ask several related questions in one chat.
- The assistant uses prior context without re-asking answered questions.
- Admin shows the memory fields that influenced the answer.

### Task 4.1: Add chat memory schema
- **Location**:
  new schema under `lib/chatbot_hub_ve/chat/`,
  migration under `priv/repo/migrations/`,
  tests under `test/chatbot_hub_ve/chat/`.
- **Description**: Add tenant-scoped persistent chat memory for
  `normalized_intent`, `known_constraints`, `products_discussed`,
  `negative_catalog_findings`, `unresolved_question`, and
  `last_recommendation_summary`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Memory is bounded by field size and item counts.
  - Memory stores redacted/normalized text only.
  - Memory is scoped by tenant and chat session.
  - Memory can be recalculated or repaired from redacted transcript and audit
    traces if needed.
- **Validation**:
  - Changeset, tenant-isolation, redaction, and repair-path tests.

### Task 4.2: Update memory deterministically after each completed turn
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  new memory updater modules,
  tests under `test/chatbot_hub_ve/chat_response_test.exs`.
- **Description**: After final answer storage, update chat memory using safe
  deterministic signals plus validated existing LLM output metadata where
  available. Do not add a separate memory-extraction LLM call in the initial
  implementation.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Products recommended or discussed are recorded by safe product/citation
    identifiers and display titles.
  - Negative catalog findings are recorded when retrieval/final presentation
    confirms no exact product.
  - Memory update failures do not fail the shopper response but are auditable.
- **Non-goal**:
  - No extra LLM memory extractor in the initial Phase 22 implementation.
- **Validation**:
  - Success, no-product, retry, and invalid-response tests.

### Task 4.3: Feed memory into prompt assembly
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  tests under `test/chatbot_hub_ve/chat/prompt_builder_test.exs`.
- **Description**: Add a compact memory message to planner and final-answer
  context so the model knows what has already been established.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Planner receives enough memory to avoid repeated clarifications.
  - Final answer receives products discussed, negative findings, and unresolved
    question state.
  - Memory contribution is token-bounded by budget mode.
- **Validation**:
  - Prompt-builder tests for memory inclusion and trimming.

### Task 4.4: Add memory repair command/task
- **Location**:
  new Mix task under `lib/mix/tasks/`,
  admin operations if needed.
- **Description**: Add a repair path to rebuild chat memory from redacted
  transcript, retrieval traces, assistant metadata, and workflow steps.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Repair can run per tenant/session.
  - Repair does not require raw transcripts.
- **Validation**:
  - Mix task tests and dry-run output tests.

## Sprint 5: Clarification And Unsupported-Product Policy

**Goal**: Make the assistant stop asking unnecessary questions and give earlier,
more useful unsupported-product answers with safe alternatives.

**Demo/Validation**:
- In a long chat where the customer asks for an unsupported product category,
  the assistant says so early and suggests safe alternatives when available.
- It does not ask repeated clarifying questions for the same unresolved intent.

### Task 5.1: Add clarification budget policy
- **Location**:
  new policy module under `lib/chatbot_hub_ve/chat/`,
  prompt builder and planner tests.
- **Description**: Track whether the assistant has already asked a clarification
  for the current unresolved intent and expose that to the planner/final answer.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Default rule permits at most one clarification per unresolved intent unless
    the customer gives new concrete information.
  - Rule can be relaxed during QA if answer quality regresses.
  - Policy is visible in chat audit.
- **Validation**:
  - Multi-turn tests for repeated ambiguous prompts and new-information prompts.

### Task 5.2: Add negative-finding early-exit guidance
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  planner and response tests.
- **Description**: Tell planner/final answer when the current chat already has a
  negative catalog finding for the same intent, so it should not keep asking the
  same question.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Assistant can say exact product is not currently in catalog.
  - Assistant offers safe alternatives only when retrieved products support
    them.
  - Assistant does not invent compatibility or use cases.
- **Validation**:
  - Tests for exact miss, safe alternative, and unsafe alternative rejection.

### Task 5.3: Add recommendation/card consistency metrics
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  analytics modules.
- **Description**: Track whether assistant text and product cards are aligned:
  selected products, card count, no-card unsupported answers, and repeated card
  recommendations.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Chat audit reports card usage and mismatches.
  - Evaluation harness can score recommendation/card alignment.
- **Validation**:
  - Unit tests and evaluation harness tests.

## Sprint 6: Precise Failure And Timeout Diagnostics

**Goal**: Stop treating all timeouts as the same failure and make provider vs
app-side failures diagnosable.

**Demo/Validation**:
- Recent attempts show precise timeout/failure classes in admin.
- Operators can tell whether a Cerebras request failed before response, returned
  provider `408`, hit rate limit, or was cancelled by the client.

### Task 6.1: Preserve transport failure reason safely
- **Location**:
  `lib/chatbot_hub_ve/llm/providers/cerebras.ex`,
  `lib/chatbot_hub_ve/llm/providers/open_router.ex`,
  provider tests.
- **Description**: Store safe metadata for transport errors, including elapsed
  wall time, configured timeout, request phase, route, and exact safe reason
  such as `recv_timeout` or `etimedout`.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - No provider keys, raw prompts, or raw response bodies are stored.
  - Attempts can distinguish app receive timeout from provider HTTP timeout.
- **Validation**:
  - Provider tests for transport timeout, provider `408`, rate limit, and
    unavailable responses.

### Task 6.2: Add normalized failure taxonomy
- **Location**:
  `lib/chatbot_hub_ve/llm/error.ex`,
  `lib/chatbot_hub_ve/llm/attempts.ex`,
  admin operations.
- **Description**: Add operator-facing categories while preserving existing
  retryable/non-retryable behavior.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Categories include `transport_timeout`, `receive_timeout`, `provider_408`,
    `rate_limited`, `client_cancelled`, `provider_unavailable`, and
    `unknown_provider_failure`.
  - Route fallback behavior remains based on typed runtime failures.
- **Validation**:
  - Error mapping and attempt metadata tests.

### Task 6.3: Add failure analytics to chat audit
- **Location**:
  admin operations and chat audit LiveView.
- **Description**: Show failure counts by category, phase, provider, route, and
  time window at the chat level.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Chat audit clearly shows whether failures cluster in planner, tool, or final
    answer.
  - Activity page can surface chats with recent failures.
- **Validation**:
  - LiveView tests and admin operation tests.

## Sprint 7: Evaluation Harness And Token-Bounded QA

**Goal**: Prove that session memory, context budgeting, and clarification policy
improve real chat quality without uncontrolled token spend.

**Demo/Validation**:
- Run an automated evaluation matrix that compares baseline Phase 21 behavior to
  Phase 22 memory/context behavior at `8k` and `16k`.
- Stay within the configured Cerebras budget and rate limits.

### Task 7.1: Expand evaluation to multi-turn chats
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `lib/mix/tasks/assistant.evaluate.ex`,
  tests under `test/chatbot_hub_ve/operations/`.
- **Description**: Add scripted multi-turn scenarios for unsupported products,
  typo/colloquial Venezuelan phrasing, repeated clarification risk, safe
  alternatives, product comparison, and long-context memory.
- **Dependencies**: Sprints 3-5.
- **Acceptance Criteria**:
  - Evaluation reports per-chat and per-turn metrics.
  - Evaluation records tokens by active context source and cumulative spend.
  - Evaluation can run with a hard total token budget and RPM throttle.
- **Validation**:
  - Harness tests and dry-run output tests.

### Task 7.2: Add `8k` vs `16k` QA matrix
- **Location**:
  evaluation harness and docs.
- **Description**: Compare answer quality, repeated clarification rate,
  unsupported-product handling, active context size, and token/cost tradeoffs
  between `8k` and `16k`.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Matrix can recommend whether staging should use `8k` or `16k` default.
  - `32k` remains an explicit future test if `16k` is insufficient.
- **Validation**:
  - Bounded live QA, manual review notes, and evaluation summary.

### Task 7.3: Add rate and token budget controls for live QA
- **Location**:
  evaluation harness, runbook docs.
- **Description**: Enforce a conservative Cerebras throttle and token-spend
  budget for automated QA.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Default automated Phase 22 QA respects observed `5` RPM behavior.
  - Evaluation can stop before current-day Cerebras usage exceeds roughly
    `420k` total tokens.
  - The harness reports remaining budget for manual QA.
- **Validation**:
  - Dry-run budget tests and one bounded staging live run.

### Task 7.4: Add manual QA checklist
- **Location**:
  `docs/deployment/staging-runbook.md`,
  Phase 22 audit section.
- **Description**: Document manual storefront QA flows and what to inspect in
  the chat audit page.
- **Dependencies**: Tasks 7.1-7.3.
- **Acceptance Criteria**:
  - Manual QA covers chat continuity, unsupported-product handling, safe
    alternatives, timeout diagnostics, card alignment, and token budget.
- **Validation**:
  - Documentation review and post-deploy QA notes.

## Sprint 8: Staging Rollout And Rollback

**Goal**: Deploy Phase 22 safely, validate admin and live chat behavior, and
keep an explicit rollback path to Phase 21 behavior.

**Demo/Validation**:
- Deploy staging after stopping Kamal first.
- Run migrations, native tests, browser smoke, and bounded live multi-turn QA.
- Manual QA inspects the new session-first audit page.

### Task 8.1: Migration and compatibility rollout
- **Location**:
  migrations, schemas, release commands.
- **Description**: Add any new chat-memory/session-analytics tables with safe
  defaults and no long blocking locks.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Existing sessions continue to render without memory rows.
  - Backfill/repair is optional and tenant-scoped.
- **Validation**:
  - Migration tests or focused local migration review.

### Task 8.2: Deploy and smoke
- **Location**:
  staging deployment workflow.
- **Description**: Stop Kamal first, deploy, run health checks, compact browser
  smoke, and admin chat-audit smoke.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - `/up` passes.
  - Staging storefront widget loads.
  - Admin chat audit renders recent sessions.
- **Validation**:
  - `mix precommit`, compact Chromium smoke, staging health checks.

### Task 8.3: Bounded live QA
- **Location**:
  evaluation harness and phase audit log.
- **Description**: Run multi-turn Cerebras QA within token and rate limits, then
  record results and manual QA expectations.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Automated QA does not exceed the agreed token budget.
  - Timeout/failure classification is visible in admin.
  - Manual QA has enough budget left for storefront testing.
- **Validation**:
  - Live evaluation summary and audit log.

## Sprint 9: Deterministic Tool Plan And Stable Product Cards

**Goal**: Replace provider-driven tool calls and transient citation-card
selection with one deterministic runtime contract: planner JSON, server-side
read-only tool execution, and terminal structured answer JSON.

**Demo/Validation**:
- Planner emits a validated `tool_plan` array instead of one `tool_goal`.
- Backend executes all requested read-only tools server-side, up to the number
  of registered tools.
- Final answer never calls provider tools and selects cards by stable product
  identity.
- Manual QA cannot reproduce the class of bug where the answer names one
  product but the widget renders another product card.

### Task 9.1: Replace single `tool_goal` with bounded `tool_plan`
- **Location**:
  `lib/chatbot_hub_ve/chat/planner_decision.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  tests under `test/chatbot_hub_ve/chat/`
- **Description**: Redesign the planner response schema to return a list of
  server-side tool requests, with `maxItems` equal to the registered read-only
  tool count.
- **Dependencies**: Sprints 1-8.
- **Acceptance Criteria**:
  - Planner schema supports a shape like:
    ```json
    {
      "answer_kind": "grounded",
      "needs_tools": true,
      "tool_plan": [
        {"tool": "search_products", "query": "teflon sellador gotera", "limit": 5},
        {"tool": "get_product_context", "external_id": "spree_product_98"},
        {"tool": "get_live_facts", "products": [{"external_id": "spree_product_98"}]}
      ],
      "needs_clarification": false,
      "recommended_final_effort": "medium",
      "normalized_query": "sellador para gotera"
    }
    ```
  - `tool_plan` only accepts known registered read-only tools.
  - `maxItems` is derived from the tool registry, not a hardcoded arbitrary
    small cap.
  - Unknown tools, invalid parameters, duplicate unsafe work, and write-like
    operations are rejected before execution.
- **Validation**:
  - Unit tests for valid zero-tool, one-tool, and all-tools planner outputs.
  - Contract tests for malformed plans and unknown tool names.

### Task 9.2: Execute planner tools deterministically server-side
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/llm/tool_executor.ex`,
  new or existing server-side tool-plan module under `lib/chatbot_hub_ve/llm/`
- **Description**: Remove the separate provider tool-call LLM attempt from the
  default widget workflow. Execute the validated planner `tool_plan` locally
  using existing read-only tool modules.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Provider `tools` are disabled for the final answer on Cerebras and
    OpenRouter.
  - Tool execution remains tenant-scoped and read-only.
  - Each tool has a bounded timeout and safe failure mode.
  - Tool results are compacted before being sent to the final answer attempt.
  - Tool results are auditable as redacted summaries, not raw hidden prompts or
    sensitive arguments.
- **Validation**:
  - Tests proving tool execution is skipped when `tool_plan=[]`.
  - Tests proving all registered read-only tools can be executed when requested.
  - Failure tests for partial tool failure, timeout, and invalid parameters.

### Task 9.3: Merge RAG and tool results into stable candidate products
- **Location**:
  `lib/chatbot_hub_ve/rag/`,
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  `lib/chatbot_hub_ve/chat.ex`
- **Description**: Build a single deduplicated candidate set from initial RAG
  results and server-side tool results before the final answer attempt.
- **Dependencies**: Task 9.2.
- **Acceptance Criteria**:
  - Candidate products are keyed by stable identity: `external_id` and `sku`,
    not only transient `P1`, `P2`, etc.
  - The final answer receives compact candidate rows with title, category,
    stock/purchasable status, price, URL, and safe evidence snippets.
  - Duplicate chunks for the same product collapse into one card candidate.
  - Candidate ordering preserves the strongest evidence while allowing tool
    search results to correct weak initial retrieval.
- **Validation**:
  - Unit tests for dedupe, ordering, and identity preservation.
  - Regression test for the “answer says teflon, card shows socks” failure
    class.

### Task 9.4: Make the final answer terminal and product-identity based
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  provider request assembly, fake provider tests, staging QA cases.
- **Description**: Update final answer structured output so card selection uses
  stable product identities from the merged candidate set.
- **Dependencies**: Task 9.3.
- **Acceptance Criteria**:
  - Final answer schema selects cards with stable product references such as
    `selected_products: [{"external_id": "...", "sku": "..."}]`.
  - Backend validates every selected product against the merged candidate set.
  - If validation fails, the response safely degrades to no cards or a
    retryable internal failure according to the existing widget behavior.
  - The final answer request never enables provider tools, even on providers
    that support tools plus structured output.
- **Validation**:
  - Contract tests for valid selected products, unknown products, duplicate
    products, and no-card answers.
  - Widget smoke proving rendered cards match the answer text.

### Task 9.5: Simplify tenant runtime workflow selection
- **Location**:
  tenant assistant settings, admin runtime profile display, evaluation harness,
  docs.
- **Description**: Make the normal tenant runtime one deterministic workflow:
  `planner -> server_tools -> answer`. Keep direct single-answer mode only as
  an internal benchmark or emergency fallback, not as the normal tenant-facing
  choice.
- **Dependencies**: Tasks 9.1-9.4.
- **Acceptance Criteria**:
  - Admin no longer exposes ambiguous `planned_answer` vs
    `planned_tool_answer` behavior for normal live widget QA.
  - Audits show planner decision, server tool plan/results, candidate set, and
    final answer as distinct phases.
  - Existing sessions and attempts remain readable in admin.
- **Validation**:
  - Admin operation tests and LiveView smoke.
  - Evaluation harness can still run a direct-answer baseline explicitly.

## Sprint 10: Prompt Architecture And Deterministic Freshness Hardening

**Goal**: Make the planned workflow easier for models to follow, keep
tenant-specific behavior out of global prompts, and move volatile product
freshness into deterministic server-side enrichment before the final answer.

**Demo/Validation**:
- Compare planner/final-answer prompt previews before and after the refactor.
- Run a product-discovery turn where planner chooses only `search_products`,
  server-side enrichment adds current facts, and the final answer sees the
  merged grounded context.
- Inspect the compiled effective prompt in admin without exposing raw provider
  prompts or unredacted customer text.

### Task 10.1: Reduce the planner-visible tool surface to discovery only
- **Location**:
  `lib/chatbot_hub_ve/chat/planner_decision.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`,
  `lib/chatbot_hub_ve/rag/`
- **Description**: Make `search_products` the normal planner-selected tool for
  commerce discovery. Keep ID-based product enrichment as deterministic
  server-side work after candidate discovery instead of asking the planner to
  guess `external_id` or `sku` values it may not know yet.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - The planner-visible tool contract no longer requires the model to choose
    ID-dependent enrichment tools for the normal product-discovery path.
  - Search-discovered candidates are enriched server-side with available live
    facts before the final answer attempt.
  - The final answer receives one merged grounding context with current fact
    status for all enriched candidates.
  - ID-based helper functions may remain internal implementation details, but
    they are not required for normal planner output.
- **Validation**:
  - Contract tests proving valid planner output can contain only
    `search_products`.
  - Regression test proving products discovered by search are enriched before
    final answer grounding.
  - Failure test proving unavailable live facts degrade honestly instead of
    causing invented claims.

### Task 10.2: Refactor prompt assembly into compact Markdown instruction layers
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/tenant_expertise.ex`,
  prompt-builder tests,
  docs.
- **Description**: Replace paragraph-style global prompts with concise,
  auditable Markdown sections that separate role, hard rules, answer format,
  recommendation policy, conversation style, and tenant expertise.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - Planner and final-answer prompts use short stable Markdown headings and
    bullets instead of dense prose blocks.
  - Hard safety/grounding rules remain separate from style and tenant-specific
    expertise.
  - Tenant expertise compiles into a clearly subordinate Markdown section and
    does not repeat global system invariants.
  - Prompt text stays bounded and version-reviewable.
- **Validation**:
  - Prompt snapshot/contract tests for global prompts and compiled expertise.
  - Context-estimator tests updated for the new prompt structure.

### Task 10.3: Generalize planner language handling for all tenant niches
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/tenant_expertise.ex`,
  planner tests.
- **Description**: Remove hardcoded ferreteria-specific examples from the
  global planner prompt. Express the rule generically in Spanish, including
  `errores ortograficos`, informal phrasing, regional variants, and nearby
  semantics. Feed the planner a bounded planner-safe tenant expertise subset
  when expertise is enabled.
- **Dependencies**: Task 10.2.
- **Acceptance Criteria**:
  - Global planner instructions are niche-agnostic.
  - Store-specific aliases, preferred terms, common intents, and clarification
    heuristics come from tenant expertise rather than global prompt literals.
  - Planner-safe expertise includes only the fields needed to improve planning
    and excludes unrelated operator notes when they would add noise.
  - Disabled expertise preserves normal generic behavior.
- **Validation**:
  - Planner prompt tests for generic language handling.
  - Tenant expertise tests for enabled/disabled planner subsets.
  - Multi-niche fixtures proving one store's vocabulary is not leaked into
    another store's planner context.

### Task 10.4: Add a bounded assistant voice layer
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/tenant_expertise.ex`,
  docs.
- **Description**: Add a concise system-owned assistant voice layer inspired by
  the useful separation in OpenClaw's `SOUL.md`: voice, stance, and brevity live
  apart from operating rules, while remaining suitable for a customer-facing
  commerce widget.
- **Dependencies**: Task 10.2.
- **Acceptance Criteria**:
  - The assistant voice is practical, warm, concise, and non-corporate without
    pretending to be a human or weakening truthfulness rules.
  - Voice rules are short enough to keep token cost bounded and are distinct
    from tenant expertise.
  - Customer-visible tone remains appropriate for public store conversations.
- **Validation**:
  - Prompt snapshot tests.
  - Focused manual QA prompts covering direct answer, clarification, no-match,
    and safe-alternative responses.

### Task 10.5: Remove legacy prompt residue and add an effective prompt preview
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  admin operations,
  relevant admin LiveViews,
  tests.
- **Description**: Remove obsolete provider-tool prompt residue left behind by
  the deterministic server-tool refactor and expose the effective prompt layers
  in admin as an auditable preview.
- **Dependencies**: Tasks 10.1-10.4.
- **Acceptance Criteria**:
  - Unused legacy tool-phase prompt code is removed or clearly quarantined for
    backwards compatibility.
  - Admin can inspect planner contract, final-answer contract, compiled tenant
    expertise, and dynamic-layer metadata separately.
  - Admin preview remains redacted and does not persist raw provider prompts or
    unredacted customer content.
  - Operators can tell which text is system-owned, tenant-owned, and
    turn-dynamic.
- **Validation**:
  - Dead-code regression tests or focused tests proving the obsolete provider
    tool prompt is not part of the normal runtime.
  - Admin LiveView tests for prompt preview, redaction, and tenant isolation.

## Sprint 11: Final Evaluation Matrix And Budget Decision

**Goal**: Evaluate the stabilized Phase 22 architecture only after the prompt
and freshness model are in their intended final shape.

**Demo/Validation**:
- Run the same QA corpus across `8k`, `16k`, and `32k`.
- Compare quality, cost, latency, card alignment, freshness, and long-chat
  continuity from one report.
- Choose the default budget only after prompt/tool hardening passes smoke QA.

### Task 11.1: Extend QA matrix to `8k`, `16k`, and `32k`
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `lib/mix/tasks/assistant.evaluate.ex`,
  `docs/deployment/staging-runbook.md`,
  this phase audit log.
- **Description**: Re-run the same multi-turn QA cases across `8k`, `16k`, and
  `32k` prompt-budget modes after deterministic tool planning is implemented.
- **Dependencies**: Sprint 10.
- **Acceptance Criteria**:
  - Matrix compares answer quality, card alignment, unsupported-product
    honesty, long-chat continuity, latency, provider request count, input/output
    tokens, and estimated cost.
  - The selected default is justified by quality per token, not only raw answer
    quality.
  - `32k` is tested as a stress/long-context candidate and is not promoted to
    default unless it materially improves quality.
- **Validation**:
  - Dry-run budget report before live QA.
  - Bounded live QA respecting Cerebras rate limits and daily token budget.
  - Manual QA checklist updated with card-alignment and long-context checks.

## Sprint 12: Single-Session Long-Chat Compaction Evaluation

**Goal**: Prove actual context-window behavior by growing one linked chat per
budget mode instead of running many short four-message chats.

**Demo/Validation**:
- Run a long-chat QA sequence where each budget mode uses exactly one chat ID.
- Verify when the chat crosses the budget's compaction trigger and force
  thresholds.
- Open the chat-session audit page and see the active context estimate, summary
  window, source message range, compression ratio, recent transcript, memory,
  attempts, and retrieval traces in one place.

### Task 12.1: Add a one-session-per-budget long-chat harness
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `lib/mix/tasks/assistant.evaluate.ex`, or a dedicated
  `assistant.compaction_evaluate` task.
- **Description**: Add a compaction-specific QA mode that creates one chat
  session per selected budget (`8k`, `16k`, `32k`) and sends a configured
  sequence of linked turns in that same session.
- **Dependencies**: Sprint 11.
- **Acceptance Criteria**:
  - Each budget mode returns one chat session ID, not one chat per prompt case.
  - The report includes total turns, visible messages, provider requests,
    attempts, input/output tokens, current summary ID, source sequence range,
    summary tokens, active context estimate, compaction decision, and failures.
  - The dry run estimates provider requests and approximate token budget before
    live execution.
  - Live mode respects Cerebras `5 RPM` behavior with global pacing, not only
    per-turn pacing.
- **Validation**:
  - Unit tests for dry-run counts and one-session-per-budget behavior.
  - Staging dry run before any live request spending.

### Task 12.2: Respect prompt-budget mode in compaction decisions
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/workers/chat_compaction_worker.ex`,
  tests under `test/chatbot_hub_ve/chat*_test.exs`.
- **Description**: Ensure `8k`, `16k`, and `32k` are used by the compaction
  decision path, scheduled summary worker, emergency local fallback, and summary
  metadata.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Provider calls using `prompt_budget_mode: "8k"` force/schedule compaction at
    the `8k` thresholds.
  - Scheduled compaction jobs carry the budget mode when available.
  - Current summaries record the budget mode used to create them.
- **Validation**:
  - Tests prove an `8k` run can force local compaction before provider call and
    expose `prompt_budget_mode` in the summary/attempt audit metadata.

### Task 12.3: Improve chat-session compaction audit UX
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve/chat/context_estimator.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  LiveView/admin tests.
- **Description**: Make the admin chat-session page explain compaction state
  without requiring operators to infer it from raw attempts.
- **Dependencies**: Task 12.2.
- **Acceptance Criteria**:
  - Context budget shows active estimate, target, compaction trigger, force
    threshold, hard cap, and source-level token estimates.
  - Summary window shows status, budget mode, reason, source sequence range,
    source messages, source tokens, summary tokens, compression ratio,
    provider/model, and redacted summary text.
  - Compaction history shows recent current/superseded summaries for the chat.
  - No raw customer text or raw provider prompts are exposed.
- **Validation**:
  - LiveView test renders the compaction audit panel with redacted transcript
    and no raw secret leakage.

### Task 12.4: Run the staged long-chat comparison
- **Location**:
  `docs/deployment/staging-runbook.md`,
  this phase audit log.
- **Description**: Execute the one-session long-chat harness after Task 12.1 is
  implemented and deployed.
- **Dependencies**: Tasks 12.1-12.3.
- **Acceptance Criteria**:
  - `8k` is tested first to confirm compaction actually triggers and preserves
    continuity.
  - `16k` and `32k` are only promoted if they materially improve long-chat
    continuity or reduce repeated clarification/fallback errors enough to
    justify their token cost.
  - Results include operator-visible chat IDs for manual QA.
- **Validation**:
  - Staging live QA report and manual admin audit review.

## Testing Strategy

- Unit tests for chat memory schema, redaction, tenant isolation, context
  estimator, budget profiles, pruning, clarification policy, and failure
  taxonomy.
- Unit and contract tests for planner `tool_plan` validation, server-side
  tool-plan execution, stable product identity selection, and card-alignment
  regressions.
- Prompt contract tests for Markdown instruction layers, bounded assistant
  voice, planner-safe tenant expertise, and effective prompt previews.
- Context tests proving active prompt assembly uses summaries, memory, recent
  transcript, RAG, planner state, and tool results without raw prompts or stale
  payloads.
- Admin operation tests for session audit, transcript rendering, analytics,
  failure summary, context budget, and drill-down turn audit.
- LiveView tests for recent chats, chat audit, expandable turns, token/cost
  panels, and secrecy.
- Provider tests for Cerebras/OpenRouter timeout and HTTP failure
  classification.
- Evaluation harness tests for multi-turn scenarios, token budget enforcement,
  RPM throttling, `8k`/`16k`/`32k` comparisons, and summary output.
- Browser smoke for widget loading and public-safe state rendering.
- If a new widget state is introduced, browser smoke must prove it exposes only
  safe public progress copy and does not leak internal planner, memory, tool, or
  provider details.
- `mix precommit` before staging rollout.

## Potential Risks And Gotchas

- **Memory becomes stale**: persisted chat memory could preserve an old intent
  after the customer changes topic. Mitigation: track unresolved intent
  freshness and reset memory when new intent is detected.
- **Clarification cap is too strict**: max one clarification per intent can hurt
  complex requests. Mitigation: start as policy metadata and evaluate before
  forcing it globally.
- **Safe alternatives can become unsafe claims**: selling alternatives is useful
  only when product evidence supports the use case. Mitigation: require retrieved
  product grounding and avoid compatibility claims not present in catalog data.
- **Admin transcript view expands risk**: rendering redacted transcript is safe
  only if redaction and tenant scoping hold. Mitigation: keep raw text out of
  storage, test redaction, and never expose provider prompts.
- **Token estimator drift**: estimates can differ from provider tokenization.
  Mitigation: compare estimates to actual provider usage and keep safety margin.
- **Overfitting to Cerebras**: timeout behavior and token counts may differ from
  OpenRouter. Mitigation: classify provider separately and run OpenRouter smoke
  when paid staging credits are available.
- **Long-chat QA can burn quota quickly**: multi-turn QA multiplies planner and
  answer requests. Mitigation: enforce token budget, request count, and RPM
  throttles in the harness.
- **Aggregation queries can get expensive**: chat audit joins attempts, traces,
  messages, turns, and workflow steps. Mitigation: limit recent transcript by
  default, paginate/expand details, and add indexes if query plans require them.
- **Tool plans can over-fetch**: allowing up to all registered tools can still
  waste latency or external API calls. Mitigation: keep tools read-only,
  validate parameters, execute each registered tool at most once per plan unless
  explicitly justified, and audit tool latency/result counts.
- **Stable identity migration can break card rendering**: changing from
  citation keys to product identities touches backend validation and widget
  metadata. Mitigation: keep backward compatibility for old attempts and add a
  regression test for answer/card mismatch.
- **Planner prompt becomes tenant-biased again**: putting niche examples back in
  the global prompt would reduce portability across stores. Mitigation: keep the
  global planner niche-agnostic and move vocabulary into bounded tenant
  expertise.
- **Voice rules can become fluff or policy drift**: a larger persona block can
  waste tokens or weaken hard rules. Mitigation: keep voice short, system-owned,
  and separately testable from safety/grounding instructions.
- **Search freshness can still be stale after discovery**: if enrichment is not
  run after planner-triggered search, final answers may see new products with old
  facts. Mitigation: make post-search enrichment deterministic before answer
  assembly and test the merged grounding context directly.

## Rollback Plan

1. Keep Phase 21 turn workflow behavior as the execution baseline.
2. If chat memory causes regressions, disable memory injection into prompts while
   keeping audit-only data.
3. If clarification policy hurts quality, disable enforcement and continue
   recording policy diagnostics.
4. If chat audit queries are expensive, hide or paginate expensive panels while
   retaining turn audit.
5. If new failure taxonomy breaks fallback behavior, preserve old `LLM.Error`
   types for execution and keep detailed failure category as metadata only.
6. New tables should be additive; rollback can ignore them without deleting
   existing sessions, messages, attempts, summaries, or workflow steps.

## Open Decisions

- Whether `16k` improves quality enough to replace the initial `8k` staging
  baseline.
- Whether `16k` or `32k` active input context provides the best
  cost-efficient default after deterministic tool planning, prompt layering,
  and deterministic freshness enrichment are implemented.
- Whether the widget should expose any new public state for “remembered context”
  later. Phase 22 keeps this backend/admin-first unless a safe state clearly
  improves shopper UX.

## Implementation Audit Log

### 2026-05-17 Staging QA Ready

Implemented:

- Added additive `chat_session_memories` table and
  `ChatbotHubVe.Chat.SessionMemory`.
- Added deterministic chat memory updates after completed assistant answers.
- Added bounded memory injection into planner and final-answer prompt assembly.
- Added `8k` and `16k` deterministic prompt-budget profiles.
- Added session-first admin audit DTOs and `ChatSessionsLive.Show`.
- Updated tenant Activity with **Recent chats** as the primary investigation
  entry point while keeping turn audit as drill-down.
- Added active context-budget estimates by source for chat audit.
- Added failure-category metadata for provider/runtime failures.
- Added multi-turn assistant evaluation support with prompt budget mode, RPM,
  and token-budget settings.
- Added `mix chat.memory.repair` for local deterministic memory repair and
  release-safe eval examples in the staging runbook.

Validation:

- `mix test test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/admin_operations_test.exs test/chatbot_hub_ve/llm/prompt_budget_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs`
  passed: `27 tests, 0 failures`.
- `mix test test/chatbot_hub_ve/llm/attempts_test.exs` passed:
  `2 tests, 0 failures`.
- `mix test` passed: `356 tests, 0 failures`.
- `mix precommit` passed: `356 tests, 0 failures`.
- Staging deploy completed after `kamal app stop -d staging`.
- Staging migration `20260517021529_create_chat_session_memories` ran
  successfully.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- Staging admin operation smoke with `env -u PHX_SERVER` rendered dashboard and
  recent chat audit data.
- Staging fake-provider chat audit smoke created deterministic memory and
  context-budget data without spending LLM tokens.
- Staging Phase 22 dry-run reported `9` multi-turn cases, `36` worst-case
  provider requests, `8k` prompt budget, and `44` attempts remaining under the
  temporary `80` cap.
- Bounded live Cerebras evaluation ran one two-turn `planned_answer` case:
  `4` provider requests, `5653` input tokens, `454` output tokens, `pass`
  plain-text compliance.
- `.qa/web` Chromium staging widget smoke passed: `3 passed`.

Remaining manual QA:

- Review the new chat audit page in Hub admin for the latest Phase 22 smoke chat
  and normal storefront widget chats.
- Compare `8k` vs `16k` with the same prompt set before changing the staging
  default.
- Decide whether any remembered-context widget state is useful and public-safe.

### 2026-05-17 Sprint 9 Deterministic Tool Plan Implementation

Implemented:

- Replaced the single planner `needs_tool`/`tool_goal` path with a structured
  planner `needs_tools`/`tool_plan` contract while retaining legacy parsing for
  old attempts.
- Added `ChatbotHubVe.LLM.ToolPlanExecutor` to execute planner-selected
  read-only tools server-side and return safe summaries, merged candidates, and
  tool result counts.
- Changed the normal planned workflow to `planner -> server_tools -> answer`.
  The final answer always runs with provider tools disabled.
- Updated merged RAG context so tool results can correct weak initial retrieval
  and product candidates are deduplicated by stable identity.
- Updated the final answer schema from transient citation-key selection to
  `selected_products` by `external_id`/`sku`, with backward compatibility for
  old `selected_citation_keys`.
- Simplified admin workflow copy to show `Planned server tools answer` and hide
  the old `planned_tool_answer` selector value while keeping the contract
  accepted for existing settings.
- Removed duplicate planned behavior from the assistant evaluation matrix so
  default QA compares only direct baseline vs planned server-tools behavior.
- Hardened planner parsing after staging live smoke exposed recoverable planner
  defects from Cerebras:
  - blank `search_products.query` falls back to `normalized_query`;
  - string `limit` values are normalized;
  - `needs_tools` is derived from the validated `tool_plan`;
  - known read-only tool requests missing required arguments are skipped;
  - unknown/write-like tools still fail the planner contract safely.

Validation:

- Focused local test matrix passed:
  `mix test test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/chat/recommendation_presentation_test.exs test/chatbot_hub_ve/llm/tool_plan_executor_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs test/chatbot_hub_ve/llm/providers/open_router/stream_parser_test.exs test/chatbot_hub_ve/llm/providers/cerebras/request_builder_test.exs test/chatbot_hub_ve/llm/providers/cerebras_test.exs test/chatbot_hub_ve/llm/providers/fake_test.exs test/chatbot_hub_ve/llm/runtime_profile_test.exs test/chatbot_hub_ve/widget_test.exs test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  returned `98 tests, 0 failures`.
- Final local verification passed:
  - `mix test`: `358 tests, 0 failures` before the first planner hardening,
    then `mix precommit`: `359 tests, 0 failures` after the second hardening.
- Staging deploys completed after `kamal app stop -d staging`; final deployed
  image version suffix was
  `3575b8373a5aa43ab47014fcb62889b17755759f_uncommitted_268ae0b6fcc8d0a7`.
- Staging migration check reported `Migrations already up`.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- `.qa/web` Chromium staging widget smoke passed after final deploy:
  `3 passed`.
- Staging evaluation dry-run reported `6` planned cases, `18` worst-case
  provider requests, behavior modes
  `generic_baseline,niche_planned_server_tools`, prompt budget `8k`, and `62`
  attempts remaining under the temporary `80` cap.
- Live Cerebras smoke initially failed twice in the planner phase:
  attempt `183` with `contract_failure=invalid_planner_contract`, then attempt
  `184` with `contract_failure=external_id_required`. Those failures drove the
  parser hardening above.
- Final bounded live Cerebras smoke passed for one `planned_answer` /
  `niche_planned_server_tools` turn:
  - attempts: `185,186`;
  - provider requests: `2`;
  - usage: `2679` input tokens and `310` output tokens;
  - plain-text rubric: `pass`.

Remaining manual QA:

- Run storefront widget manual QA against `Planned server tools answer`.
- Review the new attempts `185,186` and their chat session in Hub admin.
- Continue the `8k` vs `16k` vs `32k` comparison only after Sprint 10 prompt
  layering and deterministic freshness enrichment are implemented.

### 2026-05-17 Sprint 10 Prompt Architecture And Deterministic Freshness Hardening

Implemented:

- Reduced the planner-visible commerce tool contract to discovery only:
  `search_products`.
- Kept ID-based product helpers internal while moving post-search live-fact
  enrichment into deterministic server-side execution before the final answer.
- Replaced paragraph-style planner/final-answer prompts with compact Markdown
  instruction layers for role, hard rules, visible-answer format,
  recommendation policy, assistant voice, and tool planning.
- Removed global ferreteria-specific language examples from the planner prompt
  and replaced them with generic Spanish handling for informal wording,
  `errores ortograficos`, regional variants, and semantic neighbors.
- Added bounded planner-safe tenant context so the planner can use tenant niche,
  intents, preferred terms, selection heuristics, and clarification guidance
  without copying all final-answer expertise.
- Added a bounded assistant voice layer that remains system-owned and separate
  from tenant expertise.
- Removed the obsolete provider-tool prompt residue from the normal prompt
  builder surface.
- Added tenant-admin **Effective prompt preview** sections for planner contract,
  planner tenant context, final-answer contract, final-answer tenant expertise,
  and dynamic layer metadata.
- Updated permanent architecture, provider-evaluation, roadmap, and staging
  runbook docs to describe planner-guided discovery plus deterministic
  enrichment.

Validation:

- Focused local matrix passed:
  `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/llm/tool_plan_executor_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs test/chatbot_hub_ve/admin_operations_test.exs`
  returned `30 tests, 0 failures`.
- Additional workflow coverage passed:
  `mix test test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/chat_stream_response_test.exs test/chatbot_hub_ve/llm/tools_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs`
  returned `23 tests, 0 failures`.
- Final local verification passed:
  `mix precommit` returned `361 tests, 0 failures`.
- Staging deploy completed after the required `kamal app stop -d staging`
  sequence; deployed image version suffix:
  `2b4f83263dbdeca97b466ab27024bf224032cbbd_uncommitted_bfa99f9e51b8786d`.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- `.qa/web` Chromium staging widget smoke passed:
  `3 passed`.

Remaining manual QA:

- Inspect the new **Effective prompt preview** panel in tenant admin for the
  staging tenant.
- Manually compare the same product-discovery turns before and after the
  deterministic enrichment change, especially when planner-triggered search
  finds a better candidate than initial RAG.
- Run Sprint 11 `8k` vs `16k` vs `32k` evaluation only after this prompt/tool
  architecture has had manual smoke QA.

### 2026-05-17 Sprint 11 Final Evaluation Matrix And Budget Decision

Implemented:

- Localized the model-facing system and planner Markdown headers to Spanish
  while keeping the admin UI labels unchanged.
- Refined the planner-only tenant-context label from clarification questions to
  planning signals so the planner sees guidance without implying it should ask
  those questions directly.
- Added the missing real `32k` prompt-budget profile so `32k` evaluation no
  longer falls back silently to the default budget.
- Hardened planner parsing after the first live `8k` pass exposed a recoverable
  edge case:
  - planner attempt `203` failed with `contract_failure=too_many_tools`;
  - the model had repeated the same safe `search_products` tool request;
  - duplicate safe tool requests are now deduplicated before enforcing the
    visible planner-tool ceiling.

Validation:

- Cleanup verification passed:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs test/chatbot_hub_ve/llm/prompt_budget_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs`
  - `mix precommit`: `361 tests, 0 failures`.
- Planner hardening verification passed:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `mix precommit`: `362 tests, 0 failures`.
- Staging deploys completed after the required `kamal app stop -d staging`
  sequence; final deployed image version:
  `e66478c43842a8d4d784dd37b1457662a90d4fca`.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- `.qa/web` Chromium staging widget smoke passed on the final deployed planner
  hardening build: `3 passed`.
- Dry runs for `8k`, `16k`, and `32k` each reported:
  - `6` cases;
  - `18` worst-case provider requests;
  - `62` attempts remaining under the temporary `80` cap.
- Final bounded live Cerebras matrix used conservative `1 RPM` pacing and
  completed all six cases for every budget mode:
  - `8k`: `18` provider requests, `32_456` input tokens, `2_400` output tokens;
  - `16k`: `18` provider requests, `32_431` input tokens, `2_283` output tokens;
  - `32k`: `18` provider requests, `32_437` input tokens, `2_504` output tokens;
  - every completed case passed the automated plain-text rubric.

Decision:

- Keep `8k` as the current default. On the stabilized short multi-turn corpus,
  `16k` and `32k` did not improve automated pass/fail outcomes, provider request
  count, or input-token efficiency enough to justify promotion.
- Treat `16k` and `32k` as long-chat candidates only. This matrix is still a
  short two-turn corpus, so it does not by itself prove long-chat continuity,
  compaction quality, or a larger-context advantage.

Remaining manual QA:

- Inspect the latest Sprint 11 chat sessions and attempts in Hub admin,
  especially the post-fix replacement for failed planner attempt `203`.
- Run a dedicated long-chat continuity comparison before considering `16k` or
  `32k` as a default budget.

### 2026-05-17 Sprint 12 Single-Session Long-Chat Compaction Evaluation

Implemented:

- Added a dedicated compaction evaluation mode to the assistant evaluation
  harness.
- The new compaction mode creates exactly one chat session per prompt-budget
  mode and seeds enough safe redacted transcript messages to cross that mode's
  compaction threshold before running linked live turns in the same chat ID.
- Added `mix assistant.evaluate --compaction --prompt-budget-modes 8k,16k,32k`
  dry-run/live support with compact output for planned chat sessions, seed
  messages, seed token estimates, compaction trigger, force threshold, hard cap,
  provider request ceiling, and resulting session IDs after live execution.
- Propagated `prompt_budget_mode` through provider-call compaction decisions,
  scheduled compaction jobs, emergency local summaries, attempts, session
  metadata, and summary metadata.
- Improved the chat-session audit page with a dedicated compact summary window:
  active context estimate, budget target, compaction trigger, force threshold,
  hard cap, source token breakdown, current summary range, source messages,
  source tokens, summary tokens, compression ratio, provider/model, summary
  text, and recent summary history.

Validation:

- Focused local matrix passed:
  `mix test test/chatbot_hub_ve/chat_test.exs test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/admin_operations_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs test/mix/tasks/assistant_evaluate_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  returned `50 tests, 0 failures`.
- Compaction worker regression test passed:
  `mix test test/chatbot_hub_ve/workers/chat_compaction_worker_test.exs`
  returned `1 test, 0 failures`.
- Final local verification passed:
  `mix format --check-formatted && mix precommit` returned
  `366 tests, 0 failures`.

Remaining manual QA:

- Run the new compaction dry-run on staging first:
  `mix assistant.evaluate --tenant-public-id <tenant> --origin <store-origin> --compaction --prompt-budget-modes 8k,16k,32k`.
- Execute the live compaction run only when ready to spend provider requests:
  add `--execute` and keep conservative Cerebras pacing.
- Open each reported chat session ID in Hub admin and verify the compact
  summary window shows the expected source range, budget mode, active estimate,
  and redacted summary continuity.
