# Plan: Phase 25 Conversation Context Quality And Safe Prompt Audit

**Generated**: 2026-05-18
**Estimated Complexity**: High
**Status**: Completed And Archived

## Overview

Phase 25 makes conversation continuity explicit, inspectable, and stronger for
real multi-turn shopping chats without changing the current reasoning policy or
opening a new commercial/product surface.

The phase is driven by the current quality gap:

- final-answer attempts already receive the main conversation layers;
- planner attempts currently see a thinner state and can therefore make weaker
  decisions about normalized intent, tools, and final-answer guidance;
- session memory is useful but too flat, so old constraints can keep affecting
  later topics after the shopper has naturally moved on;
- admin can inspect sanitized transcript text, but it cannot yet show the exact
  safe context manifest used by each planner/final-answer attempt at that point
  in time.

The target architecture is:

```text
latest user message
+ bounded recent-turn window
+ active topic-aware state
+ prior-topic state
+ compact summary when needed
+ bounded relevant older-context recall when useful
+ grounding/tool state
= explicit application-owned context per attempt
```

Phase 25 keeps provider requests stateless and portable. It improves the
application-owned state that is assembled for each attempt instead of relying on
hidden provider memory.

## Prerequisites

- Phase 24 completed and archived.
- Existing session memory, structured summaries, prompt-budget modes,
  deterministic server-side tools, attempt/turn audits, and tenant admin are
  available.
- Current message retention remains `7` days.
- Full raw transcript storage remains out of scope. Stored message content is
  sanitized before persistence and must stay tenant-scoped.
- The current reasoning policy remains unchanged in this phase:
  - planner/default answer paths stay as implemented today;
  - compaction continues using the existing policy;
  - normal-path `high` reasoning is not introduced here.
- Phase 26 is reserved for the full realistic conversation-quality evaluation
  corpus. Phase 25 only needs a bounded smoke harness that proves the new context
  machinery works.

## Settled Decisions

- Admin chat-session transcript view shows only the last `5` client/assistant
  turns and is renamed from `Redacted transcript` to `Stored sanitized
  transcript`.
- The stored transcript retention policy remains `7` days.
- The planner receives both:
  - a compact structured conversation state; and
  - a small bounded recent-turn window.
- Conversation state is split into clearer layers:
  - `active_intent`
  - `prior_topics`
  - `durable_facts`
  - `negative_findings`
  - `unresolved_questions`
  - `recent_turn_window`
- Topic changes must be handled carefully:
  - old topics should not dominate the active request;
  - related topics should still be preserved when they belong to a broader user
    goal, such as building or repairing a home across bathroom, roof, and
    electrical needs.
- Older conversation retrieval is allowed only as a bounded recall layer:
  - it uses sanitized retained content and/or compact summaries;
  - it has a fixed token cap and small top-k;
  - it is injected only when it is relevant enough to beat the no-recall path;
  - it is measured so any quality gain can be compared against token cost.
- Bounded older-context recall is implemented in this phase but stays disabled by
  default outside QA until the later richer quality evaluation proves the gain is
  worth enabling broadly.
- Each turn must expose a safe, exact, operator-visible context manifest for the
  planner and final-answer attempts:
  - ordered context layers and sanitized rendered content;
  - summary version/range;
  - transcript range;
  - memory snapshot;
  - recall snippets if any;
  - planner state;
  - grounding/tool context;
  - token estimates, route, reasoning level, and schema/contract identifiers.
- The manifest must be exact for our application-built request while still
  excluding secrets, provider credentials, raw provider payloads, and hidden
  model reasoning.
- Broader-goal continuity such as `reparacion de vivienda` is deterministic in
  this phase. Any LLM-derived durable-fact extraction is deferred until later
  evaluation proves deterministic handling is insufficient.
- Phase 25 stays focused on context architecture and conversational quality.
  Broader economics and unrelated widget polish remain out of scope.

## Sprint 1: Transcript Semantics And Safe Audit Contract

**Goal**: Make the admin vocabulary honest and define the exact safe audit object
that later sprints will populate.

**Demo/Validation**:
- Open a chat session page and see only the last `5` retained sanitized turns.
- The page clearly says `Stored sanitized transcript`.
- Open a turn audit and see a placeholder-safe structure for planner/final
  context manifests without exposing raw provider payloads or secrets.

### Task 1.1: Rename transcript semantics and limit session preview
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  admin LiveView tests,
  `docs/security.md`,
  `docs/architecture.md`.
- **Description**: Rename the admin concept from redacted transcript to stored
  sanitized transcript and limit the session-level preview to the last `5`
  client/assistant turns while preserving drill-down access through turn audits.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Session page no longer implies that normal non-sensitive text was removed.
  - Session preview renders at most `10` messages / `5` turns.
  - Existing `7`-day retention remains unchanged.
  - Security docs describe the actual approved behavior consistently.
- **Validation**:
  - DataCase tests for preview limits and tenant scoping.
  - LiveView tests for renamed labels and empty states.

### Task 1.2: Define a safe attempt-context manifest contract
- **Location**:
  new context/audit modules under `lib/chatbot_hub_ve/chat/`,
  `lib/chatbot_hub_ve/admin_operations.ex`,
  tests under `test/chatbot_hub_ve/chat/` and
  `test/chatbot_hub_ve/admin_operations_test.exs`.
- **Description**: Add a canonical internal representation of the exact
  application-built context sent to planner and final-answer attempts.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Manifest records ordered layers, the exact sanitized rendered text used for
    each layer, prompt hashes, schema/contract identifiers, route, reasoning
    level, and token estimates.
  - Manifest distinguishes application context from provider-owned metadata.
  - No raw provider payload, provider key, raw secret, token digest, or hidden
    model reasoning is stored or rendered.
  - Manifest can be reconstructed for both planner and final-answer phases.
- **Validation**:
  - Unit tests for deterministic ordering, hashing, redaction, and omission of
    forbidden fields.

