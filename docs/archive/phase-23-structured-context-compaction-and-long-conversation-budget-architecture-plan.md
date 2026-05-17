# Plan: Phase 23 Structured Context Compaction And Long Conversation Budget Architecture

**Generated**: 2026-05-17
**Estimated Complexity**: High
**Status**: Completed And Archived

## Overview

Phase 23 turns context compaction from a background convenience plus local
emergency fallback into a first-class chat-turn workflow step. Phase 22 made
chat/session context visible and auditable; Phase 23 makes long-conversation
context quality reliable enough to use as a normal production path.

The core decision is:

- If the active chat context is under threshold, answer normally.
- If the current turn would exceed the configured compaction threshold, compact
  first inside the same chat turn, then build the planner/tool/final-answer
  context from the new structured summary.
- Do not rely on poor local compaction as the normal quality path. Local
  compaction remains test/dev/degraded-only and must be visible in audit when
  used.

This intentionally accepts a slower turn when compaction is required. The user
experience is better than answering from noisy or over-trimmed history, and the
extra compaction request should pay for itself across later turns by reducing
repeated large prompt payloads.

## Prerequisites

- Phase 22 completed and archived.
- Existing chat-session audit, workflow-step audit, prompt-budget profiles,
  session summaries, session memory, deterministic server tools, and long-chat
  compaction QA harness are available.
- First commerce contract remains read-only. No cart, checkout, order mutation,
  product mutation, or support handoff behavior is added here.
- Provider calls remain behind the existing `LLM` boundary and route catalog.
- Raw transcripts, provider prompts, hidden reasoning, credentials, and raw tool
  arguments remain forbidden in admin, logs, telemetry, and browser payloads.

## Settled Decisions

- Compaction is part of the chat turn when needed, not only a background Oban
  job.
- The normal compaction path uses an LLM structured-output request with a strict
  schema.
- The final answer should only run after a required compaction step succeeds or
  an already-valid current summary is available.
- Local deterministic compaction is not the normal production fallback for
  answer quality. If used, it is marked degraded and audited clearly.
- Summary quality must be evaluated with long linked chats, not many isolated
  short chats.
- Compaction budget mode is tenant-overridable only. Do not make budget mode a
  tier default because the Phase 23 evaluation should choose one best default
  for normal operation.
- Tier economics should use observed chat usage and configurable margin targets,
  not only static provider pricing assumptions.
- Paid provider failures count against the tenant-visible allowance only when
  the provider/runtime caused the failure. App-caused failures are absorbed by
  the hub even if they spent provider tokens.
- Compaction attempts count as internal overhead included in each tier's
  allowance.

## Sprint 1: Compaction Turn Workflow Contract

**Goal**: Make required compaction an explicit workflow step before planner and
final-answer work.

**Demo/Validation**:
- Run a chat that crosses the `8k` threshold.
- Admin shows workflow steps in order: user turn, compaction, planner,
  server-tools, answer.
- The final answer sees the newly created summary.

### Task 1.1: Add compaction workflow stage semantics
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/chat/workflow.ex`,
  workflow-step schema/context modules,
  tests under `test/chatbot_hub_ve/chat*_test.exs`.
- **Description**: Add an explicit `compaction` workflow stage for turns that
  require summary before provider answer generation.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Workflow audit records `compaction` as a durable step before `planner`.
  - Step metadata includes budget mode, source message range, source token
    estimate, selected route, status, latency, and summary ID.
  - Existing direct and planned answer flows still work when compaction is not
    needed.
- **Validation**:
  - Unit tests for no-compaction and required-compaction turn paths.
  - Admin operation tests proving the step is tenant-scoped and safe.

### Task 1.2: Replace forced local summary with blocking LLM compaction
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/workers/chat_compaction_worker.ex`,
  tests under `test/chatbot_hub_ve/chat_response_test.exs`.
- **Description**: Change required-before-provider-call behavior so the current
  chat turn performs an LLM compaction request before planner/final answer when
  no valid current summary exists.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Required compaction no longer silently uses `LocalCompactor` as the normal
    path.
  - If LLM compaction succeeds, final answer uses the new summary and latest
    preserved messages.
  - If LLM compaction fails and no valid summary exists, the turn returns a
    retryable public-safe failure instead of answering from poor local context.
  - Existing background scheduled compaction can remain as pre-warming, but it
    cannot be the only correctness mechanism.