### Task 1.3: Add per-turn admin audit route for context manifests
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`,
  router/LiveView tests.
- **Description**: Add a dedicated per-turn audit section/path that shows the
  exact safe planner and final-answer manifests used for that historical turn.
- **Dependencies**: Tasks 1.1-1.2.
- **Acceptance Criteria**:
  - Operators can inspect what each attempt actually received without ambiguity.
  - Historical audit uses the manifest persisted for that turn, not the current
    mutable session memory.
  - UI makes planner and final-answer manifests visually distinct.
- **Validation**:
  - LiveView tests for success, no-manifest legacy rows, and tenant isolation.

## Sprint 2: Topic-Aware Conversation State

**Goal**: Replace the current flatter memory behavior with bounded structured
state that knows what is active now, what was discussed before, and what facts
remain broadly useful.

**Demo/Validation**:
- Run a linked chat that moves from bathroom repair to roof repair to electrical
  products.
- Admin shows one active topic plus preserved prior topics and durable broader
  goal context.
- The latest turn no longer treats stale bathroom constraints as the current
  shopping intent while still preserving the wider home-repair thread.

### Task 2.1: Design the structured session-context schema
- **Location**:
  `lib/chatbot_hub_ve/chat/session_memory.ex`,
  new domain modules under `lib/chatbot_hub_ve/chat/`,
  migrations if additive persistence is required,
  tests.
- **Description**: Extend or reshape bounded session state into explicit topic
  and continuity layers.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - State includes `active_intent`, `prior_topics`, `durable_facts`,
    `negative_findings`, `unresolved_questions`, and bounded recent-turn
    metadata.
  - Every list has clear size limits and recency behavior.
  - Existing sessions can be read safely through migration/backfill-compatible
    defaults.
- **Validation**:
  - DataCase tests for schema validation, bounds, defaults, and migration safety.

### Task 2.2: Add deterministic topic-transition logic
- **Location**:
  `lib/chatbot_hub_ve/chat/memory.ex`,
  related context modules and tests.
- **Description**: Update the deterministic memory builder so it can promote,
  retire, or relate topics instead of overwriting one flat intent string.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Clear topic changes move old intent into prior topics.
  - Related-topic continuity can keep a broader durable fact such as `reparacion
    de vivienda` when evidence supports it.
  - Repeated stale constraints do not dominate later unrelated answers.
  - Global memory logic is not hardcoded to one niche-specific typo list.
- **Validation**:
  - Focused unit tests for unrelated topic shift, related topic progression,
    re-entry into an earlier topic, and typo/colloquial input.

### Task 2.3: Render structured conversation state in prompts and admin
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  admin session/turn LiveViews,
  prompt-builder tests.
- **Description**: Replace the flatter prompt memory block with clear structured
  markdown sections and expose the same bounded state to operators.
- **Dependencies**: Tasks 2.1-2.2.
- **Acceptance Criteria**:
  - Prompt text distinguishes active topic from prior topics and durable facts.
  - Admin audit uses the same vocabulary as the runtime prompt.
  - Prompt growth remains bounded by existing budget controls.
- **Validation**:
  - Prompt snapshot tests and LiveView tests.

## Sprint 3: Planner Context Parity

**Goal**: Give the planner enough safe continuity to make better decisions
without blindly duplicating the full final-answer prompt.

**Demo/Validation**:
- Run follow-up turns that depend on earlier context, topic shifts, and repeated
  product avoidance.
- Planner manifest shows structured state plus a bounded recent-turn window.
- Planner decisions improve without materially inflating prompt size.

### Task 3.1: Add bounded recent-turn window to planner prompts
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/prompt_budget.ex`,
  prompt-builder tests.
- **Description**: Add a planner-specific recent-turn window that is smaller than
  the final-answer transcript but large enough to preserve immediate
  conversational nuance.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Planner sees a bounded recent-turn slice plus structured state.
  - The latest user message is still explicit and last in the planner request.
  - The planner window has its own token budget and hard cap.
- **Validation**:
  - Prompt-ordering and budget tests.

### Task 3.2: Keep planner context cost measurable
- **Location**:
  prompt-budget/context-estimator modules,
  attempt metadata/audit modules,
  tests.
- **Description**: Add exact planner-context token accounting by source so gains
  can be compared against additional prompt cost.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Audit breaks out planner tokens by system, expertise, memory/state, recent
    turns, grounding summary, and latest user message.
  - Legacy attempts remain readable even without the new breakdown.
- **Validation**:
  - Unit tests with empty, short, and long planner contexts.

### Task 3.3: Persist planner/final-answer manifests per attempt
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/llm/attempts.ex`,
  persistence/audit modules,
  tests.
- **Description**: Persist the exact safe manifest at request-build time for
  planner and final-answer attempts so later audits do not depend on mutable
  current memory.
- **Dependencies**: Tasks 1.2, 3.1-3.2.
- **Acceptance Criteria**:
  - Historical turn audit can show the real state each attempt used.
  - Manifest persistence is tenant-scoped and bounded.
  - Stored content remains sanitized and retention-conscious.
- **Validation**:
  - DataCase tests for historical stability and tenant isolation.

## Sprint 4: Bounded Older-Context Recall

**Goal**: Recover useful older conversational facts after they fall outside the
recent-turn window, while keeping cost and privacy bounded.

**Demo/Validation**:
- Use a long linked chat where an older useful fact is no longer in the recent
  window.
- Recall injects only the relevant older sanitized snippet/summary fragment.
- Compare token totals with recall disabled and confirm the added context stays
  inside the configured cap.

### Task 4.1: Add sanitized conversation-recall index primitives
- **Location**:
  new chat-context retrieval modules under `lib/chatbot_hub_ve/chat/`,
  possible reuse of existing RAG/vector infrastructure,
  migrations if needed,
  tests.
- **Description**: Create the minimum storage/query path needed to retrieve older
  sanitized conversation context and/or summary fragments by semantic relevance.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - No raw transcript is indexed.
  - Indexed content expires or becomes inaccessible with the same retention
    rules as the source material unless represented by an approved compact
    summary.
  - Retrieval is tenant-scoped and can reuse existing local embedding
    infrastructure where practical.
- **Validation**:
  - DataCase tests for tenant isolation, retention, and retrieval correctness.

### Task 4.2: Inject recall only when useful and bounded
- **Location**:
  prompt builder / context selector modules,
  budget estimator modules,
  tests.
- **Description**: Add a gated context-selection step that includes only a small
  number of relevant older snippets when they improve the current turn.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Recall has explicit configurable `top_k`, token cap, relevance threshold, and
    empty path.
  - The initial QA/default profile is intentionally tight, using only the small
    relevant subset needed to test the feature rather than copying old chat
    history into every turn.
  - Unrelated older topics are not injected just because they exist.
  - Planner/final-answer manifests state whether recall was used and why.
- **Validation**:
  - Unit tests for no-hit, low-relevance, exact-reference, and related-topic
    cases.

### Task 4.3: Measure quality/cost tradeoff for recall
- **Location**:
  `lib/chatbot_hub_ve/operations/`,
  docs/QA notes for this phase.
- **Description**: Add a bounded comparison path showing recall-disabled versus
  recall-enabled token cost and continuity result on a small smoke set.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Operators can see recall-added tokens and whether it recovered otherwise
    missing context.
  - The feature remains disabled by default outside QA until Phase 26 proves the
    quality/cost gain is good enough to enable broadly.
  - QA can compare a tight initial recall profile against no recall, with later
    `1..n` tuning left explicit instead of hidden in prompt growth.
- **Validation**:
  - Focused smoke QA and recorded PASS/FAIL notes in this plan.

## Sprint 5: Context-Aware Smoke QA And Documentation

**Goal**: Prove the new architecture works end to end and leave a clean handoff
for the later Phase 26 evaluation corpus.

**Demo/Validation**:
- Run one bounded linked-chat QA sequence through:
  - typo-heavy regional language
  - topic shift
  - related broader goal
  - repeated recommendation avoidance
  - older-context recall
- Review the exact per-turn manifests in admin.
- Confirm no unexpected cost spike and no loss of tenant/security boundaries.

### Task 5.1: Add a cheap Phase 25 smoke harness
- **Location**:
  `lib/chatbot_hub_ve/operations/`,
  tests/docs.
- **Description**: Add one or a few low-cost linked-chat scenarios that validate
  mechanics, not the full future quality rubric.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Smoke covers planner context, active/prior topic state, per-turn manifests,
    and bounded recall.
  - Harness stays intentionally small and cheap.
  - Plan explicitly defers full realistic conversation corpus work to Phase 26.
- **Validation**:
  - Focused automated run plus staging smoke when live QA is available.

### Task 5.2: Update architecture/security/operator docs
- **Location**:
  `docs/architecture.md`,
  `docs/security.md`,
  `docs/deployment/staging-runbook.md`,
  `docs/next-integration-roadmap.md`.
- **Description**: Document the new context layers, safe manifest semantics,
  sanitized transcript behavior, planner/final parity, and recall limits.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Docs no longer conflict on transcript visibility.
  - Operator docs explain how to inspect one turn exactly.
  - Roadmap notes Phase 26 as the next likely quality-evaluation phase.
- **Validation**:
  - Documentation review against runtime behavior.

### Task 5.3: Deploy and verify on staging
- **Location**:
  deployment runbook,
  staging Hub admin/widget.
- **Description**: Deploy the completed Phase 25 work, run the cheap smoke path,
  and verify the new audit UI against a linked staging chat.
- **Dependencies**: Tasks 5.1-5.2.
- **Acceptance Criteria**:
  - Staging deploy is healthy.
  - Session page shows only the last `5` sanitized turns.
  - Turn audit exposes safe planner/final manifests.
  - Smoke QA confirms planner sees recent turns and topic-aware state.
- **Validation**:
  - `mix precommit`
  - focused Mix tests
  - compact browser QA for the affected admin screens
  - bounded staging live smoke respecting provider rate limits

## Sprint 6: Active Context Compaction Reset

**Goal**: Prevent long chats from repeatedly compacting the whole retained
transcript after a valid current summary already exists.

**Why This Matters**:
- The previous decision path compared the full retained sanitized transcript
  against the compaction threshold on every new turn.
- Once a long chat crossed the threshold, later turns could keep asking the LLM
  to compact the same old transcript again.
- That repeated compaction added latency, spent extra provider tokens, and
  increased the chance of `invalid_response` failures when the provider returned
  a malformed structured summary.

### Task 6.1: Base post-summary decisions on active context
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/chat/compaction_policy.ex`,
  `lib/chatbot_hub_ve/admin_operations.ex`,
  focused compaction/runtime/admin tests.
- **Description**: When the session has a provider-compatible current summary,
  evaluate compaction using `current summary + messages after
  source_end_sequence`, not the entire retained transcript. Fall back to the
  full retained transcript only when no compatible current summary exists.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - A successful summary resets the active context budget for later turns.
  - The next turn reuses the summary plus unsummarized post-summary messages
    without forcing another compaction while that active window is below the
    threshold.
  - No unsummarized messages after `source_end_sequence` are dropped from the
    prompt.
  - Admin compaction audit reports the same active-context decision the runtime
    uses.
  - Long-context smoke no longer repeatedly invokes compaction immediately after
    a successful summary.
- **Validation**:
  - Focused Mix tests for policy, runtime response, and admin audit behavior.
  - `mix precommit`.
  - Staging long-context smoke respecting Cerebras RPM limits.

## Sprint 7: Deterministic Prompt Formatting And Widget Reading UX

**Goal**: Make server-built prompt layers easier for the LLM and operators to
read, while rendering safe assistant lists naturally in the widget.

**Why This Matters**:
- The exact safe prompt manifests are valuable, but some layers still mix
  paragraph text, `key=value` lines, inline JSON, and long one-line context
  strings.
- A consistent Markdown-like server format improves auditability and gives the
  model clearer context boundaries without relying on hidden provider state.
- The assistant can already produce useful short steps and bullets, but the
  current widget escapes everything into one paragraph. That is safe, but it
  weakens UX for instructional answers.
- The composer should behave like a normal chat input: grow for longer text and
  return focus after a desktop answer completes.