- **Validation**:
  - Tests for successful required compaction, provider timeout, invalid
    compaction output, and retryable public failure.

### Task 1.3: Keep background compaction as summary pre-warming
- **Location**:
  `lib/chatbot_hub_ve/workers/chat_compaction_worker.ex`,
  Oban tests, chat response tests.
- **Description**: Preserve scheduled compaction for latency reduction when the
  transcript crosses the soft trigger, but make the turn workflow authoritative
  when compaction is still required at answer time.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Soft threshold can enqueue Oban compaction.
  - Hard/required threshold always checks whether current summary is valid
    before answering.
  - Race conditions between worker-created summary and turn-created summary are
    handled by idempotency or superseding rules.
- **Validation**:
  - Tests covering existing summary, no summary, and concurrent summary
    creation.

## Sprint 2: Structured Summary Contract

**Goal**: Replace free-text summaries with validated structured context that can
feed memory, planner, tools, and final answer predictably.

**Demo/Validation**:
- Inspect a compacted chat in admin.
- See structured summary sections, not only a paragraph.
- Final answer uses preserved constraints and negative findings from the
  summary.

### Task 2.1: Define the structured compaction schema
- **Location**:
  `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`,
  new `lib/chatbot_hub_ve/chat/session_summary_contract.ex`,
  tests under `test/chatbot_hub_ve/chat/`.
- **Description**: Add a strict JSON schema for compaction output.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Schema includes:
    - `summary_text`
    - `stable_customer_intent`
    - `known_constraints`
    - `products_discussed`
    - `negative_catalog_findings`
    - `unresolved_questions`
    - `safe_alternatives`
    - `decisions_already_made`
    - `stale_or_dropped_context`
    - `handoff_notes_for_next_turn`
  - Every field has bounded item counts and string lengths.
  - Schema is provider-neutral and can be used with Cerebras/OpenRouter routes.
  - Invalid output fails safely and is auditable.
- **Validation**:
  - Contract tests for valid output, missing fields, overlong fields, unknown
    product references, and unsafe claims.

### Task 2.2: Update compaction prompt layers
- **Location**:
  `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`,
  prompt snapshot tests.
- **Description**: Rewrite the compaction prompt as concise Spanish Markdown
  instructions with explicit grounding, privacy, and summarization rules.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Prompt uses redacted messages only.
  - Prompt tells the model to preserve useful context, discard stale context,
    and avoid inventing stock, prices, compatibility, policy, or product facts.
  - Prompt is niche-agnostic and can include bounded tenant expertise only when
    useful.
- **Validation**:
  - Prompt-builder tests and redaction tests.

### Task 2.3: Persist structured summary metadata
- **Location**:
  `lib/chatbot_hub_ve/chat/session_summary.ex`,
  migration if needed,
  `lib/chatbot_hub_ve/chat.ex`,
  tests.
- **Description**: Persist structured compaction output in bounded metadata or
  a new additive table/JSONB field, while keeping `summary_text_redacted` for
  display and compatibility.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Structured fields are stored redacted and bounded.
  - Existing summaries remain readable.
  - Tenant scoping and summary superseding still hold.
- **Validation**:
  - Migration review if schema changes are needed.
  - DataCase tests for persistence, redaction, and backwards compatibility.

## Sprint 3: Context Assembly From Structured Memory

**Goal**: Build planner and answer prompts from structured compact context
instead of copying noisy old transcript text.

**Demo/Validation**:
- Long chat crosses threshold.
- The next planner/final-answer prompt uses compact structured context plus
  recent messages.
- Prompt token estimate drops while answer continuity improves.