### Task 7.1: Normalize dynamic prompt layers into deterministic Markdown
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/memory.ex`,
  `lib/chatbot_hub_ve/chat/context_recall.ex`,
  prompt-builder and manifest tests.
- **Description**: Convert dynamic server-built layers such as planner state,
  planner grounding, memory, recall, and compact summaries into clear
  header-and-bullet sections.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Planner/final manifests show stable headings and bullet/key sections.
  - Tool plans remain machine-auditable but are displayed in a readable
    fenced-style block or compact JSON section.
  - No raw provider payloads, hidden reasoning, credentials, tokens, or unsafe
    data are introduced.
  - Token growth stays small and measurable in prompt manifests.
- **Validation**:
  - Focused tests for prompt layer content and manifest snapshots.

### Task 7.2: Allow safe visible list formatting in the final-answer contract
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  prompt-builder tests,
  answer-quality smoke.
- **Description**: Replace the blanket "no lists" rule with a tighter visible
  formatting contract that permits short bullets and numbered steps while still
  forbidding HTML, tables, links, headings, raw citation keys, and product-card
  duplication.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - The model may use short `-` bullets or `1.` numbered steps when that makes
    the answer clearer.
  - Product cards remain the source of product-card rendering.
  - The response remains plain text from the backend perspective; the widget
    owns safe presentation.
- **Validation**:
  - Prompt tests plus live/manual QA for an instructional answer.

### Task 7.3: Add a tiny safe list renderer to the widget
- **Location**:
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`,
  widget JS tests/browser smoke.
- **Description**: Render assistant paragraphs, `-` bullets, and `1.` numbered
  steps from escaped text without introducing a full Markdown engine or trusting
  model HTML.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Assistant messages with newline bullets/steps render as `<ul>` or `<ol>`.
  - Text fragments are escaped before insertion.
  - HTML, scripts, links, tables, and arbitrary Markdown are not interpreted.
  - User messages remain safely escaped.
- **Validation**:
  - Unit or browser smoke covering bullets, numbered steps, and unsafe-looking
    text.

### Task 7.4: Improve composer ergonomics
- **Location**:
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`,
  browser smoke.
- **Description**: Autosize the composer textarea up to its max height and
  refocus it after answer completion on desktop/hover-capable environments.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Long text expands the textarea before internal scrolling starts.
  - After a desktop answer completes, the composer is focused again so the
    shopper can continue typing.
  - Mobile does not force-open the keyboard unexpectedly.
  - The iframe resize behavior remains stable.
- **Validation**:
  - Compact browser smoke at desktop and mobile-like widths.

### Task 7.5: Guard against dangling assistant openers
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex` or response
  handling near assistant-message persistence,
  focused response tests.
- **Description**: Add a conservative post-processing guard for obvious
  incomplete visible answers such as `Además..., te será útil contar con:` when
  no list or sentence follows.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Dangling trailing colon/opening phrases are completed with a safe fallback
    sentence or marked for retry/failure according to the current turn contract.
  - Good answers with real bullets/steps are not modified.
  - The guard is deterministic and does not attempt semantic rewriting.
- **Validation**:
  - Focused tests for dangling and valid list answers.

## Sprint 8: Manual-QA Runtime Cleanup And Mobile Widget Stability

**Goal**: Close the runtime and widget defects found in manual staging QA so
Phase 25 can hand off cleanly to broader answer-quality evaluation.

**Why This Matters**:
- Recent manual sessions showed first-turn planner timeouts that succeeded after
  a client retry. The audit points to the provider receive timeout, not RAG or
  structured response parsing.
- Retry streams must not duplicate SSE chunks or make a successful retry look
  unstable.
- Staging product card links must preserve the store's actual `http` scheme
  when the configured store origin is not SSL, without weakening production URL
  safety.
- The mobile composer should open at its compact height, grow only from typed
  content, and stay stable across close/reopen.
- The grounding prompt wrapper is Markdown-style, but product rows still use a
  dense pipe-delimited format that is harder to audit.

### Task 8.1: Make Cerebras receive timeout explicit and widget-aligned
- **Location**:
  `config/config.exs`,
  `config/runtime.exs`,
  `lib/chatbot_hub_ve/llm/providers/cerebras/runtime_config.ex`,
  provider config tests.
- **Description**: Increase the default Cerebras receive timeout so normal
  planner/answer attempts are not aborted before the widget stream timeout, and
  support an explicit runtime override.
- **Dependencies**: Sprint 7 staging QA findings.
- **Acceptance Criteria**:
  - Default Cerebras timeout is longer than the old `30s` window and remains
    below the widget turn stream timeout.
  - `CEREBRAS_TIMEOUT_MS` can override the timeout with a positive integer.
  - Failed attempts continue to store `configured_timeout_ms`, `elapsed_ms`, and
    `transport_reason` for audit.
- **Validation**:
  - Runtime config tests plus staging smoke attempt.

### Task 8.2: Fix retry stream event duplication
- **Location**:
  `assets/js/widget_frame.js`.
- **Description**: Remove duplicate retry-stream decoder append logic so SSE
  chunks are processed exactly once.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Retry stream parsing mirrors normal turn stream parsing.
  - Successful retry does not duplicate deltas or terminal events.
- **Validation**:
  - `node --check` and browser smoke with retry path when safe.

### Task 8.3: Preserve configured store scheme for product card URLs
- **Location**:
  `lib/chatbot_hub_ve/rag/citation.ex`,
  `lib/chatbot_hub_ve/rag/retriever.ex`,
  citation/RAG tests.
- **Description**: Normalize public product URLs to the tenant connection base
  scheme when the stored product URL host and port match that connection. This
  keeps raw-IP staging cards clickable while preserving normal HTTP/HTTPS URL
  validation. Also dedupe chunk retrieval by product before presenting product
  cards so multiple high-scoring chunks do not create duplicate cards for the
  same product.
- **Dependencies**: existing catalog connection metadata.
- **Acceptance Criteria**:
  - Staging products synced from `http://82.39.186.26:34159` render product
    cards with `http://82.39.186.26:34159/...`.
  - Production-style HTTPS URLs remain HTTPS.
  - URLs with unrelated hosts are not rewritten.
  - Recovered product cards contain each product at most once.
- **Validation**:
  - Focused citation test.