### Task 3.1: Compile compact summary into prompt context
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/context_estimator.ex`,
  prompt-builder tests.
- **Description**: Convert structured summary fields into a concise prompt layer
  for planner and final answer.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Prompt context includes stable intent, constraints, products discussed,
    negative findings, unresolved questions, and decisions already made.
  - Stale/dropped context is not reintroduced.
  - Summary token contribution is visible in context estimator by source.
- **Validation**:
  - Prompt snapshot tests and context-estimator tests.

### Task 3.2: Merge summary fields into deterministic session memory
- **Location**:
  `lib/chatbot_hub_ve/chat/memory.ex`,
  `lib/chatbot_hub_ve/chat.ex`,
  memory repair tests.
- **Description**: Use validated structured summary output to repair and update
  deterministic session memory after compaction.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Summary can update known constraints, negative findings, products discussed,
    and unresolved questions without a separate memory extractor call.
  - Memory changes remain bounded and redacted.
  - Memory update failure does not lose the summary but is visible in audit.
- **Validation**:
  - Tests for memory update from structured summary and failure isolation.

### Task 3.3: Add stale-context pruning rules
- **Location**:
  prompt builder, RAG context assembly, session memory modules.
- **Description**: Prevent old compacted context from keeping irrelevant product
  details alive after the customer changes topic.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - New intent can reduce or reset stale compact context.
  - Negative findings are kept only when still relevant to the current intent.
  - Admin can see when context was dropped and why.
- **Validation**:
  - Multi-topic long-chat tests.

## Sprint 4: Admin Audit And Operator QA

**Goal**: Make compaction quality auditable without exposing raw prompts or raw
customer text.

**Demo/Validation**:
- Admin chat audit shows compaction step, structured fields, summary quality
  status, token savings, and fallback/degraded flags.

### Task 4.1: Upgrade compact summary admin panel
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  LiveView tests.
- **Description**: Render structured summary sections and compaction workflow
  status in the chat-session audit page.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Admin sees summary source range, route, provider, model, latency, tokens,
    compression ratio, quality status, and whether local/degraded behavior was
    used.
  - Admin sees structured sections in a scan-friendly way.
  - No raw prompts, raw customer text, hidden reasoning, or secrets are shown.
- **Validation**:
  - LiveView secrecy and rendering tests.

### Task 4.2: Add summary quality diagnostics
- **Location**:
  `lib/chatbot_hub_ve/chat/session_summary_contract.ex`,
  admin operations, evaluation harness.
- **Description**: Score summaries with deterministic checks before accepting
  them.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Diagnostics include empty/too-long fields, unsupported product claims,
    missing unresolved intent, over-retained stale context, and token savings.
  - Bad summary output fails before it can be used for final answer.
  - Admin shows failure reason safely.
- **Validation**:
  - Contract and admin tests.

## Sprint 5: Long-Conversation Evaluation

**Goal**: Prove the new compaction workflow improves continuity and cost across
long linked chats.

**Demo/Validation**:
- Run one linked chat per budget mode and compare old vs new compaction
  behavior.
- Decide whether `8k`, `16k`, or `32k` should be the default long-chat budget.

### Task 5.1: Extend the compaction evaluation harness
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `lib/mix/tasks/assistant.evaluate.ex`,
  tests under `test/chatbot_hub_ve/operations/`.
- **Description**: Extend the Phase 22 single-session compaction evaluator to
  compare local/degraded, LLM structured, and existing-summary paths.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Each budget mode uses one linked chat ID.
  - Report includes compaction request count, answer request count, input/output
    tokens, latency, summary quality diagnostics, answer continuity, repeated
    clarification rate, and card alignment.
  - Cerebras `5 RPM` behavior is respected conservatively.
- **Validation**:
  - Dry-run tests and bounded live staging run.

### Task 5.2: Add long-chat QA scenarios
- **Location**:
  evaluation harness, staging runbook, Phase 23 audit log.
- **Description**: Add scenarios that exercise typo/semantic drift,
  unsupported-product handling, product alternatives, topic changes, and
  repeated follow-up questions.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Scenarios reflect Venezuelan informal phrasing without hardcoding one store
    niche globally.
  - Evaluation produces chat IDs for manual admin review.
- **Validation**:
  - Bounded staging QA and manual widget QA checklist.

## Sprint 6: Rollout And Rollback

**Goal**: Deploy the structured compaction workflow safely and keep a clear
rollback path to Phase 22 behavior.

**Demo/Validation**:
- Staging deploy passes health checks, admin smoke, browser smoke, dry-run, and
  bounded live long-chat QA.

### Task 6.1: Add runtime toggles for safe rollout
- **Location**:
  widget/admin settings or internal runtime config,
  chat workflow modules,
  tests.
- **Description**: Add an internal rollout switch for structured in-turn
  compaction while keeping Phase 22 behavior available as fallback during QA.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Operators can identify which compaction contract was used for a chat.
  - Rollback does not require deleting summaries or sessions.
  - Public widget error behavior remains safe.
- **Validation**:
  - Config and rollback tests.

### Task 6.2: Deploy and verify staging
- **Location**:
  staging deployment workflow,
  `docs/deployment/staging-runbook.md`,
  this phase audit log.
- **Description**: Stop Kamal first, deploy, run migrations if any, smoke admin
  and widget surfaces, run dry-run and bounded live compaction QA.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `/up` passes.
  - Admin chat audit renders structured compaction data.
  - Long-chat QA produces inspectable chat IDs.
  - Manual QA has remaining provider budget.
- **Validation**:
  - `mix precommit`, compact browser smoke, staging health check, bounded live
    QA summary.

## Sprint 7: Tenant Budget Controls And Tier Economics

**Goal**: Make context-window selection and tier limits economically auditable
using real token usage, provider prices, and configurable margin assumptions.

**Demo/Validation**:
- Admin can see the effective compaction budget mode for a tenant.
- Admin can estimate messages per `1M` input/output tokens and expected provider
  cost per tier using observed staging/production averages.
- Tier message allowances can be discussed with real numbers instead of guesses.

### Task 7.1: Add tenant-level compaction budget override
- **Location**:
  tenant/widget settings schema and context,
  admin tenant settings LiveView,
  prompt budget/runtime configuration tests.
- **Description**: Add an optional tenant override for prompt/compaction budget
  mode with allowed values `8k`, `16k`, and `32k`.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Effective budget mode resolves as `tenant override -> app default`.
  - There is no tier-level budget default.
  - Admin can change the tenant override safely without exposing provider
    secrets or raw prompts.
  - The evaluation harness can still override budget mode explicitly for QA.
- **Validation**:
  - Context tests for valid/invalid modes.
  - LiveView tests for admin update and safe audit metadata.
  - Prompt-budget tests proving the effective mode reaches compaction,
    planner, and answer phases.

### Task 7.2: Add usage-based message economics rollup
- **Location**:
  `lib/chatbot_hub_ve/usage/`,
  `lib/chatbot_hub_ve/admin_operations.ex`,
  optional daily rollup job,
  tests under `test/chatbot_hub_ve/usage/`.
- **Description**: Compute observed average token usage per completed shopper
  message from real attempts and messages.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Metrics include mean, P50, P90, and P95 input/output tokens per completed
    shopper message.
  - Metrics include provider requests per completed shopper message, retry
    overhead, compaction overhead, failed-provider overhead, and app-caused
    failure cost absorbed by the hub.
  - Metrics can be filtered by tenant, route/model, budget mode, and date range.
  - No raw prompt or raw transcript content is used.
- **Validation**:
  - Unit/DataCase tests with successful turns, provider failures, app-caused
    failures, retries, and compaction attempts.

### Task 7.3: Add configurable provider pricing assumptions
- **Location**:
  runtime config or admin-managed pricing assumptions module,
  provider/model route catalog,
  tests.
- **Description**: Store pricing assumptions used by the calculator, including
  input price per `1M`, output price per `1M`, currency, provider, model, and
  effective date.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Prices are configurable and versioned enough for audit.
  - Initial Cerebras GPT OSS 120B assumptions can use `$0.35/M` input and
    `$0.75/M` output until verified/changed by operators.
  - Reports show which pricing assumptions were used.
- **Validation**:
  - Tests for cost calculations and pricing version display.

### Task 7.4: Add tier economics calculator
- **Location**:
  admin operations,
  tenant/admin dashboard LiveView,
  docs.
- **Description**: Add a calculator that estimates tier capacity and margin from
  observed token usage and configurable provider pricing.
- **Dependencies**: Tasks 7.2-7.3.
- **Acceptance Criteria**:
  - Initial tiers are modeled as:
    - `Starter`: `$150/month`
    - `Growth`: `$300/month`
    - `Pro`: `$500/month`
  - Margin target is configurable.
  - Calculator shows messages per `1M` input tokens, messages per `1M` output
    tokens, estimated provider cost per `100`, `1_000`, and `10_000` completed
    messages, and suggested allowance at the selected margin.
  - Compaction attempts are included as internal overhead.
  - Provider/runtime failures that spend tokens count against visible allowance;
    app-caused failures are tracked as hub loss and excluded from tenant-visible
    allowance.
  - `Pro` can be modeled as "unlimited" from the customer-facing view, but the
    admin report still shows internal fair-use, abuse, and margin risk.
- **Validation**:
  - Calculation tests with known input/output token averages.
  - Admin render tests for tier rows, configurable margin, and no secret/raw
    content leakage.

### Task 7.5: Add tier economics runbook
- **Location**:
  `docs/deployment/staging-runbook.md`,
  this phase audit log.
- **Description**: Document how to use staging numbers first, then production
  usage, to validate tier message limits and revenue expectations.
- **Dependencies**: Task 7.4.
- **Acceptance Criteria**:
  - Runbook explains how to read averages, percentiles, compaction overhead,
    provider-failure overhead, and margin outputs.
  - Runbook warns that "unlimited" tiers still need internal fair-use and abuse
    monitoring.
- **Validation**:
  - Documentation review and sample staging calculation.

## Execution Log

### 2026-05-17 Implementation Pass

- Added `structured_compaction_v1` contract with strict JSON schema, bounded
  fields, prompt compiler, and validation.
- Updated compaction prompt layers to request structured JSON from the LLM and
  keep local compaction as explicit legacy/degraded behavior.
- Changed required-before-provider-call compaction to run an in-turn LLM
  compaction step when the current summary is missing or stale. If structured
  compaction fails and no valid summary exists, the turn fails safely with a
  retryable public error instead of silently answering from local fallback.
- Added durable `compaction` workflow stage support and migration for
  `chat_turn_workflow_steps`.
- Recorded compaction attempts through the LLM attempt/usage path and surfaced
  safe source range, token estimates, route, provider, model, and summary id in
  admin workflow audit.
- Persisted structured summary metadata while keeping `summary_text_redacted`
  for compatibility with older summaries.
- Updated planner/final-answer prompt assembly and context estimator to compile
  structured summaries instead of copying only the paragraph fallback.
- Upgraded chat-session admin audit to render structured summary sections,
  contract version, degraded/local fallback status, and compaction history.
- Added tenant-level context budget override on widget settings with effective
  resolution `tenant override -> app default (8k)` and no tier default.
- Added usage economics summary using existing attempt metadata: observed
  message counts, token averages/percentiles, provider requests, compaction
  overhead, cost-per-message estimates, and Starter/Growth/Pro allowance
  estimates with configurable margin/pricing assumptions.
- Added staging runbook notes for Phase 23 long-chat compaction and economics
  QA.
- Focused verification passed:
  `mix test test/chatbot_hub_ve/chat/summary_prompt_builder_test.exs test/chatbot_hub_ve/chat_response_test.exs test/chatbot_hub_ve/chat_turn_test.exs test/chatbot_hub_ve/widget_test.exs test/chatbot_hub_ve/admin_operations_test.exs test/chatbot_hub_ve/usage_test.exs test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  with 54 tests and 0 failures.
- Full verification passed with `mix precommit` with 369 tests and 0
  failures.
- Deployed to staging after stopping the previous Kamal app first. Applied the
  Phase 23 migrations on the running staging release after the first widget
  smoke exposed the missing `widget_settings.prompt_budget_mode` column.
- Staging health passed at `http://82.39.186.26:34160/up`, and the compact
  Chromium widget smoke passed with 3 tests and 0 failures.
- Live compaction evaluation initially exposed two staging findings:
  background scheduled summaries could be produced by the fake provider before
  a live threshold turn, and Cerebras rejects string `minLength`/`maxLength`
  keywords in `response_format` JSON schemas. Fixed both by requiring provider
  compatibility for reusable summaries, compacting synchronously at the live
  threshold when no compatible summary exists, and stripping unsupported
  Cerebras schema length keywords while keeping app-side validation.
- Final verification passed with `mix precommit` with 370 tests and 0
  failures.
- Final staging QA passed:
  - `http://82.39.186.26:34160/up` returned healthy.
  - Chromium widget smoke passed with 3 tests and 0 failures.
  - Live Cerebras compaction evaluation passed for `8k`, `16k`, and `32k`
    budget modes. Each successful run produced a `cerebras/gpt-oss-120b`
    `structured_compaction_v1` summary and plain-text-compliant answer turns.
  - Cerebras RPM throttling was observed when running budget cases too close
    together; reruns after waiting for the minute window passed.