### Task 8.4: Stabilize mobile composer autosize
- **Location**:
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`.
- **Description**: Prevent first-open/reopen mobile textarea inflation by
  measuring from a fixed compact baseline and avoiding grid stretch side effects.
- **Dependencies**: Task 7.4.
- **Acceptance Criteria**:
  - Empty composer opens at compact height on mobile.
  - Long text expands up to the max height.
  - Reopening the widget does not restore an inflated empty/short composer.
- **Validation**:
  - Mobile Playwright smoke against staging storefront.

### Task 8.5: Render grounding product rows as audit-friendly Markdown
- **Location**:
  `lib/chatbot_hub_ve/rag/context.ex`,
  grounding/prompt tests.
- **Description**: Keep product grounding deterministic and compact, but replace
  dense pipe rows with Markdown bullet sections for recovered products and usage
  rules.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Grounding prompt uses stable Markdown headings and bullets.
  - Citation keys remain visible only to the model/system, not to the customer.
  - Token growth is small and product data remains bounded to existing fields.
- **Validation**:
  - Focused grounding test and prompt manifest inspection in staging.

### Task 8.6: Add a visible new-chat reset for stale restored sessions
- **Location**:
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`,
  this plan and/or deployment runbook.
- **Description**: Add a small widget header control that clears the locally
  stored session and starts a fresh chat, then document that older fake-provider
  sessions can otherwise be restored by browser local storage and confuse live
  QA.
- **Dependencies**: manual QA finding.
- **Acceptance Criteria**:
  - A shopper/operator can start a new chat from the open widget when a session
    is loaded.
  - The Phase 25 notes explain why old fake responses can appear in the widget.
  - The reset does not call admin/integration APIs and does not expose secrets.
- **Validation**:
  - Browser smoke creates or restores a session, clicks the new-chat control,
    and confirms the composer is ready with an empty transcript.

## Sprint 9: Runtime Failure Provenance And Widget Recovery

**Goal**: Make post-answer Hub failures visible instead of ambiguous, keep
auxiliary memory persistence from stranding a successful customer answer, and
recover widget state safely after host-page visibility changes.

**Why This Matters**:
- The latest manual QA exposed a real split-brain failure: Cerebras returned a
  valid answer quickly, the Hub stored that answer, then the turn worker crashed
  while updating bounded conversation memory because a `320`-character
  application field still mapped to a `varchar(255)` database column.
- Provider attempts alone cannot explain that class of failure. Operators need
  to see whether a customer-facing failure came from the provider transport or
  from Hub runtime work after the provider already succeeded.
- The same QA pass showed that a widget hidden by storefront layout changes can
  miss unread-state and retry recovery even when the backend has enough durable
  state to recover.

**Demo/Validation**:
- A `320`-character memory value persists without crashing the turn worker.
- If a future worker crashes, admin audit shows a sanitized Hub runtime failure
  separate from provider LLM attempts.
- A successful answer still completes the turn when auxiliary memory refresh
  fails.
- The widget keeps close and new-chat actions visually distinct, increments
  unread while the host hides it, and recovers failed turns with retry after it
  becomes visible again.

### Task 9.1: Align bounded memory columns with the runtime contract
- **Location**:
  `priv/repo/migrations/`,
  `lib/chatbot_hub_ve/chat/session_memory.ex`,
  focused chat/session-memory tests.
- **Description**: Align all bounded short-memory text columns with the existing
  `320`-character application contract instead of leaving them on PostgreSQL's
  implicit `varchar(255)` default.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - `normalized_intent`, `active_intent`, and `unresolved_question` can store the
    full validated `320` characters.
  - The migration is reversible and does not widen unrelated data.
  - The regression is covered by a focused persistence test.
- **Validation**:
  - DataCase coverage for max-length short-memory fields.

### Task 9.2: Make auxiliary memory refresh non-fatal and auditable
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  focused chat-response tests.
- **Description**: Treat bounded-memory refresh as post-answer auxiliary work:
  preserve the customer answer and turn completion when the refresh fails, while
  keeping provider failures and post-provider Hub failures distinguishable.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - A stored valid assistant answer cannot remain on a `running` turn only
    because memory refresh failed afterward.
  - Memory failures are sanitized before operator display.
  - Provider failures and post-provider Hub failures stay distinguishable.
- **Validation**:
  - Focused tests for successful turn completion and non-fatal memory failure
    handling.

### Task 9.3: Expose Hub runtime failures in admin chat/turn audit
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`,
  admin tests.
- **Description**: Add a separate sanitized runtime-failure audit sourced from
  durable turn-worker jobs so operators can inspect real Hub-side errors such as
  discarded Oban jobs alongside, but not mixed into, provider attempts.
- **Dependencies**: Task 9.2.
- **Acceptance Criteria**:
  - Session and turn audit show runtime origin, worker/job state, attempt count,
    timestamp, and sanitized latest error text.
  - Provider attempt failure summaries remain provider-only.
  - A discarded turn-worker job is clearly auditable even when all LLM attempts
    succeeded.
- **Validation**:
  - DataCase tests for runtime diagnostics plus LiveView rendering coverage.

### Task 9.4: Repair widget recovery and reduce destructive header risk
- **Location**:
  `assets/js/widget_loader.js`,
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`,
  browser smoke coverage.
- **Description**: Move `Nuevo chat` out of the top-right close zone, notify the
  frame when the host hides it, count unread answers while hidden, and refresh
  durable turn state after visibility/open restoration so failed turns regain a
  retry path.
- **Dependencies**: Tasks 9.1-9.3.
- **Acceptance Criteria**:
  - The close control is the only destructive-looking top-right action.
  - Hidden-but-open widgets still accumulate unread answers.
  - A failed turn that becomes visible after host-page hide/unhide renders a
    retry control from durable backend state.
  - Existing composer sizing and safe list rendering remain intact.
- **Validation**:
  - `node --check`, asset build, and compact Chromium smoke for placement,
    hidden unread state, restored retry UI, and mobile composer behavior.

### Task 9.5: Deploy and smoke the recovery path
- **Location**:
  staging deploy/runbook and this plan's verification notes.
- **Description**: Deploy the Sprint 9 fixes, migrate staging, and verify the
  runtime/admin/widget paths before handing the widget back for manual QA.
- **Dependencies**: Tasks 9.1-9.4.
- **Acceptance Criteria**:
  - Staging deploy is healthy after the required pre-deploy Kamal stop.
  - Admin can distinguish provider timeout from Hub runtime failure.
  - Widget smoke covers new-chat placement, hidden unread recovery, and failed
    turn retry restoration.