## Testing Strategy

- Unit tests for compaction policy, structured summary contract, prompt builder,
  context estimator, memory updates, stale-context pruning, and failure handling.
- DataCase tests for tenant isolation, redaction, summary superseding, summary
  metadata, and backward compatibility with old summaries.
- Workflow tests proving required compaction runs before planner/final answer.
- Provider-boundary tests with fake/Mox/Bypass; no real provider calls in normal
  tests.
- LiveView tests for structured summary audit, secrecy, empty states, and
  degraded/local flags.
- Evaluation harness tests for one-session-per-budget behavior and conservative
  RPM pacing.
- Tier economics tests for token averages, provider pricing assumptions,
  visible quota accounting, compaction overhead, and configurable margin.
- `mix precommit` before deploy.
- Browser smoke after UI/admin changes.

## Potential Risks And Gotchas

- **Latency increases on compaction turns**: blocking LLM compaction adds a step.
  Mitigation: keep soft-threshold background pre-warming and show safe public
  waiting states.
- **Compaction failure blocks answers**: stricter quality means some turns fail
  rather than answer from bad local context. Mitigation: make failure retryable
  from the widget and auditable in admin.
- **Provider structured output differences**: Cerebras/OpenRouter behavior may
  differ. Mitigation: validate through provider behaviours and keep schema
  parsing provider-neutral.