- **Validation**:
  - focused Mix tests;
  - `mix precommit`;
  - compact browser smoke;
  - bounded staging runtime smoke without adding privacy-retention/IP scope to
    this follow-up.

## Sprint 10: Header Overflow Menu And Restored-Turn Reconciliation

**Goal**: Finish the Phase 25 widget recovery follow-up by moving destructive
session actions into a safer header overflow menu and reconciling restored
running turns until they reach a terminal retryable state.

**Why This Matters**:
- Manual QA showed that the footer-level `Nuevo chat` action is safer than the
  old top-right `+`, but still visually awkward and too exposed for a destructive
  session reset.
- A shopper can send a message, close the widget, navigate into a storefront
  area that hides the bubble, and later reopen after the backend has marked the
  turn failed. If the widget restored the session while the turn was still
  running, the retry card may not appear until a later user action forces a
  refresh.
- Provider timeouts and Hub runtime failures are now distinguished correctly in
  admin; the remaining issue is frontend reconciliation after the live stream is
  interrupted.

**Demo/Validation**:
- The open widget header shows `...` overflow and `X` close; `Nuevo chat` lives
  inside the overflow menu.
- Restoring a session with a `queued` or `running` turn displays a safe pending
  assistant placeholder and polls the durable session state until the turn
  becomes completed or failed.
- When the restored turn becomes `failed`, the retry card appears without
  requiring the shopper to send another message.
- Admin copy explains that an empty Hub runtime diagnostics section means
  provider attempts should be checked for provider-side failures.

### Task 10.1: Move session reset into a header overflow menu
- **Location**:
  `assets/js/widget_frame.js`,
  `assets/css/widget.css`.
- **Description**: Replace the visible footer `Nuevo chat` action with a
  compact header overflow menu that contains the reset command.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - The close button remains the only top-right direct action.
  - `Nuevo chat` is reachable from `...` and is not visually confused with
    close.
  - The menu is keyboard-focusable, scoped to the widget iframe, and closes
    after the reset action.
- **Validation**:
  - `node --check`, asset build, and browser smoke verifying header/menu
    placement.

### Task 10.2: Reconcile restored non-terminal turns
- **Location**:
  `assets/js/widget_frame.js`,
  widget browser smoke.
- **Description**: When session restore or visibility refresh returns a
  `queued`/`running` turn with no assistant message, render a pending placeholder
  and poll the session snapshot until the turn reaches `completed` or `failed`.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - A restored running turn blocks duplicate sends while it is pending.
  - Polling is bounded and stops once no non-terminal turns remain.
  - A later failed turn hydrates into the existing retry-card UI without another
    shopper message.
  - A later completed turn hydrates into the stored assistant response.
- **Validation**:
  - Targeted browser smoke with an existing failed staging turn and a synthetic
    running-turn restore path when practical.

### Task 10.3: Clarify provider-vs-Hub diagnostics in admin copy
- **Location**:
  `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`.
- **Description**: Update the runtime diagnostics help text so an empty Hub
  section explicitly directs operators to provider attempts for provider-side
  failures.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - Operators can understand why a provider timeout does not appear in Hub
    runtime diagnostics.
  - Copy does not imply raw provider prompts or sensitive payloads are exposed.
- **Validation**:
  - Existing LiveView coverage plus visual smoke.

### Task 10.4: Deploy and smoke the final Phase 25 widget recovery
- **Location**:
  staging deploy/runbook and this plan's verification notes.
- **Description**: Commit, deploy, and verify the overflow menu plus durable
  retry recovery on staging.
- **Dependencies**: Tasks 10.1-10.3.
- **Acceptance Criteria**:
  - Staging deploy is healthy after the required pre-deploy Kamal stop.
  - Storefront browser smoke passes.
  - A restored failed turn shows retry immediately.
- **Validation**:
  - focused local checks;
  - `mix precommit`;
  - compact staging Chromium smoke.

## Sprint 11: Final Widget Header And Unsupported Product Claim Guard

**Goal**: Close Phase 25 with the two final manual-QA findings that are small
enough to land without expanding the architecture: keep the widget close button
in the header corner, and prevent unsupported product/add-to-cart claims when
the final answer has no selected product citations.

**Why This Matters**:
- Manual QA showed the header now has the right actions but the CSS grid still
  has one column too few, so the close button can wrap into a second row on
  narrow widget widths.
- Manual QA also showed a real final-answer quality issue: when a vague
  follow-up produced weak RAG, the assistant claimed it found a product even
  though the final presentation was `none` and no product card/citation was
  selected.
- The broader fix belongs in Phase 26, but Phase 25 can still enforce the
  immediate safety invariant: no visible product-found/add-to-cart language
  without an anchored selected product.

**Demo/Validation**:
- The open widget header keeps `En linea`, `...`, and `X` on the same row, with
  `X` in the far-right corner on mobile and desktop.
- A structured final answer with `card_mode=none` cannot visibly say it found a
  product or ask to add an unanchored article to the purchase.
- Supported recommendations with valid selected products still render normally.

### Task 11.1: Keep close in the header corner
- **Location**:
  `assets/css/widget.css`.
- **Description**: Update the widget header grid to explicitly allocate columns
  for avatar, title, live status, overflow menu, and close button in both default
  and phone layouts.
- **Dependencies**: Sprint 10.
- **Acceptance Criteria**:
  - The close button no longer wraps under the avatar/title area.
  - The overflow menu stays before close and remains reachable.
  - Existing launcher, composer, and restored-turn behavior remain unchanged.
- **Validation**:
  - `node --check`, asset build, and compact browser smoke on mobile-sized
    viewport.

### Task 11.2: Guard unsupported product claims without citations
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`.
- **Description**: When the validated presentation degrades to `none`, replace
  unsupported positive product/add-to-cart claims with a safe no-match answer
  and tag the attempt metadata with a presentation issue.
- **Dependencies**: Sprint 10.
- **Acceptance Criteria**:
  - Phrases such as "he encontrado un producto", "producto ideal", or "agregarlo
    a tu compra" are not stored visibly unless at least one selected product
    validates against the grounding context.
  - Honest no-match answers remain untouched.
  - Valid selected-product recommendations remain untouched.
- **Validation**:
  - Focused `RecommendationPresentation` tests.

### Task 11.3: Deploy, smoke, and close Phase 25
- **Location**:
  staging deploy/runbook, roadmap, and archive docs.
- **Description**: Commit the final Phase 25 sprint, deploy it to staging, run
  compact widget smoke, then mark the plan complete and archive it.
- **Dependencies**: Tasks 11.1-11.2.
- **Acceptance Criteria**:
  - Staging deploy is healthy after the required pre-deploy Kamal stop.
  - Browser smoke confirms the header action layout.
  - The Phase 25 plan is marked completed and moved under `docs/archive/`.
  - `docs/next-integration-roadmap.md` marks Phase 25 complete and points to the
    archive path.
- **Validation**:
  - focused local checks;
  - `mix precommit`;
  - compact staging Chromium smoke;
  - docs-only archive commit after runtime deploy if needed.

## Testing Strategy

- Unit tests for topic transitions, structured state rendering, planner context
  assembly, recall gating, and manifest construction.
- DataCase tests for tenant scoping, bounded persistence, historical stability,
  transcript preview limits, retention, and recall retrieval isolation.
- LiveView tests for renamed transcript UI, last-5-turn preview, and per-turn
  manifest inspection.
- Prompt-budget tests that compare planner/final source token contributions
  before and after the phase.
- One cheap linked-chat smoke harness in Phase 25.
- Defer the full realistic conversation-quality corpus and broader scoring matrix
  to Phase 26.

## Potential Risks & Gotchas

- Adding more context to the planner can improve decisions while also increasing
  prompt cost. The phase must measure source-by-source token deltas instead of
  treating "more context" as automatically better.
- Topic shift is not the same as topic replacement. The system must avoid
  throwing away a broader user goal when multiple subtopics are still part of
  one real project.
- A manifest that stores mutable current state instead of the actual historical
  attempt input would give operators false confidence; snapshots must be written
  at request-build time.
- "Sanitized" transcript content can still be sensitive business/customer text
  even when it contains no emails or tokens. UI visibility, retention, and docs
  must remain deliberate.
- Conversation recall can become a hidden second transcript if relevance
  thresholds and token caps are weak. It must stay sparse, bounded, and
  measurable.
- Reusing catalog retrieval infrastructure for conversation recall may be
  convenient but must not blur product RAG and chat-memory boundaries.

## Rollback Plan

- Disable bounded older-context recall first if it causes poor precision or
  unwanted token growth.
- Fall back planner prompt assembly to the previous thinner state while keeping
  the new safe manifests for audit.
- Keep additive structured state columns/tables readable even if the runtime
  stops using them temporarily.
- Revert the admin last-5-turn preview only if operators cannot complete normal
  support/debug workflows from turn drill-down plus manifests.

## Deferred To Phase 26

- Full realistic linked-chat evaluation corpus and scoring rubric.
- Broad answer-quality tuning across regional language, difficult semantic
  repair, repeated recommendation avoidance, topic shifts, safe alternatives,
  and long-chat post-compaction quality.
- Any reasoning-policy escalation beyond the current production behavior.

## Implementation Notes

- Added exact safe planner/final-answer prompt manifests persisted at request
  build time and rendered in turn audit.
- Renamed the session transcript surface to `Stored sanitized transcript` and
  limited the session-level preview to the last `5` client/assistant turns.
- Added structured topic-aware session memory with active intent, prior topics,
  durable facts, active constraints, negative findings, and unresolved
  questions.
- Added planner context parity through a bounded recent-turn window plus the
  same structured conversation state used by final-answer prompts.
- Added an initial tightly bounded older-context recall path using
  `lexical_overlap_v1`. It is tenant-scoped, measured in manifests, and remains
  disabled by default outside the explicit QA smoke path pending richer Phase 26
  evaluation.
- Added the operator-run context smoke path:
  `mix assistant.evaluate --context-smoke`.
- Added active-context compaction reset. Runtime and admin now compute
  post-summary compaction decisions from the current summary plus messages after
  the summary source range, so a valid summary acts like a new compacted window
  instead of repeatedly compacting the full retained transcript.
- Added deterministic Markdown-style dynamic prompt layers for planner state,
  planner grounding, conversation memory, recall, and summaries.
- Updated the final-answer contract to allow safe short bullets and numbered
  steps while still forbidding HTML, tables, links, headings, visible citation
  keys, and product-card duplication.
- Added a tiny widget-side safe list renderer for assistant text only, plus
  composer textarea autosize and desktop refocus after answer completion.
- Added a conservative deterministic guard for dangling assistant openers that
  end with `:` and contain no actual list or continuation.
- Aligned bounded session-memory text columns with the existing `320`-character
  runtime contract, made post-answer memory refresh non-fatal, and added
  separate Hub runtime diagnostics so discarded turn-worker jobs no longer get
  confused with provider attempt failures.
- Moved the widget `Nuevo chat` control out of the close-button corner, added
  loader/frame visibility signaling, and added durable session refresh on
  reopen/visibility recovery so failed turns can regain their retry control.

## Verification Notes

- Local verification passed:
  - focused Mix coverage for context manifests, topic-aware memory, recall,
    planner prompt assembly, admin audits, active-context compaction reset, and
    the new smoke harness;
  - focused active-context reset tests for compaction policy, runtime response,
    and admin audit behavior;
  - focused Sprint 7 tests for prompt formatting, safe list preservation,
    dangling-opener completion, and context recall formatting;
  - focused Sprint 8 tests for Cerebras runtime config, RAG URL normalization,
    product dedupe, and grounding prompt formatting;
  - `node --check assets/js/widget_frame.js`;
  - `mix assets.build`;
  - `mix precommit` with `383 tests, 0 failures`;
  - Sprint 7 follow-up `mix precommit` with `387 tests, 0 failures`;
  - Sprint 8 follow-up `mix precommit` with `388 tests, 0 failures`;
  - compact Chromium browser smoke for both `/admin/economics` and the new chat
    audit pages with `2 passed`.
- Staging verification:
  - stopped the existing raw-port Kamal app before deploy to avoid the known bind
    collision;
  - deployed commit `bb9b231` to staging and applied migration
    `20260518123713_add_phase25_context_quality_tables`;
  - `http://82.39.186.26:34160/up` returned healthy;
  - `context_smoke_dry_run/3` planned `1` linked chat, `3` live turns, and at
    most `6` provider requests;
  - the long linked-chat smoke reached two successful live turns and persisted
    structured summaries/manifests, then failed on the third turn after Cerebras
    returned an invalid structured compaction response (`attempt 361`,
    `invalid_response`). This is recorded as a real long-context QA finding, not
    counted as a clean PASS.
  - a short linked Phase 25 live pass succeeded on `cerebras/gpt-oss-120b`
    with attempts `362..365`, `plain_text_compliance=pass`, and persisted
    planner/final manifests showing bounded recent transcript and structured
    memory layers.