- **Summary can become stale**: compacted context might keep irrelevant intent.
  Mitigation: add stale-context pruning and topic-change tests.
- **Token savings may not appear immediately**: the compaction request costs
  tokens up front. Mitigation: evaluate over long linked chats, not short cases.
- **Admin audit could expose too much context**: structured fields are still
  customer-derived. Mitigation: use redacted text only, bounded fields, and
  secrecy tests.
- **Race with background worker**: scheduled and in-turn compaction can overlap.
  Mitigation: summary input hashes, superseding rules, and idempotent insert
  behavior.
- **Unlimited Pro can become unbounded cost**: a customer-facing unlimited tier
  can be economically unsafe without internal limits. Mitigation: model Pro as
  unlimited externally but keep internal fair-use, abuse, and margin alerts.
- **Pricing assumptions drift**: provider prices can change or differ by route.
  Mitigation: make prices configurable and show the pricing assumption used in
  each report.
- **Visible quota accounting can feel unfair**: provider failures that spend
  tokens count against the tenant allowance, while app-caused failures do not.
  Mitigation: classify failures precisely and expose a safe breakdown in admin.

## Rollback Plan

1. Disable structured in-turn compaction with the rollout switch.
2. Keep existing Phase 22 summary rows readable in admin.
3. Fall back to Phase 22 prompt assembly using current summary plus recent
   transcript.
4. Keep new structured fields additive and ignore them on rollback.
5. If a migration is needed, make it additive so rollback does not require
   destructive data changes.

## Open Decisions

- Whether failed required compaction should always return a retryable error, or
  allow answering from the latest valid older summary plus recent messages when
  the current transcript is only slightly over the force threshold.
- Whether structured compaction should use the same primary live route as the
  answer or a cheaper dedicated compaction route when available.
- Whether `8k` remains the default after long-chat evaluation or `16k` provides
  enough quality improvement to justify the larger active context.
- Whether Pro should have a published fair-use policy despite being marketed as
  unlimited by messages/tokens.