- Sprint 6 follow-up verification:
  - deployed commit `c6f4648` to staging after stopping the existing Kamal app;
  - `http://82.39.186.26:34160/up` returned healthy;
  - `context_smoke_dry_run/3` planned `1` linked 8k chat with `30` seed
    messages, `3` live turns, and `cerebras/gpt-oss-120b`;
  - live context smoke succeeded for session
    `chat_sess_rSBcLeQo_duOlR-XlxydEdQe`;
  - attempt sequence was one compaction (`366`) followed by planner/answer
    pairs (`367..372`) with no repeated compaction and no `invalid_response`;
  - final admin compaction audit showed retained transcript `9048` tokens,
    active post-summary transcript `2455` tokens, `1` current summary, and
    decision `:not_needed`;
  - total provider usage including the single compaction attempt was `20110`
    input tokens and `1464` output tokens.
- Sprint 7 staging verification:
  - deployed commit `817e495` to staging after stopping the existing Kamal app;
  - `http://82.39.186.26:34160/up` returned healthy;
  - compact storefront Chromium smoke opened the staging widget at
    `http://82.39.186.26:34159`, expanded a long composer prompt from `100px`
    to the `128px` max height, received a live assistant response with `4`
    rendered safe list items, and confirmed the desktop composer refocused after
    answer completion.
- Sprint 8 staging verification:
  - deployed commits `1d34ddb`, `70634a3`, `dc887c9`, `1107bc3`, and final
    commit `ddbd286` to staging after stopping the existing Kamal app before
    each deploy;
  - `http://82.39.186.26:34160/up` returned healthy on the final deploy;
  - runtime smoke confirmed `cerebras/gpt-oss-120b` with `timeout: 90000` and
    `stream_timeout: 90000`;
  - RAG smoke for `nivel aluminio` returned one deduped product
    `spree_product_104` and preserved the raw staging store URL
    `http://82.39.186.26:34159/products/demo-ferreteria-herramientas-nivel-aluminio-24-pulgadas`;
  - grounding prompt smoke starts with `## Productos Recuperados` and stable
    product field bullets, followed by `## Estado De Hechos En Vivo` and
    `## Reglas De Uso`;
  - mobile storefront Chromium smoke passed against
    `http://82.39.186.26:34159`: empty composer opened at `46px`, long text
    expanded to the `128px` max, short draft collapsed to `46px`, reopen kept
    the short draft at `46px`, and the new-chat reset cleared a restored
    session.
- Sprint 9 verification:
  - focused memory/admin/LiveView tests passed, `node --check` passed for both
    widget scripts, `mix assets.build` passed, and `mix precommit` passed with
    `390 tests, 0 failures`;
  - deployed commit `309b005` to staging after stopping the existing Kamal app,
    applied migration `20260518195620_align_chat_session_memory_text_columns`,
    and confirmed `http://82.39.186.26:34160/up` returned healthy;
  - staging audit for session `chat_sess_9EhM69DL8RNPzmP0T9wtX51x` now shows the
    old discarded turn-worker job as a separate `hub_runtime_job` with the
    exact sanitized PostgreSQL `varchar(255)` overflow, while provider
    `receive_timeout` remains in the provider failure summary;
  - storefront Chromium smoke passed with `3 passed`, and a targeted restored
    failed-turn smoke confirmed `Nuevo chat` is no longer in the header close
    zone and the durable retry control is restored (`retryCount=1`).
- Sprint 10 verification:
  - focused local verification before commit passed: `node --check
    assets/js/widget_frame.js`, `node --check assets/js/widget_loader.js`,
    `mix assets.build`, focused tenant admin LiveView coverage, and
    `mix precommit` with `390 tests, 0 failures`;
  - committed runtime changes as `c1665a0` (`Finalize Phase 25 widget recovery`);
  - deployed commit `c1665a0` to staging after stopping the existing Kamal app
    to avoid the known raw-port bind collision;
  - `http://82.39.186.26:34160/up` returned healthy after deploy;
  - storefront Chromium smoke passed against `http://82.39.186.26:34159` with
    `3 passed`;
  - targeted restored-session browser smoke against
    `chat_sess_0PpAC02FVyfZgrtYuuJ1TjrN` confirmed the direct/footer
    `Nuevo chat` controls are absent, the header overflow menu exposes
    `Nuevo chat`, and the restored failed turn shows its retry action
    immediately.
- Sprint 11 verification:
  - added the final Phase 25 sprint for header layout and unsupported product
    claim guarding;
  - focused local verification passed: `node --check assets/js/widget_frame.js`,
    `node --check assets/js/widget_loader.js`,
    `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
    with `7 tests, 0 failures`, and `mix assets.build`;
  - `mix precommit` passed with `391 tests, 0 failures`;
  - committed runtime changes as `6f0bca3` (`Finalize Phase 25 guardrails`);
  - deployed commit `6f0bca3` to staging after stopping the existing Kamal app
    to avoid the known raw-port bind collision;
  - `http://82.39.186.26:34160/up` returned healthy after deploy;
  - storefront Chromium smoke passed against `http://82.39.186.26:34159` with
    `3 passed`;
  - targeted restored mobile-header smoke confirmed `En linea`, `...`, and `X`
    stay on one row in the intended order, with `X` kept inside the far-right
    header edge.
